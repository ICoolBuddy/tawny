import Foundation

/// What is in the cache and when it was last looked at, so that no start has to go through all the files.
public struct CacheIndex: Codable, Equatable, Sendable {
    public enum Pool: String, Codable, Sendable, CaseIterable {
        case pictures
        /// GIFs and videos.
        case motion
    }
    public struct Entry: Codable, Equatable, Sendable {
        public var bytes: Int64
        public var used: Date
        public var pool: Pool
    }
    public private(set) var entries: [String: Entry] = [:]
    private var sums: [String: Int64] = [:]

    public init() {}

    public mutating func add(_ name: String, bytes: Int64, pool: Pool, at now: Date) {
        forget(name)
        entries[name] = Entry(bytes: bytes, used: now, pool: pool)
        sums[pool.rawValue, default: 0] += bytes
    }
    public mutating func use(_ name: String, at now: Date) { entries[name]?.used = now }
    public mutating func forget(_ name: String) {
        guard let old = entries.removeValue(forKey: name) else { return }
        sums[old.pool.rawValue, default: 0] -= old.bytes
    }
    public func bytes(in pool: Pool) -> Int64 { sums[pool.rawValue] ?? 0 }
    public var bytes: Int64 { Pool.allCases.reduce(0) { $0 + bytes(in: $1) } }

    /// The share of a pool: pictures are small and looked at often, videos are few and large.
    public static func limit(of pool: Pool, total: Int64) -> Int64 { pool == .pictures ? total * 3 / 10 : total * 7 / 10 }

    /// Takes the names out that have to go: the longest unused first, down to nine tenths, so that not every new file has to clear one away. `free` is what the device has left; `keepFree` stays free.
    public mutating func evict(total: Int64, free: Int64, keepFree: Int64 = 1_000_000_000, pinned: Set<String> = []) -> [String] {
        var gone: [String] = []
        // When the device itself is short, the cache is what gives way.
        let short = keepFree - free, allowed = short > 0 ? max(0, min(total, bytes - short)) : total
        for pool in Pool.allCases {
            let limit = Self.limit(of: pool, total: allowed)
            guard bytes(in: pool) > limit else { continue }
            for (name, _) in entries.filter({ $0.value.pool == pool && !pinned.contains($0.key) }).sorted(by: { ($0.value.used, $0.key) < ($1.value.used, $1.key) }) {
                if bytes(in: pool) <= limit * 9 / 10 { break }
                forget(name)
                gone.append(name)
            }
        }
        return gone
    }
}
