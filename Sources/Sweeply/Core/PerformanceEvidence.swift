import Foundation
import Darwin

struct PerformanceSample: Sendable {
    let uptime: TimeInterval
    let cpu: Double?
    let compressedBytes: Int64?
    let swapBytes: Int64?
    let thermal: Int? // ProcessInfo.ThermalState; nil means unavailable, never nominal by default.
}

struct PerformanceReport: Sendable {
    let capturedAt: Date
    let samples: [PerformanceSample]
    var duration: TimeInterval { max(0, (samples.last?.uptime ?? 0) - (samples.first?.uptime ?? 0)) }
    var cpuValues: [Double] { samples.compactMap(\.cpu).filter { $0.isFinite && (0...1).contains($0) } }
    var averageCPU: Double? { cpuValues.isEmpty ? nil : cpuValues.reduce(0, +) / Double(cpuValues.count) }
    var isSufficient: Bool {
        let intervals = zip(samples.dropFirst(), samples).map { $0.uptime - $1.uptime }
        return samples.count >= 7 && (10...20).contains(duration) && cpuValues.count >= 5
            && intervals.allSatisfy { $0 > 0 && $0 <= 5 }
    }
    func isFresh(at now: Date) -> Bool { (0...300).contains(now.timeIntervalSince(capturedAt)) }
    var summary: String {
        guard isSufficient else { return "العينات مش كفاية لتقييم الحمل؛ أعد القياس." }
        guard let cpu = averageCPU else { return "قراءة المعالج غير متاحة." }
        if cpu >= 0.8 { return "حمل المعالج مرتفع خلال فترة القياس؛ راجع العمليات أثناء ظهور البطء. ده مؤشر، مش إثبات لسبب المشكلة." }
        return "مفيش حمل مرتفع مستمر على المعالج خلال الفترة القصيرة دي؛ ده ما ينفيش بطء متقطع أو سبب تاني." 
    }
    static func comparison(before: Self, after: Self, now: Date = Date()) -> String {
        guard before.isSufficient, after.isSufficient,
              after.capturedAt > before.capturedAt, after.isFresh(at: now),
              after.capturedAt.timeIntervalSince(before.capturedAt) <= 1800,
              let first = before.averageCPU, let second = after.averageCPU else {
            return "المقارنة محتاجة قياسين كاملين بالترتيب، بفاصل أقل من نص ساعة وقياس أخير حديث." 
        }
        let delta = (second - first) * 100
        let change = abs(delta) < 5 ? "الحمل متقارب" : delta < 0 ? "الحمل أقل" : "الحمل أعلى"
        return "\(change): متوسط المعالج قبل \(Int((first * 100).rounded())) وبعد \(Int((second * 100).rounded())) في المية. اختلاف البرامج المفتوحة يؤثر على النتيجة؛ المقارنة مش إثبات إن الخطوة وحدها سببت التغيير." 
    }
}

/// One sampler per capture. CPU starts unknown until there are two successful tick readings.
struct PerformanceSampler {
    private var previousTicks: [UInt32]?
    mutating func sample() -> PerformanceSample {
        let uptime = ProcessInfo.processInfo.systemUptime
        var cpu: Double?
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        if status == KERN_SUCCESS {
            let ticks = [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3]
            if let old = previousTicks {
                let delta = zip(ticks, old).map { Double($0 &- $1) }
                let total = delta.reduce(0, +)
                if total > 0 { cpu = (delta[0] + delta[1] + delta[3]) / total }
            }
            previousTicks = ticks
        } else { previousTicks = nil }
        var stats = vm_statistics64()
        var vmCount = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let vmStatus = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &vmCount)
            }
        }
        var pageSize: vm_size_t = 0
        let pageStatus = host_page_size(mach_host_self(), &pageSize)
        let compressed = vmStatus == KERN_SUCCESS && pageStatus == KERN_SUCCESS
            ? Int64(UInt64(stats.compressor_page_count) * UInt64(pageSize)) : nil
        var swap = xsw_usage()
        var length = MemoryLayout<xsw_usage>.size
        let swapStatus = sysctlbyname("vm.swapusage", &swap, &length, nil, 0)
        let thermal: Int?
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermal = 0
        case .fair: thermal = 1
        case .serious: thermal = 2
        case .critical: thermal = 3
        @unknown default: thermal = nil
        }
        return .init(uptime: uptime, cpu: cpu, compressedBytes: compressed,
                     swapBytes: swapStatus == 0 ? Int64(clamping: swap.xsu_used) : nil, thermal: thermal)
    }
}
