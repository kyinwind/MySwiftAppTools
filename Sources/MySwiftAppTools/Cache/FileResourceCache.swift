import Foundation

/// File resource identity. Revision must change when file content or decode parameters change.
/// For immutable packaged resources, an explicit fixed revision such as "bundled-v1" is sufficient.
public struct FileResourceKey: Hashable, Sendable {
    public let url: URL
    public let revision: String

    public init(url: URL, revision: String) {
        precondition(url.isFileURL, "FileResourceKey requires a file URL")
        self.url = url.standardizedFileURL
        self.revision = revision
    }
}

/// Reads and optionally decodes files once per URL/revision, then reuses the in-memory result.
/// Does not write files, inspect modification dates on cache hits, or manage sandbox permissions.
/// Callers must provide stable revision keys and validate access before using sensitive resources.
public final class FileResourceCache<Value: Sendable>: Sendable {
    private let cache: ComputationCache<FileResourceKey, Value>

    public init(policy: MemoryCachePolicy = .init(countLimit: 64)) {
        cache = ComputationCache(policy: policy)
    }

    public func value(
        at url: URL,
        revision: String,
        priority: TaskPriority? = .utility,
        cost: @escaping @Sendable (Value) -> Int = { _ in 1 },
        orLoad loader: @escaping @Sendable (URL) async throws -> Value
    ) async throws -> Value {
        let key = FileResourceKey(url: url, revision: revision)
        return try await cache.value(for: key, priority: priority, cost: cost) {
            // Use the caller's original URL, preserving its file access context.
            try await loader(url)
        }
    }

    public func valueIfCached(at url: URL, revision: String) async -> Value? {
        await cache.value(for: FileResourceKey(url: url, revision: revision))
    }

    @discardableResult
    public func removeValue(at url: URL, revision: String, cancelInFlight: Bool = false) async -> Value? {
        await cache.removeValue(for: FileResourceKey(url: url, revision: revision), cancelInFlight: cancelInFlight)
    }

    public func removeAll(cancelInFlight: Bool = false, resetStatistics: Bool = false) async {
        await cache.removeAll(cancelInFlight: cancelInFlight, resetStatistics: resetStatistics)
    }

    /// Removes expired entries without starting a periodic timer.
    @discardableResult
    public func purgeExpired() async -> Int { await cache.purgeExpired() }

    public var count: Int { get async { await cache.count } }
    public var totalCost: Int { get async { await cache.totalCost } }
    public var statistics: CacheStatistics? { get async { await cache.statistics } }
}

public extension FileResourceCache where Value == Data {
    /// Cost is measured in bytes. Set a totalCostLimit in the policy to enforce a byte budget.
    func data(at url: URL, revision: String) async throws -> Data {
        try await value(at: url, revision: revision, cost: { $0.count }) { url in
            try Data(contentsOf: url)
        }
    }
}
