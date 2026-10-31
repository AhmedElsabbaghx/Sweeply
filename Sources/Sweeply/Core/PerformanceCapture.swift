import Foundation
import Combine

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
    @Published private(set) var running = false
    @Published private(set) var sampleCount = 0
    @Published private(set) var cancelled = false
    private var task: Task<Void, Never>?
    /// Existing UI keeps the 12-second default; callers can explicitly request 30 or 60 seconds.
    func start(duration: TimeInterval = 12) {
        guard !running else { return }
        running = true; sampleCount = 0; cancelled = false
        let duration = [12.0, 30.0, 60.0].contains(duration) ? duration : 12
        task = Task { [weak self] in
            let pressure = PerformanceMemoryPressure()
            defer { pressure.stop() }
            let sampler = PerformanceWorker()
            var samples: [PerformanceSample] = []
            for index in 0...Int(duration / 2) {
                if index > 0 {
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                }
                guard !Task.isCancelled else { return }
                let captured = await sampler.sample(pressure: pressure.observation(at: ProcessInfo.processInfo.systemUptime))
                guard !Task.isCancelled else { return }
                samples.append(captured)
                self?.sampleCount = samples.count
            }
            self?.report = .init(capturedAt: Date(), samples: samples)
            self?.running = false
            self?.task = nil
        }
    }
    func cancel() {
        guard running else { return }
        task?.cancel(); task = nil; running = false; cancelled = true
    }
    func keepBaseline() { if let report, report.isSufficient { baseline = report } }
}

