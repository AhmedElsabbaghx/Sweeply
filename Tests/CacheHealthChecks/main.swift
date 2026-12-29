// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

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
actor CancellationEvidence {
    var observed = false
    func record(_ value: Bool) { observed = value }
}

@main
struct Checks {
    /// exit() skips deferred work, so the checks return first and their settings files are removed.
    @MainActor static func main() async {
        let failures = await run()
        exit(failures == 0 ? 0 : 1)
    }

    @MainActor static func run() async -> Int {
        var count = 0, failures = 0
        func check(_ ok: Bool, _ label: String) {
            count += 1
            if !ok { failures += 1; print("FAIL \(label)") }
        }
        let domain = "app.sweeply.cache-health-checks.\(UUID().uuidString)"
        let defaults = MemoryDefaults.named(domain)
        defer { remove(defaults, domain) }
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
        let cancellation = CancellationEvidence()
        let racing = CacheHealthRefresh(defaults: defaults) {
            let value = await pending.read()
            if Task.isCancelled { await cancellation.record(true) }
            return value
        }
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
        check(await cancellation.observed, "superseded read receives cancellation instead of merely discarding output")
        check(defaults.object(forKey: CacheHealthRefresh.baselineKey) as? Int64 == 100, "stale read cannot overwrite newest baseline")
        let emptyDefaults = MemoryDefaults.named(domain + ".empty")
        defer { remove(emptyDefaults, domain + ".empty") }
        let first = CacheHealthRefresh(defaults: emptyDefaults) { 2_500_000_000 }
        let firstValue = await first.measure()
        check(firstValue == 0, "first complete sample establishes baseline without invented growth")
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/cache-health-fixture-" + UUID().uuidString).resolvingSymlinksInPath()
        let fm = FileManager.default
        try! fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let cache = root.appendingPathComponent("cache")
        try! fm.createDirectory(at: cache, withIntermediateDirectories: true)
        let empty = await BackgroundCacheSizer.read(cache)
        check(empty == 0, "complete empty synthetic cache is zero")
        var expected: Int64 = 0
        for i in 0..<96 {
            let file = cache.appendingPathComponent("file-\(i)")
            try! Data(repeating: 7, count: 4096).write(to: file)
            let values = try! file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
            expected += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        let outside = root.appendingPathComponent("outside")
        try! fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try! Data(repeating: 8, count: 8192).write(to: outside.appendingPathComponent("must-not-count"))
        try! fm.createSymbolicLink(at: cache.appendingPathComponent("alias"), withDestinationURL: outside)
        let full = await BackgroundCacheSizer.read(cache)
        check(full == expected, "paced complete traversal matches allocated bytes without following aliases")
        let capped = await BackgroundCacheSizer.read(cache, limits: .init(entries: 32))
        check(capped == nil, "entry budget means incomplete, never partial total or zero")
        let expired = await BackgroundCacheSizer.read(cache, limits: .init(seconds: 0.001, batch: 1, pause: 0.01))
        check(expired == nil, "wall-time budget includes pacing and expires truthfully")
        let missing = await BackgroundCacheSizer.read(root.appendingPathComponent("missing"))
        check(missing == nil, "missing cache is unknown, not confirmed zero")
        let fileRoot = await BackgroundCacheSizer.read(cache.appendingPathComponent("file-0"))
        check(fileRoot == nil, "regular file cannot substitute for cache directory")
        let aliasRoot = await BackgroundCacheSizer.read(cache.appendingPathComponent("alias"))
        check(aliasRoot == nil, "symlink root refused")
        let cancelTask = Task { await BackgroundCacheSizer.read(cache, limits: .init(batch: 1, pause: 0.05)) }
        try? await Task.sleep(for: .milliseconds(10))
        cancelTask.cancel()
        let cancelled = await cancelTask.value
        check(cancelled == nil, "cancellation stops paced read without evidence")
        let replacement = root.appendingPathComponent("replacement")
        try! fm.createDirectory(at: replacement, withIntermediateDirectories: true)
        let rootChange = await BackgroundCacheSizer.read(cache, limits: .init(batch: 97), sleep: { _ in
            try FileManager.default.moveItem(at: cache, to: root.appendingPathComponent("old-cache"))
            try FileManager.default.moveItem(at: replacement, to: cache)
        })
        check(rootChange == nil, "root replacement during yield cannot publish previous tree total")
        defaults.set(Int64(100), forKey: CacheHealthRefresh.baselineKey)
        let incompleteRefresh = CacheHealthRefresh(defaults: defaults) { await BackgroundCacheSizer.read(root.appendingPathComponent("old-cache"), limits: .init(entries: 1)) }
        let noEvidence = await incompleteRefresh.measure()
        check(noEvidence == nil && defaults.object(forKey: CacheHealthRefresh.baselineKey) as? Int64 == 100, "bounded incomplete traversal preserves health baseline")
        let callerCancelled = CacheHealthRefresh(defaults: defaults) { try? await Task.sleep(for: .seconds(1)); return 0 }
        let caller = Task { await callerCancelled.measure() }
        await Task.yield(); caller.cancel()
        let callerResult = await caller.value
        check(callerResult == nil && defaults.object(forKey: CacheHealthRefresh.baselineKey) as? Int64 == 100, "cancelled caller cannot lower baseline")
        // Dealing with the warning ends it, even when most of the cache is still in use.
        let handledDefaults = MemoryDefaults.named(domain + ".handled")
        defer { remove(handledDefaults, domain + ".handled") }
        handledDefaults.set(Int64(866_570_240), forKey: CacheHealthRefresh.baselineKey)
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let size = Reader(3_600_000_000)
        let calm = CacheHealthRefresh(defaults: handledDefaults, now: { clock }) { await size.read() }
        func warns() async -> Bool { HealthRules.cacheIssue(growth: await calm.measure() ?? 0) != nil }
        check(await warns(), "growth warns before anything is cleaned")
        calm.markHandled()
        check(!(await warns()), "what is left after a cleanup is the new starting point")
        await size.set(1_000_000_000)
        _ = await calm.measure()
        clock += 3 * 86_400
        await size.set(4_000_000_000)
        check(!(await warns()), "apps refilling their caches in the first week is not growth")
        clock += 5 * 86_400
        await size.set(5_500_000_000)
        check(!(await warns()), "less than 2 GB above the settled size stays quiet")
        await size.set(6_000_000_000)
        check(await warns(), "real growth after the first week still warns")
        await size.set(nil)
        calm.markHandled()
        check(await calm.measure() == nil && handledDefaults.object(forKey: CacheHealthRefresh.baselineKey) == nil, "an unreadable cache sets no starting point")
        await size.set(6_000_000_000)
        check(!(await warns()), "the next complete reading becomes the starting point")
        let late = PendingReads()
        let crossing = CacheHealthRefresh(defaults: handledDefaults, now: { clock }) { await late.read() }
        let running = Task { await crossing.measure() }
        while await late.calls < 1 { await Task.yield() }
        crossing.markHandled()
        await late.finish(1, 9_000_000_000)
        check(await running.value == nil, "a reading that began before the cleanup cannot bring the warning back")
        check(HealthRules.cacheSettling(handled: clock, now: clock) && !HealthRules.cacheSettling(handled: nil, now: clock)
            && !HealthRules.cacheSettling(handled: clock, now: clock + 7 * 86_400) && !HealthRules.cacheSettling(handled: clock + 60, now: clock), "the quiet week has clear limits")
        let folder = URL(fileURLWithPath: "/fixture/Library/Caches")
        check(CacheHealthRefresh.isCleanup(moved: [URL(fileURLWithPath: "/fixture/a.jpg"), folder.appendingPathComponent("net.example")], cache: folder), "moving a cache counts as a cleanup")
        check(!CacheHealthRefresh.isCleanup(moved: [URL(fileURLWithPath: "/fixture/a.jpg"), URL(fileURLWithPath: "/fixture/Library/Caches-old/a")], cache: folder)
            && !CacheHealthRefresh.isCleanup(moved: [], cache: folder), "moving other files does not")
        print("\(count) checks, \(failures) failures")
        return failures
    }

    static func remove(_ defaults: UserDefaults, _ domain: String) { MemoryDefaults.stores[domain] = nil }
}

/// Settings held in memory. A real settings domain leaves a file in ~/Library/Preferences even after it is cleared.
final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    nonisolated(unsafe) static var stores: [String: MemoryDefaults] = [:]
    private var values: [String: Any] = [:]

    static func named(_ name: String) -> MemoryDefaults {
        if let store = stores[name] { return store }
        let store = MemoryDefaults(suiteName: nil)!
        stores[name] = store
        return store
    }

    override func object(forKey name: String) -> Any? { values[name] }
    override func string(forKey name: String) -> String? { values[name] as? String }
    override func integer(forKey name: String) -> Int { (values[name] as? NSNumber)?.intValue ?? 0 }
    override func double(forKey name: String) -> Double { (values[name] as? NSNumber)?.doubleValue ?? 0 }
    override func bool(forKey name: String) -> Bool { (values[name] as? NSNumber)?.boolValue ?? false }
    override func set(_ value: Any?, forKey name: String) { values[name] = value }
    override func set(_ value: Int, forKey name: String) { values[name] = value }
    override func set(_ value: Double, forKey name: String) { values[name] = value }
    override func set(_ value: Bool, forKey name: String) { values[name] = value }
    override func removeObject(forKey name: String) { values[name] = nil }
}
