// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

struct ProcessUsage: Identifiable, Sendable {
    let id: Int32
    let name: String
    let cpu: Double
    let memory: Int64
}

@MainActor
final class SystemMonitor: ObservableObject {
    enum RefreshInterval: Int, CaseIterable {
        case fast = 2, balanced = 5, relaxed = 10
        static let preferenceKey = "monitorRefreshIntervalSeconds"

        init(storedValue: Int) { self = Self(rawValue: storedValue) ?? .balanced }

        var title: String {
            switch self {
            case .fast: AppLanguage.text("كل ثانيتين", "Every 2 seconds")
            case .balanced: AppLanguage.text("كل 5 ثواني", "Every 5 seconds")
            case .relaxed: AppLanguage.text("كل 10 ثواني", "Every 10 seconds")
            }
        }
    }

    @Published private(set) var usageUpdatedAt: Date?
    @Published var cpu: Double = 0
    @Published var memoryUsed: Int64 = 0
    @Published var memoryTotal: Int64 = Int64(ProcessInfo.processInfo.physicalMemory)
    @Published var diskTotal: Int64 = 0
    @Published var diskFree: Int64 = 0
    /// Nil until two readings exist.
    @Published private(set) var network: NetworkSpeed?
    private var networkReading: (counters: NetworkCounters, at: TimeInterval)?
    enum ProcessSort: String, CaseIterable, Sendable { case cpu, memory }
    @Published var processes: [ProcessUsage] = []
    @Published private(set) var processRows: [ManagedProcessRow] = []
    @Published private(set) var processError: String?
    @Published private(set) var processUpdatedAt: Date?
    @Published var processSort = ProcessSort.cpu { didSet { if oldValue != processSort { refreshProcessList() } } }
    /// The process list costs a subprocess on every tick, so a view that shows only the gauges turns it off.
    var readsProcesses = true {
        didSet {
            guard oldValue != readsProcesses else { return }
            if readsProcesses { refreshProcessList() } else { processTask?.cancel(); processTask = nil; readGeneration &+= 1 }
        }
    }
    private var processTask: Task<Void, Never>?
    private var readGeneration: UInt64 = 0
    private var active = false
    private var scrolling = false
    private let processReader: @Sendable (ProcessSort) -> [ProcessUsage]?
    private let diskReader: () -> (total: Int64, free: Int64)
    /// Free space is an expensive system query that barely moves between ticks.
    nonisolated static let diskInterval: TimeInterval = 30
    private var diskReadAt: TimeInterval?

    init(processReader: (@Sendable (ProcessSort) -> [ProcessUsage]?)? = nil,
         diskReader: @escaping () -> (total: Int64, free: Int64) = { DiskInfo.current() }) {
        self.diskReader = diskReader
        self.processReader = processReader ?? { Self.topProcesses(sort: $0) }
    }

    private var previousTicks: [UInt32]?
    private var timer: Timer?

    private var timerGeneration: UInt64 = 0
    private var interval: RefreshInterval = .fast

    // The menu-bar panel keeps its own cadence. The main pane supplies its saved choice.
    func start(interval: RefreshInterval = .fast) {
        stop()
        self.interval = interval
        active = true
        diskReadAt = nil
        refresh()
        scheduleTimer()
    }

    func setRefreshInterval(_ interval: RefreshInterval) {
        guard self.interval != interval else { return }
        self.interval = interval
        if active { scheduleTimer() }
    }

    private func scheduleTimer() {
        timer?.invalidate()
        timerGeneration &+= 1
        let generation = timerGeneration
        let seconds = TimeInterval(interval.rawValue)
        let timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.active, self.timerGeneration == generation else { return }
                self.refresh()
            }
        }
        timer.tolerance = seconds * 0.1
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        timerGeneration &+= 1
        previousTicks = nil
        networkReading = nil
        network = nil
        active = false
        scrolling = false
        readGeneration &+= 1
        processTask?.cancel()
        processTask = nil
    }

    /// Freeze live publication during direct scrolling and momentum. Keep the last
    /// readings visible, then request one fresh sample on idle (no extra timer).
    func setScrolling(_ value: Bool) {
        guard scrolling != value else { return }
        scrolling = value
        if !value && active { refresh() }
    }

    /// A second look shortly after opening: it completes the first processor reading, which needs two samples.
    func refreshNow() {
        diskReadAt = nil
        refresh()
    }

    func refresh() {
        guard active, !scrolling else { return }
        let cpuSample = cpuUsage()
        let memorySample = Self.memoryUsed()
        if let cpuSample { cpu = cpuSample }
        if let memorySample { memoryUsed = memorySample }
        let uptime = ProcessInfo.processInfo.systemUptime
        if let counters = NetworkCounters.current() {
            network = networkReading.flatMap { NetworkSpeed(from: $0.counters, to: counters, seconds: uptime - $0.at) } ?? network
            networkReading = (counters, uptime)
        }
        if diskReadAt.map({ uptime - $0 >= Self.diskInterval }) ?? true {
            (diskTotal, diskFree) = diskReader()
            // A failed read is retried on the next tick.
            diskReadAt = diskTotal > 0 ? uptime : nil
        }
        if cpuSample != nil, memorySample != nil, diskTotal > 0 { usageUpdatedAt = Date() }
        requestProcessList()
    }

    func refreshProcessList() {
        readGeneration &+= 1
        processTask?.cancel()
        processTask = nil
        requestProcessList()
    }

    private func requestProcessList() {
        guard readsProcesses, active, !scrolling, processTask == nil else { return }
        let generation = readGeneration
        let sort = processSort
        let reader = processReader
        processTask = Task { [weak self] in
            let list = await Task.detached(priority: .utility) { reader(sort) }.value
            guard let self, self.active, self.readGeneration == generation, !Task.isCancelled else { return }
            self.processTask = nil
            guard !self.scrolling else { return }
            guard let list else {
                self.processError = AppLanguage.text("تعذّر تحديث العمليات. مفيش بيانات حالية للإغلاق؛ جرّب تحديث القائمة.", "Could not refresh processes. No current identity is available for closing. Refresh the list.")
                self.processes = []; self.processRows = []
                return
            }
            self.processes = list
            self.processRows = list.map { ManagedProcessRow(usage: $0, snapshot: ManagedProcessInspector.snapshot($0.id)) }
            self.processUpdatedAt = Date()
            self.processError = nil
        }
    }

    private func cpuUsage() -> Double? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        let ticks = [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3] // user, system, idle, nice
        defer { previousTicks = ticks }
        guard let prev = previousTicks else { return nil }
        let d = zip(ticks, prev).map { Double($0 &- $1) }
        let total = d.reduce(0, +)
        return total > 0 ? (d[0] + d[1] + d[3]) / total : 0
    }

    private static func memoryUsed() -> Int64? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let status = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS else { return nil }
        let pages = UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        return Int64(pages * UInt64(pageSize))
    }

    nonisolated private static func topProcesses(sort: ProcessSort) -> [ProcessUsage]? {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-Aceo", "pid=,pcpu=,rss=,comm=", "-r"]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return parseProcesses(data, sort: sort)
    }

    nonisolated static func parseProcesses(_ data: Data, sort: ProcessSort) -> [ProcessUsage] {
        let rows = String(decoding: data, as: UTF8.self).split(separator: "\n").prefix(4096).compactMap { line -> ProcessUsage? in
            let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard parts.count == 4, let pid = Int32(parts[0]), pid > 0, let cpu = Double(parts[1]), cpu.isFinite, cpu >= 0,
                  let rss = Int64(parts[2]), rss >= 0, rss <= Int64.max / 1024 else { return nil }
            return ProcessUsage(id: pid, name: String(parts[3]), cpu: cpu, memory: rss * 1024)
        }
        return Array(rows.sorted {
            let left = sort == .cpu ? $0.cpu : Double($0.memory)
            let right = sort == .cpu ? $1.cpu : Double($1.memory)
            return left == right ? $0.id < $1.id : left > right
        }.prefix(10))
    }
}
