import Foundation
import Darwin
import UserNotifications

/// A once-a-minute look at the Mac. It reads a few counters and does no scanning,
/// so it costs almost nothing while Sweeply waits in the background.
@MainActor
final class HealthWatcher: ObservableObject {
    @Published private(set) var issues: [HealthIssue] = []
    private var timer: Timer?
    private var previousTicks: [UInt32]?
    private var busySamples = 0
    private var notified: [String: Date] = [:]
    private weak var fans: FanController?

    func start(fans: FanController) {
        self.fans = fans
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 60, repeats: true) { _ in
            Task { @MainActor [weak self] in self?.check() }
        }
        timer.tolerance = 20
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        _ = cpuShare()
    }

    func check() {
        guard UserDefaults.standard.bool(forKey: Prefs.healthWatch) else {
            issues = []
            return
        }
        let cpu = cpuShare()
        busySamples = cpu >= HealthRules.busyCPU ? busySamples + 1 : 0
        let (total, free) = DiskInfo.current()
        let readings = fans?.currentReadings() ?? []
        let sample = HealthSample(cpu: cpu, cpuBusySamples: busySamples, memoryPressure: Self.memoryPressure(),
                                  diskFree: free, diskTotal: total,
                                  thermalState: ProcessInfo.processInfo.thermalState.rawValue,
                                  fanShare: readings.map(\.share).max(), fansHeld: fans?.isHolding ?? false)
        // The process list costs a subprocess, so it is read only when the processor is already the problem.
        let top = busySamples >= HealthRules.busySamplesNeeded ? Self.topProcess() : nil
        let found = HealthRules.issues(sample, topProcess: top)
        let now = Date()
        for issue in found where HealthRules.shouldNotify(lastNotified: notified[issue.id], now: now) {
            notified[issue.id] = now
            let content = UNMutableNotificationContent()
            content.title = issue.title
            content.body = issue.detail
            let request = UNNotificationRequest(identifier: "health-\(issue.id)", content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request) { _ in }
        }
        issues = found
    }

    private func cpuShare() -> Double {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return 0 }
        let ticks = [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3]
        defer { previousTicks = ticks }
        guard let previous = previousTicks else { return 0 }
        let delta = zip(ticks, previous).map { Double($0 &- $1) }
        let total = delta.reduce(0, +)
        return total > 0 ? (delta[0] + delta[1] + delta[3]) / total : 0
    }

    /// 1 normal, 2 warning, 4 critical.
    private static func memoryPressure() -> Int {
        var level: Int32 = 1
        var size = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)
        return Int(level)
    }

    private static func topProcess() -> String? {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-Aceo", "comm=", "-r"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").first.map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
