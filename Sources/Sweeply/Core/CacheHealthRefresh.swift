// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Serial-numbered reads: an older scan cannot resurrect a resolved cache warning.
@MainActor
final class CacheHealthRefresh {
    static let baselineKey = "cacheBaselineBytes"
    private let defaults: UserDefaults
    private let readSize: @Sendable () async -> Int64?
    private var generation: UInt64 = 0
    private var worker: Task<Int64?, Never>?

    init(defaults: UserDefaults, readSize: @escaping @Sendable () async -> Int64?) {
        self.defaults = defaults
        self.readSize = readSize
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
        let baseline = HealthRules.cacheBaseline(saved: defaults.object(forKey: Self.baselineKey) as? Int64, current: current)
        defaults.set(baseline, forKey: Self.baselineKey)
        return max(current - baseline, 0)
    }
}
