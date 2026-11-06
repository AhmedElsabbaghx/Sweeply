import Foundation

/// Serial-numbered reads: an older scan cannot resurrect a resolved cache warning.
@MainActor
final class CacheHealthRefresh {
    static let baselineKey = "cacheBaselineBytes"
    private let defaults: UserDefaults
    private let readSize: @Sendable () async -> Int64?
    private var generation: UInt64 = 0

    init(defaults: UserDefaults, readSize: @escaping @Sendable () async -> Int64?) {
        self.defaults = defaults
        self.readSize = readSize
    }

    /// nil means stale/incomplete, never a confirmed zero. No baseline change on an incomplete read.
    func measure() async -> Int64? {
        generation &+= 1
        let request = generation
        guard let current = await readSize(), current >= 0, request == generation else { return nil }
        let baseline = HealthRules.cacheBaseline(saved: defaults.object(forKey: Self.baselineKey) as? Int64, current: current)
        defaults.set(baseline, forKey: Self.baselineKey)
        return max(current - baseline, 0)
    }
}
