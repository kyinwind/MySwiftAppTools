import Foundation

/// Asynchronous lazy cache: simultaneous misses of the same key share one Task.
/// Work executes in a detached task, never on the cache actor. Capture only Sendable inputs.
/// Failures are not cached. Distinct keys are not concurrency-limited by this cache.
public actor ComputationCache<Key: Hashable & Sendable, Value: Sendable> {
    private struct Loaded: Sendable {
        let value: Value
        let cost: Int
    }
    private struct Flight {
        let id: UUID
        let task: Task<Loaded, Error>
    }

    private let memory: MemoryCache<Key, Value>
    private var flights: [Key: Flight] = [:]

    public init(policy: MemoryCachePolicy = .init()) {
        memory = MemoryCache(policy: policy)
    }

    public var count: Int { memory.count }
    public var totalCost: Int { memory.totalCost }
    public var statistics: CacheStatistics? { memory.statistics }
    public var inFlightCount: Int { flights.count }

    public func value(for key: Key) -> Value? { memory.value(for: key) }

    /// The first caller supplies the loader/cost/priority for all concurrent callers of a key.
    /// A cancelled waiter does not cancel shared work; it checks cancellation before and after
    /// awaiting the shared task. Cancellation of an individual waiter is not an immediate wakeup.
    public func value(
        for key: Key,
        priority: TaskPriority? = nil,
        cost: @escaping @Sendable (Value) -> Int = { _ in 1 },
        orLoad loader: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        try Task.checkCancellation()
        if let cached = memory.value(for: key) { return cached }
        let flight: Flight
        if let existing = flights[key] {
            flight = existing
        } else {
            let task = Task.detached(priority: priority) {
                let value = try await loader()
                let resultCost = cost(value)
                precondition(resultCost >= 0, "MemoryCache cost must not be negative")
                return Loaded(value: value, cost: resultCost)
            }
            flight = Flight(id: UUID(), task: task)
            flights[key] = flight
        }
        do {
            let result = try await flight.task.value
            // Actor reentrancy: only the currently registered flight may populate the cache.
            if flights[key]?.id == flight.id {
                flights.removeValue(forKey: key)
                memory.insert(result.value, for: key, cost: result.cost)
            }
            try Task.checkCancellation()
            return result.value
        } catch {
            if flights[key]?.id == flight.id { flights.removeValue(forKey: key) }
            try Task.checkCancellation()
            throw error
        }
    }

    /// Replaces a key. The old task cannot overwrite the new value.
    @discardableResult
    public func insert(_ value: Value, for key: Key, cost: Int = 1, cancelInFlight: Bool = false) -> Bool {
        // Store first: if the value is rejected by policy, keep the existing value and
        // let any in-flight load still publish its result.
        guard memory.insert(value, for: key, cost: cost) else { return false }
        invalidateFlight(for: key, cancel: cancelInFlight)
        return true
    }

    /// Invalidates cached and in-flight results. Existing callers can still receive an old result
    /// if the loader completes; use a new revision key to distinguish business-state versions.
    @discardableResult
    public func removeValue(for key: Key, cancelInFlight: Bool = false) -> Value? {
        invalidateFlight(for: key, cancel: cancelInFlight)
        return memory.removeValue(for: key)
    }

    public func removeAll(cancelInFlight: Bool = false, resetStatistics: Bool = false) {
        if cancelInFlight {
            for flight in flights.values { flight.task.cancel() }
        }
        flights.removeAll()
        memory.removeAll(resetStatistics: resetStatistics)
    }

    @discardableResult
    public func purgeExpired() -> Int { memory.purgeExpired() }

    private func invalidateFlight(for key: Key, cancel: Bool) {
        let previous = flights.removeValue(forKey: key)
        if cancel { previous?.task.cancel() }
    }
}
