// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

struct PerformanceProcessCounter: Sendable {
    let pid: Int32
    let startSeconds: UInt64
    let startMicroseconds: UInt64
    let name: String
    let cpuSeconds: Double
    var identity: String { "\(pid):\(startSeconds):\(startMicroseconds)" }
}
struct PerformanceProcessUsage: Sendable {
    let identity: String
    let pid: Int32
    let name: String
    let cpuCores: Double // 1.0 = one logical CPU fully occupied, may legitimately exceed 1.
}
struct PerformanceProcessSnapshot: Sendable {
    let uptime: TimeInterval
    let counters: [PerformanceProcessCounter]
    let unreadable: Int
    let truncated: Bool
    static func usages(before: Self, after: Self, cpuCount: Int) -> [PerformanceProcessUsage] {
        let elapsed = after.uptime - before.uptime
        guard before.uptime.isFinite, before.uptime >= 0, after.uptime.isFinite,
              elapsed.isFinite, (0.05...5).contains(elapsed), cpuCount > 0 else { return [] }
        let old = Dictionary(before.counters.map { ($0.identity, $0) }, uniquingKeysWith: { first, _ in first })
        return after.counters.compactMap { item in
            guard let previous = old[item.identity], item.cpuSeconds.isFinite, previous.cpuSeconds.isFinite,
                  previous.cpuSeconds >= 0, item.cpuSeconds >= previous.cpuSeconds else { return nil }
            let cores = (item.cpuSeconds - previous.cpuSeconds) / elapsed
            // Reject physically impossible deltas rather than attributing a counter/reset anomaly.
            guard cores.isFinite, cores >= 0, cores <= Double(cpuCount) * 1.05 else { return nil }
            return PerformanceProcessUsage(identity: item.identity, pid: item.pid, name: item.name, cpuCores: cores)
        }.sorted { $0.cpuCores > $1.cpuCores }
    }
}

enum PerformanceProcesses {
    static func snapshot(cancelled: () -> Bool = { false }) -> PerformanceProcessSnapshot {
        let now = ProcessInfo.processInfo.systemUptime
        let limit = 4096
        var pids = [Int32](repeating: 0, count: limit)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard count > 0 else { return .init(uptime: now, counters: [], unreadable: 1, truncated: false) }
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom > 0, timebase.numer > 0 else {
            return .init(uptime: now, counters: [], unreadable: Int(count), truncated: count >= limit)
        }
        // Kernel fill_taskprocinfo returns recount_times_mach counters (absolute-time units).
        let secondsPerTick = Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
        var counters: [PerformanceProcessCounter] = []
        var unreadable = 0
        for pid in pids.prefix(min(Int(count), limit)) where pid > 0 {
            if cancelled() { break }
            var value = proc_taskallinfo()
            let bytes = proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &value, Int32(MemoryLayout<proc_taskallinfo>.size))
            guard bytes == MemoryLayout<proc_taskallinfo>.size else { unreadable += 1; continue }
            let name = withUnsafeBytes(of: value.pbsd.pbi_name) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            counters.append(.init(pid: pid, startSeconds: value.pbsd.pbi_start_tvsec,
                startMicroseconds: value.pbsd.pbi_start_tvusec, name: name.isEmpty ? AppLanguage.text("عملية \(pid)", "Process \(pid)") : name,
                cpuSeconds: (Double(value.ptinfo.pti_total_user) + Double(value.ptinfo.pti_total_system)) * secondsPerTick))
        }
        return .init(uptime: now, counters: counters, unreadable: unreadable, truncated: count >= limit)
    }
}
