import Foundation

actor Reader {
    var value: Int64?
    init(_ value: Int64?) { self.value = value }
    func set(_ value: Int64?) { self.value = value }
    func read() -> Int64? { value }
}
actor PendingReads {
    var calls = 0
    var waits: [Int: CheckedContinuation<Int64?, Never>] = [:]
    func read() async -> Int64? {
        calls += 1
        let call = calls
        return await withCheckedContinuation { waits[call] = $0 }
    }
    func finish(_ call: Int, _ value: Int64?) { waits.removeValue(forKey: call)!.resume(returning: value) }
}
@main
struct Checks {
    @MainActor static func main() async {
        var count = 0, failures = 0
        func check(_ ok: Bool, _ label: String) {
            count += 1
            if !ok { failures += 1; print("FAIL \(label)") }
        }
        let domain = "app.sweeply.cache-health-checks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(Int64(1_000_000_000), forKey: CacheHealthRefresh.baselineKey)
        let reader = Reader(4_000_000_000)
        let refresh = CacheHealthRefresh(defaults: defaults) { await reader.read() }
        let high = await refresh.measure()
        check(high == 3_000_000_000, "growth measured relative to the prior baseline")
        check(HealthRules.cacheIssue(growth: high!) != nil, "high cache creates warning")
        let repeated = await refresh.measure()
        check(repeated == high, "seeing the warning does not acknowledge away the growth")
        let other = HealthIssue(kind: .memory, title: "memory", detail: "preserve me")
        let before = [other, HealthRules.cacheIssue(growth: high!)!]
        await reader.set(1_000_000_000)
        let cleaned = await refresh.measure()
        check(cleaned == 0, "post-cleanup measurement immediately resolves the growth")
        let after = HealthRules.replacingCacheIssue(in: before, growth: cleaned!)
        check(after == [other], "cache cleanup preserves unrelated warning")
        check(HealthRules.replacingCacheIssue(in: [before.last!], growth: 0).isEmpty, "sole warning clears and allows an all-clear indicator")
        await reader.set(3_500_000_000)
        let partialCleanup = await refresh.measure()
        check(HealthRules.cacheIssue(growth: partialCleanup!) != nil, "remaining real growth keeps the warning")
        await reader.set(nil)
        let incomplete = await refresh.measure()
        check(incomplete == nil, "incomplete read is unknown, never a zero measurement")
        check(defaults.object(forKey: CacheHealthRefresh.baselineKey) as? Int64 == 1_000_000_000, "incomplete read preserves comparison baseline")
        await reader.set(-1)
        let invalid = await refresh.measure()
        check(invalid == nil, "negative reader output cannot declare resolution")
        check(HealthRules.cacheIssue(growth: 2_000_000_000) != nil, "exact growth threshold remains a warning")
        check(HealthRules.cacheIssue(growth: 1_999_999_999) == nil, "below threshold clears cache warning")
        await reader.set(500_000_000)
        let lower = await refresh.measure()
        check(lower == 0 && defaults.object(forKey: CacheHealthRefresh.baselineKey) as? Int64 == 500_000_000, "confirmed cleanup lowers future baseline")
        let pending = PendingReads()
        let racing = CacheHealthRefresh(defaults: defaults) { await pending.read() }
        let old = Task { await racing.measure() }
        while await pending.calls < 1 { await Task.yield() }
        let fresh = Task { await racing.measure() }
        while await pending.calls < 2 { await Task.yield() }
        await pending.finish(2, 100)
        let freshValue = await fresh.value
        check(freshValue == 0, "latest post-cleanup read clears growth")
        await pending.finish(1, 9_000_000_000)
        let oldValue = await old.value
        check(oldValue == nil, "late pre-cleanup read cannot resurrect the warning")
        check(defaults.object(forKey: CacheHealthRefresh.baselineKey) as? Int64 == 100, "stale read cannot overwrite newest baseline")
        let emptyDefaults = UserDefaults(suiteName: domain + ".empty")!
        defer { emptyDefaults.removePersistentDomain(forName: domain + ".empty") }
        let first = CacheHealthRefresh(defaults: emptyDefaults) { 2_500_000_000 }
        let firstValue = await first.measure()
        check(firstValue == 0, "first complete sample establishes baseline without invented growth")
        print("\(count) checks, \(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }
}
