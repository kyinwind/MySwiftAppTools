import Foundation

/// Capacity and freshness policy shared by every cache layer.
///
/// The name carries the `MemoryCache` prefix on purpose: all three layers
/// (`MemoryCache`, `ComputationCache`, `FileResourceCache`) store results in
/// process memory, so a generic `CachePolicy` would collide with unrelated
/// third-party types (HTTP cache policies and alike) at the call site.
public struct MemoryCachePolicy: Sendable {
    public let countLimit: Int
    /// Units are defined by the caller (for example, bytes for Data).
    public let totalCostLimit: Int?
    /// Time from insertion, not last access. nil means no automatic expiration.
    public let timeToLive: Duration?
    public let recordsStatistics: Bool

    public init(
        countLimit: Int = 128,
        totalCostLimit: Int? = nil,
        timeToLive: Duration? = nil,
        recordsStatistics: Bool = false
    ) {
        precondition(countLimit >= 0, "MemoryCache count limit must not be negative")
        precondition(totalCostLimit.map { $0 >= 0 } ?? true, "MemoryCache cost limit must not be negative")
        precondition(timeToLive.map { $0 >= .zero } ?? true, "MemoryCache TTL must not be negative")
        self.countLimit = countLimit
        self.totalCostLimit = totalCostLimit
        self.timeToLive = timeToLive
        self.recordsStatistics = recordsStatistics
    }
}

/// Request statistics; collected only when explicitly enabled by the policy.
public struct CacheStatistics: Sendable, Equatable {
    public internal(set) var hits: UInt64 = 0
    public internal(set) var misses: UInt64 = 0
    public internal(set) var insertions: UInt64 = 0
    public internal(set) var evictions: UInt64 = 0
    public internal(set) var expirations: UInt64 = 0

    public var hitRate: Double? {
        let total = Double(hits) + Double(misses)
        return total > 0 ? Double(hits) / total : nil
    }
}

/// Bounded synchronous cache for Sendable values. Hits do not perform I/O.
/// FIFO eviction; expiration is lazy. No timers, logging, disk writes or singleton.
/// Use value-semantic, non-reentrant keys/values with stable Hashable behavior.
public final class MemoryCache<Key: Hashable & Sendable, Value: Sendable>: @unchecked Sendable {
    private struct Entry {
        let value: Value
        let cost: Int
        let expiresAt: ContinuousClock.Instant?
    }
    private struct Loading {
        let token: UUID
        var count: Int
    }

    public let policy: MemoryCachePolicy
    private let lock = NSLock()
    private let now: @Sendable () -> ContinuousClock.Instant
    private var entries: [Key: Entry] = [:]
    private var order: [Key] = []
    private var loading: [Key: Loading] = [:]
    private var costTotal = 0
    private var counters = CacheStatistics()

    public convenience init(policy: MemoryCachePolicy = .init()) {
        self.init(policy: policy, now: { ContinuousClock().now })
    }

    // Internal clock injection for deterministic expiry tests.
    init(policy: MemoryCachePolicy, now: @escaping @Sendable () -> ContinuousClock.Instant) {
        self.policy = policy
        self.now = now
    }

    /// Includes unaccessed expired entries until purgeExpired() or eviction.
    public var count: Int { lock.withLock { entries.count } }
    public var totalCost: Int { lock.withLock { costTotal } }
    public var statistics: CacheStatistics? {
        guard policy.recordsStatistics else { return nil }
        return lock.withLock { counters }
    }

    public func value(for key: Key) -> Value? {
        lock.withLock { lookup(key, record: true) }
    }

    /// Replaces a key and invalidates older in-progress synchronous loads of that key.
    /// Returns false if capacity, cost limit or zero TTL prevents admission.
    @discardableResult
    public func insert(_ value: Value, for key: Key, cost: Int = 1) -> Bool {
        precondition(cost >= 0, "MemoryCache cost must not be negative")
        return lock.withLock {
            // Only invalidate outstanding loads once the new value is actually stored;
            // a rejected insert must not silently drop the previous value or its in-flight load.
            guard store(value, for: key, cost: cost) else { return false }
            loading.removeValue(forKey: key)
            return true
        }
    }

    /// Synchronous lazy load. The loader and cost callback execute outside the lock.
    /// Concurrent misses may compute more than once; use ComputationCache to merge them.
    /// If a key is explicitly invalidated during loading, its old value is not reinserted.
    /// A caller already loading may still receive its own result.
    public func value(
        for key: Key,
        cost: (Value) -> Int = { _ in 1 },
        orLoad loader: () throws -> Value
    ) rethrows -> Value {
        let (hit, token): (Value?, UUID?) = lock.withLock {
            if let hit = lookup(key, record: true) { return (.some(hit), nil) }
            var state = loading[key] ?? Loading(token: UUID(), count: 0)
            state.count += 1
            loading[key] = state
            return (nil, state.token)
        }
        if let hit { return hit }
        // A token always exists on a miss, including when Value itself is Optional.
        guard let token else { preconditionFailure("Missing load token") }
        do {
            let result = try loader()
            let resultCost = cost(result)
            precondition(resultCost >= 0, "MemoryCache cost must not be negative")
            return lock.withLock {
                guard completeLoad(for: key, token: token) else { return result }
                if let existing = lookup(key, record: false) { return existing }
                _ = store(result, for: key, cost: resultCost)
                return result
            }
        } catch {
            lock.withLock { _ = completeLoad(for: key, token: token) }
            throw error
        }
    }

    /// Invalidates the key, including outstanding lazy loads. Returns the old value if present.
    @discardableResult
    public func removeValue(for key: Key) -> Value? {
        lock.withLock {
            loading.removeValue(forKey: key)
            return removeEntry(for: key).map(\.value)
        }
    }

    public func removeAll(resetStatistics: Bool = false) {
        lock.withLock {
            entries.removeAll()
            order.removeAll()
            loading.removeAll()
            costTotal = 0
            if resetStatistics { counters = CacheStatistics() }
        }
    }

    /// Removes expired entries without starting a periodic timer.
    @discardableResult
    public func purgeExpired() -> Int {
        lock.withLock { purgeExpiredLocked(at: now()) }
    }

    private func lookup(_ key: Key, record: Bool) -> Value? {
        if let entry = entries[key] {
            if let expiry = entry.expiresAt, expiry <= now() {
                removeEntry(for: key)
                if policy.recordsStatistics { counters.expirations &+= 1 }
            } else {
                if record && policy.recordsStatistics { counters.hits &+= 1 }
                return .some(entry.value)
            }
        }
        if record && policy.recordsStatistics { counters.misses &+= 1 }
        return nil
    }

    private func completeLoad(for key: Key, token: UUID) -> Bool {
        guard var state = loading[key], state.token == token else { return false }
        state.count -= 1
        if state.count == 0 { loading.removeValue(forKey: key) }
        else { loading[key] = state }
        return true
    }

    @discardableResult
    private func removeEntry(for key: Key) -> Entry? {
        guard let removed = entries.removeValue(forKey: key) else { return nil }
        costTotal -= removed.cost
        if let index = order.firstIndex(of: key) { order.remove(at: index) }
        return removed
    }

    private func purgeExpiredLocked(at instant: ContinuousClock.Instant) -> Int {
        let expired = entries.compactMap { key, entry in
            entry.expiresAt.map { $0 <= instant } == true ? key : nil
        }
        for key in expired { removeEntry(for: key) }
        if policy.recordsStatistics { counters.expirations &+= UInt64(expired.count) }
        return expired.count
    }

    private func store(_ value: Value, for key: Key, cost: Int) -> Bool {
        let limit = policy.totalCostLimit ?? Int.max
        guard policy.countLimit > 0, cost <= limit, policy.timeToLive != .zero else { return false }
        // Remove the previous entry only after admission checks pass, so a rejected
        // insert leaves the existing value and its cost intact.
        removeEntry(for: key)
        let instant = now()
        if entries.count >= policy.countLimit || costTotal > limit - cost {
            _ = purgeExpiredLocked(at: instant)
        }
        while entries.count >= policy.countLimit || costTotal > limit - cost {
            guard let oldest = order.first else { return false }
            removeEntry(for: oldest)
            if policy.recordsStatistics { counters.evictions &+= 1 }
        }
        entries[key] = Entry(value: value, cost: cost, expiresAt: policy.timeToLive.map { instant.advanced(by: $0) })
        order.append(key)
        costTotal += cost
        if policy.recordsStatistics { counters.insertions &+= 1 }
        return true
    }
}
