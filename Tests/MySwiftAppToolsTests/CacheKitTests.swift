import Foundation
import Testing
@testable import MySwiftAppTools

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var instant = ContinuousClock().now
    func now() -> ContinuousClock.Instant { lock.withLock { instant } }
    func advance(_ duration: Duration) { lock.withLock { instant = instant.advanced(by: duration) } }
}

private enum SampleError: Error { case failed }

@Suite("MemoryCache")
struct MemoryCacheTests {
    @Test func lazyLookupAndStatistics() throws {
        let cache = MemoryCache<String, Int>(policy: .init(recordsStatistics: true))
        var loads = 0
        for _ in 0..<10 {
            let result = cache.value(for: "a") { loads += 1; return 42 }
            #expect(result == 42)
        }
        #expect(loads == 1)
        #expect(cache.statistics?.hits == 9)
        #expect(cache.statistics?.misses == 1)
        #expect(cache.statistics?.insertions == 1)
        #expect(cache.statistics?.hitRate == 0.9)
        #expect(MemoryCache<String, Int>().statistics == nil)
    }

    @Test func capacityCostAndFIFO() {
        let cache = MemoryCache<String, Int>(policy: .init(countLimit: 2, totalCostLimit: 5, recordsStatistics: true))
        #expect(cache.insert(1, for: "a", cost: 2))
        #expect(cache.insert(2, for: "b", cost: 2))
        #expect(cache.value(for: "a") == 1) // FIFO hit does not change order.
        #expect(cache.insert(3, for: "c", cost: 3))
        #expect(cache.value(for: "a") == nil)
        #expect(cache.value(for: "b") == 2)
        #expect(cache.totalCost == 5)
        #expect(cache.count == 2)
        #expect(cache.statistics?.evictions == 1)
        #expect(!cache.insert(9, for: "too-large", cost: 6))
        #expect(cache.count == 2)
        #expect(cache.insert(4, for: "b", cost: 1))
        #expect(cache.totalCost == 4)
        #expect(cache.removeValue(for: "c") == 3)
        #expect(cache.totalCost == 1)
    }

    @Test func policyIsSharedAcrossAllLayers() async throws {
        // 显式写出类型名：三层的策略是同一个公开类型，改名时这里会先报错。
        let policy = MemoryCachePolicy(
            countLimit: 4,
            totalCostLimit: 8,
            timeToLive: .seconds(30),
            recordsStatistics: true
        )
        let memory = MemoryCache<String, Int>(policy: policy)
        let computed = ComputationCache<String, Int>(policy: policy)
        let files = FileResourceCache<Data>(policy: policy)

        #expect(memory.policy.countLimit == 4)
        #expect(memory.policy.totalCostLimit == 8)
        #expect(memory.policy.timeToLive == .seconds(30))
        #expect(memory.policy.recordsStatistics)
        #expect(await computed.count == 0)
        #expect(await files.count == 0)
    }

    @Test func ttlAndPurge() {
        let clock = TestClock()
        let cache = MemoryCache<String, Int>(policy: .init(timeToLive: .seconds(2), recordsStatistics: true), now: { clock.now() })
        cache.insert(1, for: "a")
        clock.advance(.seconds(1))
        cache.insert(2, for: "b")
        #expect(cache.value(for: "a") == 1)
        clock.advance(.seconds(1))
        #expect(cache.value(for: "a") == nil)
        #expect(cache.value(for: "b") == 2)
        clock.advance(.seconds(1))
        #expect(cache.purgeExpired() == 1)
        #expect(cache.count == 0)
        #expect(cache.statistics?.expirations == 2)
    }

    @Test func optionalValueIsAHit() {
        let cache = MemoryCache<String, Int?>()
        var loads = 0
        for _ in 0..<3 {
            let value = cache.value(for: "nil") { loads += 1; return nil }
            #expect(value == nil)
        }
        #expect(loads == 1)
        #expect(cache.count == 1)
    }

    @Test func failureDoesNotCache() throws {
        let cache = MemoryCache<String, Int>()
        #expect(throws: SampleError.self) { try cache.value(for: "a") { throw SampleError.failed } }
        #expect(cache.count == 0)
        #expect(cache.value(for: "a") { 9 } == 9)
    }

    @Test func invalidateDuringLoad() {
        let cache = MemoryCache<String, Int>()
        let value = cache.value(for: "a") {
            cache.removeValue(for: "a")
            cache.insert(2, for: "a")
            return 1
        }
        #expect(value == 1)
        #expect(cache.value(for: "a") == 2)
        let another = cache.value(for: "b") {
            cache.removeAll()
            return 3
        }
        #expect(another == 3)
        #expect(cache.value(for: "b") == nil)
    }

    @Test func failedInsertKeepsExistingValue() {
        let cache = MemoryCache<String, Int>(policy: .init(countLimit: 4, totalCostLimit: 10))
        #expect(cache.insert(1, for: "a", cost: 2))
        // 超限的替换必须失败，且不能把同 key 的旧值一起删掉。
        #expect(!cache.insert(9, for: "a", cost: 20))
        #expect(cache.value(for: "a") == 1)
        #expect(cache.totalCost == 2)
        // 零容量同理：不存储，但也不该破坏已有内容。
        let zero = MemoryCache<String, Int>(policy: .init(countLimit: 0))
        #expect(!zero.insert(1, for: "b"))
    }

    @Test func zeroCapacityAndZeroTTL() {
        let disabled = MemoryCache<String, Int>(policy: .init(countLimit: 0))
        #expect(disabled.value(for: "a") { 1 } == 1)
        #expect(disabled.value(for: "a") == nil)
        let expires = MemoryCache<String, Int>(policy: .init(timeToLive: .zero))
        #expect(!expires.insert(1, for: "a"))
    }

    @Test func concurrentAccess() async {
        let cache = MemoryCache<Int, Int>(policy: .init(countLimit: 64))
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<1000 {
                group.addTask {
                    cache.insert(i, for: i)
                    _ = cache.value(for: i)
                    if i.isMultiple(of: 5) { cache.removeValue(for: i) }
                }
            }
        }
        #expect(cache.count <= 64)
        #expect(cache.totalCost == cache.count)
    }
}

private actor Gate {
    private var opened = false
    private var entered = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var observers: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        entered = true
        for observer in observers { observer.resume() }
        observers.removeAll()
        if !opened { await withCheckedContinuation { waiters.append($0) } }
    }
    func waitUntilEntered() async {
        if !entered { await withCheckedContinuation { observers.append($0) } }
    }
    func open() {
        opened = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }
}

private actor LoadCounter {
    private(set) var count = 0
    func increment() { count += 1 }
}

@Suite("ComputationCache")
struct ComputationCacheTests {
    @Test func sharedConcurrentMiss() async throws {
        let cache = ComputationCache<String, Int>(policy: .init(recordsStatistics: true))
        let counter = LoadCounter()
        let gate = Gate()
        let first = Task {
            try await cache.value(for: "a") {
                await counter.increment()
                await gate.wait()
                return 42
            }
        }
        await gate.waitUntilEntered()
        let second = Task {
            try await cache.value(for: "a") {
                await counter.increment()
                return 99
            }
        }
        // Wait until the second request has performed its lookup (not a timing guess).
        while await cache.statistics?.misses != 2 { await Task.yield() }
        #expect(await cache.inFlightCount == 1)
        await gate.open()
        #expect(try await first.value == 42)
        #expect(try await second.value == 42)
        #expect(await counter.count == 1)
        #expect(await cache.inFlightCount == 0)
        #expect(await cache.value(for: "a") == 42)
    }

    @Test func oldFlightCannotOverwriteReplacement() async throws {
        let cache = ComputationCache<String, Int>()
        let gate = Gate()
        let old = Task {
            try await cache.value(for: "a") { await gate.wait(); return 1 }
        }
        await gate.waitUntilEntered()
        await cache.removeValue(for: "a")
        #expect(try await cache.value(for: "a") { 2 } == 2)
        await gate.open()
        #expect(try await old.value == 1)
        #expect(await cache.value(for: "a") == 2)
    }

    @Test func failedInsertKeepsExistingValue() async {
        let cache = ComputationCache<String, Int>(policy: .init(countLimit: 4, totalCostLimit: 10))
        #expect(await cache.insert(1, for: "a", cost: 2))
        #expect(await cache.insert(9, for: "a", cost: 20) == false)
        #expect(await cache.value(for: "a") == 1)
    }

    @Test func errorsAreRetried() async throws {
        let cache = ComputationCache<String, Int>()
        await #expect(throws: SampleError.self) {
            try await cache.value(for: "a") { throw SampleError.failed }
        }
        #expect(await cache.inFlightCount == 0)
        #expect(await cache.value(for: "a") == nil)
        #expect(try await cache.value(for: "a") { 7 } == 7)
    }

    @Test func cancelledWaiterDoesNotCancelSharedWork() async throws {
        let cache = ComputationCache<String, Int>(policy: .init(recordsStatistics: true))
        let gate = Gate()
        let first = Task { try await cache.value(for: "a") { await gate.wait(); return 10 } }
        await gate.waitUntilEntered()
        let second = Task { try await cache.value(for: "a") { 99 } }
        while await cache.statistics?.misses != 2 { await Task.yield() }
        second.cancel()
        await gate.open()
        #expect(try await first.value == 10)
        await #expect(throws: CancellationError.self) { try await second.value }
        #expect(await cache.value(for: "a") == 10)
    }
}

@Suite("FileResourceCache")
struct FileResourceCacheTests {
    @Test func fileRevisionAndCost() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let first = Data("one".utf8)
        let second = Data("newer".utf8)
        try first.write(to: url)
        let cache = FileResourceCache<Data>(policy: .init(countLimit: 4, totalCostLimit: 20))
        #expect(try await cache.data(at: url, revision: "1") == first)
        try second.write(to: url)
        #expect(try await cache.data(at: url, revision: "1") == first)
        #expect(try await cache.data(at: url, revision: "2") == second)
        #expect(await cache.totalCost == first.count + second.count)
        #expect(await cache.removeValue(at: url, revision: "1") == first)
        #expect(await cache.count == 1)
    }
}
