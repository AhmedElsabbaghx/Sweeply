// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Combine
import Darwin
import AppKit
import UserNotifications

/// A once-a-minute look at the Mac. It reads a few counters and never changes anything,
/// so it costs almost nothing while Sweeply waits in the background.
@MainActor
final class HealthWatcher: ObservableObject {
    @Published private(set) var issues: [HealthIssue] = []
    @Published private(set) var uptimeDays = 0.0
    @Published private(set) var testAlarmResult: String?
    private var timer: Timer?
    private var previousTicks: [UInt32]?
    private var busySamples = 0
    private var heavyCandidate: String?
    private var heavyByCPU: String?
    private var heavyByMemory: HeavyProcess?
    private var cacheGrowth: Int64 = 0
    private let cacheRefresh: CacheHealthRefresh
    private var cleanupUpdates: AnyCancellable?
    private var processTimer: Timer?
    private var cacheTimer: Timer?
    private weak var fans: FanController?
    /// Stuck background processes, found from the same 5-minute process reading.
    let runaway = RunawayMonitor()

    init(cacheRefresh: CacheHealthRefresh? = nil, notifications: NotificationCenter = .default) {
        self.cacheRefresh = cacheRefresh ?? CacheHealthRefresh(defaults: .standard) {
            await Self.readCompleteCacheSize()
        }
        cleanupUpdates = notifications.publisher(for: TrashService.didMoveItemsNotification).sink { [weak self] notification in
            let moved = notification.userInfo?[TrashService.movedItemsKey] as? [URL] ?? []
            let cleaned = CacheHealthRefresh.isCleanup(moved: moved, cache: Self.cacheFolder)
            Task { @MainActor [weak self] in
                if cleaned { self?.cacheHandled() } else { await self?.measureCache() }
            }
        }
    }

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
        uptimeDays = Self.uptimeDays()
        if UserDefaults.standard.bool(forKey: Prefs.healthWatch) { AutoScanner.requestPermission() }
        // Slower readings on their own schedules: a process list every 5 minutes, the cache size every 3 hours.
        processTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in
            Task { @MainActor [weak self] in await self?.readProcesses() }
        }
        processTimer?.tolerance = 60
        cacheTimer = Timer.scheduledTimer(withTimeInterval: 3 * 3600, repeats: true) { _ in
            Task { @MainActor [weak self] in await self?.measureCache() }
        }
        cacheTimer?.tolerance = 600
        Task {
            try? await Task.sleep(for: .seconds(300))
            await measureCache()
        }
    }

    func check() {
        guard UserDefaults.standard.bool(forKey: Prefs.healthWatch) else {
            issues = []
            runaway.pause()
            return
        }
        let cpu = cpuShare()
        uptimeDays = Self.uptimeDays()
        busySamples = cpu >= HealthRules.busyCPU ? busySamples + 1 : 0
        // Asking macOS for the free space can take tens of milliseconds, so the answer is refreshed away from the main thread.
        let (total, free) = DiskInfo.recent(maxAge: 180)
        Task.detached(priority: .utility) { _ = DiskInfo.current() }
        let readings = fans?.currentReadings() ?? []
        let sample = HealthSample(cpu: cpu, cpuBusySamples: busySamples, memoryPressure: Self.memoryPressure(),
                                  diskFree: free, diskTotal: total,
                                  thermalState: ProcessInfo.processInfo.thermalState.rawValue,
                                  fanShare: readings.map(\.share).max(), fansHeld: fans?.isHolding ?? false,
                                  uptimeDays: uptimeDays, swapUsed: Self.swapUsed(),
                                  memoryTotal: Int64(ProcessInfo.processInfo.physicalMemory),
                                  heavyByMemory: heavyByMemory, heavyByCPU: heavyByCPU, cacheGrowth: cacheGrowth)
        // The process list costs a subprocess, so it is read only when the processor is already the problem.
        let top = busySamples >= HealthRules.busySamplesNeeded ? Self.topProcess() : nil
        let found = HealthRules.issues(sample, topProcess: top)
        let now = Date()
        var times = UserDefaults.standard.dictionary(forKey: Prefs.healthAlerts) as? [String: Double] ?? [:]
        for issue in found {
            let last = times[issue.id].map(Date.init(timeIntervalSince1970:))
            guard HealthRules.shouldNotify(lastNotified: last, now: now, kind: issue.kind) else { continue }
            times[issue.id] = now.timeIntervalSince1970
            Self.alarm(title: issue.localizedTitle(english: AppLanguage.english), body: issue.localizedDetail(english: AppLanguage.english), id: "health-\(issue.id)")
        }
        UserDefaults.standard.set(times, forKey: Prefs.healthAlerts)
        issues = found
    }

    /// Reports what really happened, so a blocked notification never looks like a working one.
    func sendTestAlarm() async {
        let center = UNUserNotificationCenter.current()
        var settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            settings = await center.notificationSettings()
        }
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            testAlarmResult = AppLanguage.text("الإشعارات مقفولة لـ Sweeply. فتحتلك صفحتها، فعّلها وجرب تاني.", "Notifications are disabled for Sweeply. Its notification settings were opened. Enable notifications and try again.")
            if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
            return
        }
        let content = UNMutableNotificationContent()
        content.title = AppLanguage.text("تجربة التنبيه", "Test notification")
        content.body = AppLanguage.text("ده تنبيه تجريبي من Sweeply، ومفيش مشكلة حقيقية.", "This is a test alert from Sweeply. No actual problem is reported.")
        content.sound = .default
        do {
            try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
            testAlarmResult = settings.soundSetting == .enabled
                ? AppLanguage.text("اتبعت. لو ما سمعتش صوت، اتأكد إن Focus مقفول وإن صوت التنبيهات عالي.", "Sent. If you heard no sound, check Focus and notification volume.")
                : AppLanguage.text("اتبعت من غير صوت، لأن صوت إشعارات Sweeply مقفول في إعدادات النظام.", "Sent without sound because Sweeply notification sound is disabled in System Settings.")
        } catch {
            testAlarmResult = AppLanguage.text("النظام رفض التنبيه: ", "macOS refused the notification: ") + error.localizedDescription
        }
    }

    private static func alarm(title: String, body: String, id: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { _ in }
    }

    private func readProcesses() async {
        guard UserDefaults.standard.bool(forKey: Prefs.healthWatch) else { return }
        let list = await Task.detached(priority: .utility) {
            Self.processList().filter { HealthRules.showsProcessAlert($0.name) }
        }.value
        // Cumulative CPU counters from the kernel, so a 5-minute gap gives a true average per process.
        let counters = await Task.detached(priority: .utility) { PerformanceProcesses.snapshot() }.value
        guard UserDefaults.standard.bool(forKey: Prefs.healthWatch) else {
            runaway.pause()
            return
        }
        runaway.ingest(counters)
        let byCPU = list.max { $0.cpu < $1.cpu }
        let streak = HealthRules.heavyStreak(previous: heavyCandidate, current: byCPU?.name, cpu: byCPU?.cpu ?? 0)
        heavyCandidate = streak.candidate
        heavyByCPU = streak.confirmed
        heavyByMemory = list.filter { !HealthRules.ignoredProcesses.contains($0.name) }
            .max { $0.memory < $1.memory }
            .map { HeavyProcess(name: $0.name, memory: $0.memory) }
    }

    /// The person dealt with the warning, so it leaves at once and stays away until the cache really grows again.
    func cacheHandled() {
        cacheRefresh.markHandled()
        cacheGrowth = 0
        issues = HealthRules.replacingCacheIssue(in: issues, growth: 0)
        Task { await measureCache() }
    }

    /// Only adds up sizes. It never moves or deletes anything.
    func measureCache() async {
        guard UserDefaults.standard.bool(forKey: Prefs.healthWatch) else { return }
        guard let growth = await cacheRefresh.measure(),
              UserDefaults.standard.bool(forKey: Prefs.healthWatch) else { return }
        cacheGrowth = growth
        // Publish immediately; don't wait for the next health timer or clear other kinds of warning.
        issues = HealthRules.replacingCacheIssue(in: issues, growth: growth)
    }

    nonisolated private static var cacheFolder: URL { FS.home.appendingPathComponent("Library/Caches") }

    nonisolated private static func readCompleteCacheSize() async -> Int64? {
        let worker = Task.detached(priority: .utility) {
            await BackgroundCacheSizer.read(cacheFolder)
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private static func uptimeDays() -> Double {
        var boot = timeval()
        var size = MemoryLayout<timeval>.stride
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 else { return 0 }
        return max(Date().timeIntervalSince1970 - Double(boot.tv_sec), 0) / 86_400
    }

    private static func swapUsed() -> Int64 {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.stride
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return 0 }
        return Int64(usage.xsu_used)
    }

    nonisolated private static func processList() -> [ProcessUsage] {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-Aceo", "pid=,pcpu=,rss=,comm="]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard parts.count == 4, let pid = Int32(parts[0]), let cpu = Double(parts[1]), let rss = Int64(parts[2]) else { return nil }
            return ProcessUsage(id: pid, name: String(parts[3]), cpu: cpu, memory: rss * 1024)
        }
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
