// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Combine

enum PerformanceWindow: Int, CaseIterable, Identifiable, Sendable {
    case quick = 12, standard = 30, extended = 60
    var id: Int { rawValue }
    var seconds: TimeInterval { TimeInterval(rawValue) }
    var targetSamples: Int { rawValue / 2 + 1 }
    var title: String { AppLanguage.text("\(rawValue) ثانية", "\(rawValue) seconds") }
    static func supported(_ seconds: TimeInterval) -> Self {
        allCases.first { $0.seconds == seconds } ?? .quick
    }
}

private actor PerformanceWorker {
    private var sampler = PerformanceSampler()
    func sample(pressure: MemoryPressureObservation?) -> PerformanceSample {
        sampler.sample(pressure: pressure, cancelled: { Task.isCancelled })
    }
}

@MainActor
final class PerformanceCapture: ObservableObject {
    @Published private(set) var report: PerformanceReport?
    @Published private(set) var baseline: PerformanceReport?
    @Published var selectedWindow: PerformanceWindow = .quick
    @Published private(set) var activeWindow: PerformanceWindow = .quick
    @Published private(set) var running = false
    @Published private(set) var sampleCount = 0
    @Published private(set) var cancelled = false
    @Published private(set) var waitingForPreviousRead = false
    @Published private(set) var failureMessage: String?
    @Published private(set) var startedUptime: TimeInterval?

    private var task: Task<Void, Never>?
    private var drainingTask: Task<Void, Never>?
    private var generation = 0
    private let sampleOverride: (@Sendable () async -> PerformanceSample)?
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    private let uptime: @Sendable () -> TimeInterval
    private let now: @Sendable () -> Date

    /// Defaults use the real sampler/clock; injected dependencies allow fast, deterministic lifecycle checks.
    init(sample: (@Sendable () async -> PerformanceSample)? = nil,
         sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
         uptime: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         now: @escaping @Sendable () -> Date = { Date() }) {
        sampleOverride = sample; self.sleep = sleep; self.uptime = uptime; self.now = now
    }

    func elapsed(at currentUptime: TimeInterval) -> TimeInterval {
        guard let startedUptime, currentUptime.isFinite, startedUptime.isFinite else { return 0 }
        return max(0, currentUptime - startedUptime)
    }

    func progress(at currentUptime: TimeInterval) -> Double {
        min(1, elapsed(at: currentUptime) / activeWindow.seconds)
    }

    /// Duplicate starts do nothing. A restart drains the previous cancelled read before creating a sampler.
    func start(duration: TimeInterval? = nil) {
        guard !running else { return }
        generation += 1
        let token = generation
        let previous = drainingTask
        let window = duration.map(PerformanceWindow.supported) ?? selectedWindow
        activeWindow = window
        running = true; sampleCount = 0; cancelled = false
        failureMessage = nil; startedUptime = nil
        waitingForPreviousRead = previous != nil
        task = Task { [weak self, sampleOverride, sleep, uptime, now] in
            await previous?.value
            guard let self, !Task.isCancelled, self.generation == token else { return }
            self.drainingTask = nil
            self.waitingForPreviousRead = false
            let pressure = PerformanceMemoryPressure(observeSystem: sampleOverride == nil)
            defer { pressure.stop() }
            let sampler = PerformanceWorker()
            let start = uptime()
            self.startedUptime = start
            var samples: [PerformanceSample] = []
            do {
                for index in 0..<window.targetSamples {
                    // Absolute deadlines prevent sampler overhead accumulating into every two-second interval.
                    let delay = start + Double(index * 2) - uptime()
                    if delay > 0 { try await sleep(delay) }
                    guard !Task.isCancelled, self.generation == token else { return }
                    let captured: PerformanceSample
                    if let sampleOverride { captured = await sampleOverride() }
                    else { captured = await sampler.sample(pressure: pressure.observation(at: uptime())) }
                    guard !Task.isCancelled, self.generation == token else { return }
                    samples.append(captured)
                    self.sampleCount = samples.count
                }
                self.report = .init(capturedAt: now(), samples: samples, requestedWindow: window)
                self.running = false
                self.task = nil
            } catch {
                guard !Task.isCancelled, self.generation == token else { return }
                self.failureMessage = AppLanguage.text("القياس ماكملش؛ العينات الجزئية اتستبعدت. أعد القياس.", "Measurement incomplete. Partial samples were discarded. Measure again.")
                self.running = false
                self.task = nil
            }
        }
    }

    func cancel() {
        guard running else { return }
        generation += 1
        task?.cancel()
        drainingTask = task
        task = nil
        running = false
        waitingForPreviousRead = false
        cancelled = true
    }

    func keepBaseline(at date: Date = Date()) {
        guard !running, let report, report.isSufficient, report.isFresh(at: date) else { return }
        baseline = report
    }

    func clearBaseline() { baseline = nil }
}
