// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Dispatch

enum MemoryPressureLevel: Int, Sendable, Comparable {
    case normal, warning, critical
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    var title: String {
        switch self { case .normal: AppLanguage.text("طبيعي", "Normal"); case .warning: AppLanguage.text("تحذير", "Warning"); case .critical: AppLanguage.text("حرج", "Critical") }
    }
    static func from(_ flags: DispatchSource.MemoryPressureEvent) -> Self? {
        if flags.contains(.critical) { return .critical }
        if flags.contains(.warning) { return .warning }
        if flags.contains(.normal) { return .normal }
        return nil
    }
}

struct MemoryPressureObservation: Sendable {
    let level: MemoryPressureLevel
    let uptime: TimeInterval
    func isRecent(at now: TimeInterval) -> Bool {
        uptime.isFinite && now.isFinite && (0...60).contains(now - uptime)
    }
}

/// Notifications are evidence, not a synchronous reading of Activity Monitor's graph.
/// No notification means unknown. Source lifetime is confined to one capture.
final class PerformanceMemoryPressure: @unchecked Sendable {
    private let lock = NSLock()
    private var latest: MemoryPressureObservation?
    private var source: DispatchSourceMemoryPressure?
    init(observeSystem: Bool = true) {
        guard observeSystem else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical],
            queue: DispatchQueue(label: "app.sweeply.performance-pressure", qos: .utility))
        self.source = source
        source.setEventHandler { [weak self, weak source] in
            guard let flags = source?.data else { return }
            self?.record(flags, at: ProcessInfo.processInfo.systemUptime)
        }
        source.resume()
    }
    deinit { source?.cancel() }
    func stop() { source?.cancel(); source = nil }
    func record(_ flags: DispatchSource.MemoryPressureEvent, at uptime: TimeInterval) {
        guard let level = MemoryPressureLevel.from(flags), uptime.isFinite else { return }
        lock.lock(); defer { lock.unlock() }
        if let latest, latest.uptime > uptime { return }
        latest = .init(level: level, uptime: uptime)
    }
    func observation(at uptime: TimeInterval) -> MemoryPressureObservation? {
        lock.lock(); defer { lock.unlock() }
        guard let latest, latest.isRecent(at: uptime) else { return nil }
        return latest
    }
}
