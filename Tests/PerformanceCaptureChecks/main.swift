// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

private final class FakeClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: TimeInterval = 100
    private var count = 0
    private var waits: [TimeInterval] = []
    func uptime() -> TimeInterval { lock.lock(); defer { lock.unlock() }; return value }
    func advance(_ delta: TimeInterval) { lock.lock(); value += delta; lock.unlock() }
    func sleep(_ seconds: TimeInterval) { lock.lock(); waits.append(seconds); value += seconds; lock.unlock() }
    var totalSleep: Double { lock.lock(); defer { lock.unlock() }; return waits.reduce(0, +) }
    var calls: Int { lock.lock(); defer { lock.unlock() }; return count }
    func sample(overhead: TimeInterval = 0.25) -> PerformanceSample {
        lock.lock(); defer { lock.unlock() }
        count += 1
        let result = PerformanceSample(uptime: value, cpu: count == 1 ? nil : 0.5,
            compressedBytes: nil, swapBytes: nil, thermal: nil)
        value += overhead
        return result
    }
    func date() -> Date { Date(timeIntervalSince1970: 10_000 + uptime()) }
}

private actor SampleGate {
    let clock: FakeClock
    let blockAt: Int
    private(set) var calls = 0
    private var continuation: CheckedContinuation<Void, Never>?
    init(clock: FakeClock, blockAt: Int) { self.clock = clock; self.blockAt = blockAt }
    func sample() async -> PerformanceSample {
        calls += 1
        if calls == blockAt { await withCheckedContinuation { continuation = $0 } }
        return clock.sample()
    }
    func release() { continuation?.resume(); continuation = nil }
}

@main
struct PerformanceCaptureChecks {
    @MainActor static var count = 0
    @MainActor static var failures = 0
    @MainActor static func expect(_ condition: Bool, _ name: String) {
        count += 1
        if condition { print("PASS \(name)") } else { failures += 1; print("FAIL \(name)") }
    }
    @MainActor static func finished(_ capture: PerformanceCapture) async {
        for _ in 0..<50_000 { if !capture.running { return }; await Task.yield() }
        expect(false, "Capture finishes within the deterministic task budget")
        capture.cancel()
    }
    @MainActor private static func reach(_ gate: SampleGate, calls: Int) async {
        for _ in 0..<50_000 { if await gate.calls >= calls { return }; await Task.yield() }
        expect(false, "Sampler reaches its deterministic gate")
    }
    @MainActor private static func fake(_ clock: FakeClock) -> PerformanceCapture {
        PerformanceCapture(sample: { clock.sample() }, sleep: { clock.sleep($0); await Task.yield() },
                           uptime: { clock.uptime() }, now: { clock.date() })
    }
    static func report(_ window: PerformanceWindow, at date: Date) -> PerformanceReport {
        .init(capturedAt: date, samples: (0..<window.targetSamples).map {
            .init(uptime: 100 + Double($0 * 2), cpu: $0 == 0 ? nil : 0.5,
                  compressedBytes: nil, swapBytes: nil, thermal: nil)
        }, requestedWindow: window)
    }

    @MainActor static func main() async {
        for window in PerformanceWindow.allCases {
            let clock = FakeClock(); let capture = fake(clock)
            capture.selectedWindow = window
            capture.start()
            capture.start(duration: 60) // Duplicate start must not alter the active window or create another sampler.
            await finished(capture)
            expect(capture.activeWindow == window && capture.report?.requestedWindow == window, "Selected duration is retained for \(window.rawValue) seconds")
            expect(capture.sampleCount == window.targetSamples && clock.calls == window.targetSamples, "Exactly one bounded sample sequence for \(window.rawValue) seconds")
            expect(capture.report?.duration == window.seconds && capture.report?.isSufficient == true, "Actual timing matches \(window.rawValue)-second requested window")
            expect(abs(clock.totalSleep - (window.seconds - Double(window.targetSamples - 1) * 0.25)) < 0.001, "Sampler overhead does not accumulate into \(window.rawValue)-second intervals")
            expect(capture.report?.worstPressure == nil && capture.report?.worstThermalState == nil && capture.report?.swapGrowth == nil, "Unavailable signals remain unknown for \(window.rawValue) seconds")
            capture.keepBaseline(at: clock.date())
            expect(capture.baseline?.capturedAt == capture.report?.capturedAt, "Fresh sufficient \(window.rawValue)-second report can be pinned")
        }
        expect(PerformanceWindow.supported(.nan) == .quick && PerformanceWindow.supported(-1) == .quick && PerformanceWindow.supported(19) == .quick, "Unsupported durations use the bounded default")

        let clock = FakeClock(); let capture = fake(clock)
        capture.start(duration: 12)
        await finished(capture)
        let displayed = capture.report!
        capture.keepBaseline(at: displayed.capturedAt.addingTimeInterval(301))
        expect(capture.baseline == nil, "An old result cannot become the comparison baseline")
        capture.keepBaseline(at: displayed.capturedAt.addingTimeInterval(-1))
        expect(capture.baseline == nil, "A future-dated result cannot become the baseline")
        capture.keepBaseline(at: displayed.capturedAt)
        capture.clearBaseline()
        expect(capture.baseline == nil && capture.report != nil, "Clearing the temporary baseline preserves the displayed result")
        expect(displayed.isFresh(at: displayed.capturedAt.addingTimeInterval(300)) && !displayed.isFresh(at: displayed.capturedAt.addingTimeInterval(301)), "Freshness expires at the documented boundary")

        let blockedClock = FakeClock(); let gate = SampleGate(clock: blockedClock, blockAt: 1)
        let blocked = PerformanceCapture(sample: { await gate.sample() }, sleep: { blockedClock.sleep($0); await Task.yield() }, uptime: { blockedClock.uptime() }, now: { blockedClock.date() })
        blocked.start()
        await reach(gate, calls: 1)
        expect(blocked.progress(at: 106) == 0.5 && blocked.progress(at: 130) == 1 && blocked.elapsed(at: .nan) == 0, "Progress uses monotonic elapsed time and remains bounded")
        blocked.cancel()
        expect(!blocked.running && blocked.cancelled && blocked.report == nil, "Cancellation discards the incomplete report immediately")
        blocked.start(duration: 30)
        for _ in 0..<30 { await Task.yield() }
        expect(await gate.calls == 1 && blocked.sampleCount == 0 && blocked.waitingForPreviousRead, "Restart waits for the cancelled OS-like read instead of overlapping it")
        blocked.keepBaseline()
        expect(blocked.baseline == nil, "An active or incomplete capture cannot be pinned")
        await gate.release()
        await finished(blocked)
        expect(blocked.report?.requestedWindow == .standard && blocked.report?.isSufficient == true && !blocked.cancelled, "Only the latest restarted capture publishes its complete result")
        expect(blocked.sampleCount == 16, "Cancelled late completion cannot overwrite restart progress")

        let preservedClock = FakeClock(); let laterGate = SampleGate(clock: preservedClock, blockAt: 8)
        let preserved = PerformanceCapture(sample: { await laterGate.sample() }, sleep: { preservedClock.sleep($0); await Task.yield() }, uptime: { preservedClock.uptime() }, now: { preservedClock.date() })
        preserved.start(); await finished(preserved)
        let previousDate = preserved.report?.capturedAt
        preserved.keepBaseline(at: preservedClock.date())
        preserved.start(duration: 60); await reach(laterGate, calls: 8)
        preserved.cancel(); await laterGate.release()
        for _ in 0..<20 { await Task.yield() }
        expect(preserved.report?.capturedAt == previousDate && preserved.baseline?.capturedAt == previousDate, "Cancelling another measurement preserves dated report and baseline")

        enum TestFailure: Error { case interrupted }
        let failedClock = FakeClock()
        let failed = PerformanceCapture(sample: { failedClock.sample() }, sleep: { _ in throw TestFailure.interrupted }, uptime: { failedClock.uptime() }, now: { failedClock.date() })
        failed.start(); await finished(failed)
        expect(failed.report == nil && failed.failureMessage != nil && !failed.running, "Unexpected scheduling failure ends the job without publishing partial data")

        let date = Date()
        let short = report(.quick, at: date.addingTimeInterval(-40))
        let longer = report(.standard, at: date)
        expect(PerformanceReport.comparison(before: short, after: longer, now: date).contains("نفس مدة"), "Different duration windows are not compared")
        let first = report(.standard, at: date.addingTimeInterval(-40))
        expect(PerformanceReport.comparison(before: first, after: longer, now: date).contains("متقارب"), "Compatible complete windows compare their measured CPU")
        expect(!longer.isFresh(at: date.addingTimeInterval(301)), "Expired displayed results are never current evidence")
        var incompatible = short; incompatible.requestedWindow = .extended
        expect(!incompatible.isSufficient, "Declared duration cannot disguise a short or incomplete capture")
        var timeline: [PerformanceSample] = [.init(uptime: 100, cpu: nil, compressedBytes: nil, swapBytes: nil, thermal: nil)]
        var uptime = 100.0
        for i in 0..<15 {
            uptime += i < 3 ? 5 : 1
            timeline.append(.init(uptime: uptime, cpu: i < 3 ? nil : 0.5, compressedBytes: nil, swapBytes: nil, thermal: nil))
        }
        let sparse = PerformanceReport(capturedAt: date, samples: timeline)
        expect(sparse.cpuCoverage < 0.5 && !sparse.isSufficient, "Many short readings cannot conceal missing CPU evidence over most of the time")
        if ProcessInfo.processInfo.environment["SWEEPLY_PERFORMANCE_CAPTURE_LIVE"] == "1" {
            for window in PerformanceWindow.allCases {
                let live = PerformanceCapture()
                live.start(duration: window.seconds)
                let deadline = ProcessInfo.processInfo.systemUptime + window.seconds + 15
                while live.running && ProcessInfo.processInfo.systemUptime < deadline {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                expect(!live.running && live.report?.isSufficient == true && live.sampleCount == window.targetSamples,
                       "Read-only live \(window.rawValue)-second capture has complete timing and bounded samples")
                print("LIVE requested=\(window.rawValue) samples=\(live.sampleCount) measured=\(live.report?.duration ?? -1)")
                live.cancel()
            }
        }
        print("\(count) checks, \(failures) failures")
        if failures > 0 { exit(1) }
    }
}
