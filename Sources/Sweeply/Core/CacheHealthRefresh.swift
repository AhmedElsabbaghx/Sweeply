// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Serial-numbered reads: an older scan cannot resurrect a resolved cache warning.
@MainActor
final class CacheHealthRefresh {
    static let baselineKey = "cacheBaselineBytes"
    static let handledKey = "cacheHandledAt"
    private let defaults: UserDefaults
    private let readSize: @Sendable () async -> Int64?
    private let now: () -> Date
    private var generation: UInt64 = 0
    private var worker: Task<Int64?, Never>?

    init(defaults: UserDefaults, now: @escaping () -> Date = Date.init, readSize: @escaping @Sendable () async -> Int64?) {
        self.defaults = defaults
        self.now = now
        self.readSize = readSize
    }

    /// The person cleaned the cache or opened it for review. What is left becomes the new starting point,
    /// and a reading that began earlier can no longer bring the warning back.
    func markHandled() {
        generation &+= 1
        worker?.cancel()
        worker = nil
        defaults.removeObject(forKey: Self.baselineKey)
        defaults.set(now().timeIntervalSince1970, forKey: Self.handledKey)
    }

    /// Only a move out of the measured folder is a cache cleanup; trashing a photo says nothing about the cache.
    nonisolated static func isCleanup(moved: [URL], cache: URL) -> Bool {
        let root = cache.standardizedFileURL.path + "/"
        return moved.contains { $0.standardizedFileURL.path.hasPrefix(root) }
    }

    /// nil means stale/incomplete, never a confirmed zero. No baseline change on an incomplete read.
    func measure() async -> Int64? {
        generation &+= 1
        let request = generation
        worker?.cancel()
        let readSize = readSize
        let task = Task { await readSize() }
        worker = task
        let value = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        guard request == generation else { return nil }
        worker = nil
        guard !Task.isCancelled, !task.isCancelled, let current = value, current >= 0 else { return nil }
        let handled = (defaults.object(forKey: Self.handledKey) as? Double).map(Date.init(timeIntervalSince1970:))
        let baseline = HealthRules.cacheBaseline(saved: defaults.object(forKey: Self.baselineKey) as? Int64, current: current,
                                                 settling: HealthRules.cacheSettling(handled: handled, now: now()))
        defaults.set(baseline, forKey: Self.baselineKey)
        return max(current - baseline, 0)
    }
}
