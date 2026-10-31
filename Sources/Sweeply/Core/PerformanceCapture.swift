import Foundation
import Combine

@MainActor
final class PerformanceCapture: ObservableObject {
    @Published private(set) var report: PerformanceReport?
    @Published private(set) var baseline: PerformanceReport?
    @Published private(set) var running = false
    @Published private(set) var sampleCount = 0
    @Published private(set) var cancelled = false
    private var task: Task<Void, Never>?
    func start() {
        guard !running else { return }
        running = true; sampleCount = 0; cancelled = false
        task = Task { [weak self] in
            var sampler = PerformanceSampler()
            var samples: [PerformanceSample] = []
            for index in 0..<7 {
                if index > 0 {
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                }
                guard !Task.isCancelled else { return }
                samples.append(sampler.sample())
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

