// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

struct PerformanceSample: Sendable {
    let uptime: TimeInterval
    let cpu: Double?
    let compressedBytes: Int64?
    let swapBytes: Int64?
    var pressure: MemoryPressureObservation? = nil
    var processes: [PerformanceProcessUsage] = []
    var processReadFailures: Int = 0
    var processesTruncated = false
    let thermal: Int? // ProcessInfo.ThermalState; nil means unavailable, never nominal by default.
}

struct PerformanceReport: Sendable {
    let capturedAt: Date
    let samples: [PerformanceSample]
    var requestedWindow: PerformanceWindow? = nil
    var duration: TimeInterval { max(0, (samples.last?.uptime ?? 0) - (samples.first?.uptime ?? 0)) }
    var cpuValues: [Double] { samples.compactMap(\.cpu).filter { $0.isFinite && (0...1).contains($0) } }
    private var intervals: [(seconds: Double, cpu: Double?)] {
        zip(samples.dropFirst(), samples).map { current, previous in
            let cpu = current.cpu.flatMap { $0.isFinite && (0...1).contains($0) ? $0 : nil }
            return (current.uptime - previous.uptime, cpu)
        }
    }
    private var validTimeline: Bool {
        (7...31).contains(samples.count) && samples.allSatisfy { $0.uptime.isFinite && $0.uptime >= 0 }
            && (10...70).contains(duration) && intervals.allSatisfy { $0.seconds > 0 && $0.seconds <= 5 }
    }
    var averageCPU: Double? {
        guard validTimeline else { return nil }
        let valid = intervals.filter { $0.cpu != nil }
        let seconds = valid.reduce(0) { $0 + $1.seconds }
        guard seconds > 0 else { return nil }
        return valid.reduce(0) { $0 + $1.seconds * ($1.cpu ?? 0) } / seconds
    }
    var cpuCoverage: Double {
        guard validTimeline, duration > 0 else { return 0 }
        return intervals.filter { $0.cpu != nil }.reduce(0) { $0 + $1.seconds } / duration
    }
    var matchesRequestedWindow: Bool {
        guard let requestedWindow else { return true } // Older in-memory reports remain supported.
        return samples.count == requestedWindow.targetSamples && abs(duration - requestedWindow.seconds) <= 3
    }
    var isSufficient: Bool {
        validTimeline && matchesRequestedWindow && cpuCoverage >= 0.8
            && intervals.filter { $0.cpu != nil }.count >= max(5, Int(ceil(Double(intervals.count) * 0.8)))
    }
    var sustainedHighCPU: Bool {
        guard isSufficient else { return false }
        let valid = intervals.filter { $0.cpu != nil }
        let measured = valid.reduce(0) { $0 + $1.seconds }
        let high = valid.filter { ($0.cpu ?? 0) >= 0.8 }.reduce(0) { $0 + $1.seconds }
        return measured > 0 && high / measured >= 0.8
    }
    var peakCPU: Double? { validTimeline ? intervals.compactMap(\.cpu).max() : nil }
    var worstPressure: MemoryPressureLevel? {
        guard validTimeline else { return nil }
        return samples.compactMap { sample in
            sample.pressure.flatMap { $0.isRecent(at: sample.uptime) ? $0.level : nil }
        }.max()
    }
    var worstThermalState: Int? {
        guard validTimeline else { return nil }
        return samples.compactMap(\.thermal).filter { (0...3).contains($0) }.max()
    }
    var swapGrowth: Int64? {
        guard validTimeline, let first = samples.first?.swapBytes, let last = samples.last?.swapBytes,
              first >= 0, last >= 0 else { return nil }
        return last - first
    }
    var topProcesses: [PerformanceProcessUsage] {
        guard isSufficient else { return [] }
        var totals: [String: (process: PerformanceProcessUsage, cpuSeconds: Double, seconds: Double, count: Int)] = [:]
        for (current, previous) in zip(samples.dropFirst(), samples) {
            let elapsed = current.uptime - previous.uptime
            var seen = Set<String>()
            for process in current.processes where process.cpuCores.isFinite && process.cpuCores >= 0
                && process.cpuCores <= Double(ProcessInfo.processInfo.activeProcessorCount) * 1.05 {
                guard seen.insert(process.identity).inserted else { continue }
                var total = totals[process.identity] ?? (process, 0, 0, 0)
                total.cpuSeconds += process.cpuCores * elapsed; total.seconds += elapsed; total.count += 1
                totals[process.identity] = total
            }
        }
        // Require coverage of most of the capture, not just a short-lived burst.
        return totals.values.filter { $0.count >= max(5, Int(ceil(Double(intervals.count) * 0.8))) }
            .map { .init(identity: $0.process.identity, pid: $0.process.pid, name: $0.process.name,
                         cpuCores: $0.cpuSeconds / $0.seconds) }
            .filter { $0.cpuCores >= 0.05 }.sorted { $0.cpuCores > $1.cpuCores }.prefix(3).map { $0 }
    }
    func isFresh(at now: Date) -> Bool { (0...300).contains(now.timeIntervalSince(capturedAt)) }
    var evidenceFacts: [String] {
        guard isSufficient else { return [] }
        var facts = [AppLanguage.text("فترة القياس \(Int(duration.rounded())) ثانية، ومتوسط المعالج \(Int(((averageCPU ?? 0) * 100).rounded())) في المية.", "Measured \(Int(duration.rounded())) seconds. Average CPU \(Int(((averageCPU ?? 0) * 100).rounded())) percent.")]
        if let peak = peakCPU { facts.append(AppLanguage.text("أعلى عينة للمعالج \(Int((peak * 100).rounded())) في المية؛ العينة الواحدة ممكن تكون قفزة مؤقتة.", "Peak CPU sample \(Int((peak * 100).rounded())) percent. One sample may be a temporary spike.")) }
        if let pressure = worstPressure { facts.append(AppLanguage.text("أعلى إشارة ضغط ذاكرة وصلت من النظام أثناء القياس: \(pressure.title).", "Highest memory-pressure signal during measurement: \(pressure.title).")) }
        if let growth = swapGrowth, growth > 0 { facts.append(AppLanguage.text("مساحة التبديل المستخدمة زادت \(growth.bytes) خلال القياس؛ ده فرق حجم، مش معدل قراءة أو كتابة الديسك.", "Used swap grew by \(growth.bytes) during measurement. This is a size difference, not a disk transfer rate.")) }
        for process in topProcesses {
            let name = String(process.name.filter { !$0.isNewline && !$0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) }.prefix(48))
            facts.append(AppLanguage.text("من العمليات المقاسة: \(name)، بمتوسط \(Int((process.cpuCores * 100).rounded())) في المية من نواة واحدة. ده مؤشر للمراجعة، مش إثبات إنها سبب البطء.", "Measured process: \(name), averaging \(Int((process.cpuCores * 100).rounded())) percent of one core. This is evidence to review, not proof of the slowdown's cause."))
        }
        return facts
    }
    var evidenceLimitations: [String] {
        var limits = [AppLanguage.text("القياس عينة زمنية؛ مش اختبار شامل أو إثبات لسبب البطء، ومش بيمثل حمل كل نواة بشكل منفصل.", "A measurement is a time sample, not a comprehensive test or proof of a cause. It does not separately represent every core's load.")]
        if worstPressure == nil { limits.append(AppLanguage.text("لم تصل إشارة ضغط ذاكرة حديثة؛ الحالة غير معروفة، ومش هنفترض إنها طبيعية.", "No recent memory-pressure signal arrived. State is unknown and is not assumed normal.")) }
        if samples.contains(where: { $0.processReadFailures > 0 || $0.processesTruncated }) {
            limits.append(AppLanguage.text("قراءة العمليات جزئية؛ بعض العمليات انتهت أو رفض النظام قراءتها، ومفيش ترتيب شامل مضمون.", "Process readings are partial. Some processes exited or were unreadable. A complete ranking cannot be guaranteed."))
        }
        if topProcesses.isEmpty { limits.append(AppLanguage.text("مفيش عمليات ببيانات كفاية لإسناد استهلاك المعالج خلال معظم فترة القياس.", "No process has enough data to attribute CPU usage across most of the measurement.")) }
        return limits
    }
    var summary: String {
        guard isSufficient else { return AppLanguage.text("العينات مش كفاية لتقييم الحمل؛ أعد القياس.", "Insufficient samples to assess load. Measure again.") }
        var parts: [String] = []
        if sustainedHighCPU { parts.append(AppLanguage.text("حمل المعالج مرتفع خلال معظم فترة القياس؛ راجع العمليات أثناء ظهور البطء.", "CPU load stayed high through most of the measurement. Review processes while slowdown occurs.")) }
        else if (peakCPU ?? 0) >= 0.8 { parts.append(AppLanguage.text("ظهر ارتفاع مؤقت للمعالج، لكن العينات مش بتثبت حملًا مرتفعًا مستمرًا.", "A temporary CPU spike occurred, but the samples do not establish sustained high load.")) }
        else { parts.append(AppLanguage.text("لم يظهر حمل مرتفع مستمر على المعالج في الفترة المقاسة؛ ده ما ينفيش سبب تاني للبطء.", "No sustained high CPU load appeared in this interval. Other slowdown causes remain possible.")) }
        if let pressure = worstPressure, pressure >= .warning {
            parts.append(AppLanguage.text("وصل تنبيه ضغط ذاكرة من النظام؛ راجع تبويب الذاكرة في مراقب النشاط والبرامج المفتوحة قبل اقتراح تنظيف.", "macOS reported memory pressure. Review Activity Monitor's Memory tab and open apps before suggesting cleanup."))
        } else if worstPressure == nil { parts.append(AppLanguage.text("ضغط الذاكرة غير معروف لحد وصول إشارة من النظام.", "Memory pressure is unknown until macOS sends a signal.")) }
        if (worstThermalState ?? -1) >= 2 {
            parts.append(AppLanguage.text("النظام أبلغ عن حالة حرارة مرتفعة أثناء القياس؛ راجع التهوية وقلّل المهام الثقيلة لو تقدر، من غير إيقاف خدمات النظام.", "macOS reported elevated thermal state. Review ventilation and reduce heavy tasks where possible."))
        }
        parts.append(AppLanguage.text("القياس مش إثبات لسبب المشكلة.", "The measurement does not prove the cause."))
        return parts.joined(separator: " ")
    }
    static func comparison(before: Self, after: Self, now: Date = Date()) -> String {
        guard before.isSufficient, after.isSufficient,
              after.capturedAt > before.capturedAt, after.isFresh(at: now),
              after.capturedAt.timeIntervalSince(before.capturedAt) <= 1800,
              let first = before.averageCPU, let second = after.averageCPU else {
            return AppLanguage.text("المقارنة محتاجة قياسين كاملين بالترتيب، بفاصل أقل من نص ساعة وقياس أخير حديث.", "Comparison needs two completed measurements in order, less than half an hour apart, with a recent final result.")
        }
        guard before.requestedWindow == nil || after.requestedWindow == nil || before.requestedWindow == after.requestedWindow,
              before.samples.count == after.samples.count,
              abs(before.duration - after.duration) <= 3 else {
            return AppLanguage.text("المقارنة محتاجة نفس مدة القياس قبل وبعد؛ أعد القياس بنفس الإعدادات.", "Comparison requires the same duration before and after. Measure again with matching settings.")
        }
        let delta = (second - first) * 100
        let change = abs(delta) < 5 ? AppLanguage.text("حمل المعالج متقارب", "Similar CPU load") : delta < 0 ? AppLanguage.text("حمل المعالج أقل", "Lower CPU load") : AppLanguage.text("حمل المعالج أعلى", "Higher CPU load")
        var details = [AppLanguage.text("\(change): متوسطه قبل \(Int((first * 100).rounded())) وبعد \(Int((second * 100).rounded())) في المية.", "\(change): average before \(Int((first * 100).rounded())), after \(Int((second * 100).rounded())) percent.")]
        if let firstPressure = before.worstPressure, let lastPressure = after.worstPressure {
            if lastPressure > firstPressure {
                details.append(AppLanguage.text("أعلى إشارة ضغط ذاكرة زادت من \(firstPressure.title) إلى \(lastPressure.title)؛ انخفاض المعالج لوحده مش تحسن عام.", "Highest memory-pressure signal rose from \(firstPressure.title) to \(lastPressure.title). Lower CPU alone is not an overall improvement."))
            } else if lastPressure < firstPressure {
                details.append(AppLanguage.text("أعلى إشارة ضغط ذاكرة أقل في القياس التاني؛ ده اختلاف بين نافذتين، مش إثبات لسبب التحسن.", "Highest memory-pressure signal was lower in the second interval. This does not prove what caused the difference."))
            } else { details.append(AppLanguage.text("أعلى إشارة ضغط ذاكرة متقاربة بين القياسين.", "Highest memory-pressure signal was similar between measurements.")) }
        } else {
            details.append(AppLanguage.text("ضغط الذاكرة غير معروف في أحد القياسين على الأقل؛ مش هنقارن حالته أو نفترض تحسنها.", "Memory pressure is unknown in at least one measurement. It cannot be compared or assumed improved."))
        }
        if let firstThermal = before.worstThermalState, let lastThermal = after.worstThermalState {
            if lastThermal > firstThermal {
                details.append(AppLanguage.text("حالة الحرارة اللي أبلغ عنها النظام أعلى في القياس التاني؛ انخفاض المعالج مش كفاية للحكم على الأداء كله.", "Reported thermal state was higher in the second interval. Lower CPU alone cannot establish overall improvement."))
            } else if lastThermal >= 2 {
                details.append(AppLanguage.text("النظام ما زال بيبلغ عن حالة حرارة مرتفعة خلال القياس التاني.", "macOS still reports elevated thermal state during the second measurement."))
            }
        } else { details.append(AppLanguage.text("بيانات حالة الحرارة ناقصة؛ مفيش حكم على تحسنها.", "Thermal-state data is incomplete. Improvement cannot be assessed.")) }
        if let firstSwap = before.samples.last?.swapBytes, let lastSwap = after.samples.last?.swapBytes,
           firstSwap >= 0, lastSwap >= 0, lastSwap > firstSwap {
            details.append(AppLanguage.text("التبديل المستخدم أعلى بمقدار \((lastSwap - firstSwap).bytes) عند نهاية القياس التاني؛ مش دليل منفرد على ضغط الذاكرة.", "Used swap was \((lastSwap - firstSwap).bytes) higher at the end of the second measurement. This alone does not prove memory pressure."))
        }
        details.append(AppLanguage.text("اختلاف البرامج المفتوحة يؤثر على النتيجة؛ المقارنة مش إثبات إن الخطوة وحدها سببت التغيير.", "Different open apps affect results. The comparison does not prove that one step caused the change."))
        return details.joined(separator: " ")
    }
}

/// One sampler per capture. CPU starts unknown until there are two successful tick readings.
struct PerformanceSampler {
    private var previousTicks: [UInt32]?
    private var previousProcesses: PerformanceProcessSnapshot?
    mutating func sample(pressure: MemoryPressureObservation? = nil, cancelled: () -> Bool = { false }) -> PerformanceSample {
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
        let processes = PerformanceProcesses.snapshot(cancelled: cancelled)
        let usage = previousProcesses.map { PerformanceProcessSnapshot.usages(before: $0, after: processes,
            cpuCount: ProcessInfo.processInfo.activeProcessorCount) } ?? []
        previousProcesses = processes
        return .init(uptime: uptime, cpu: cpu, compressedBytes: compressed,
                     swapBytes: swapStatus == 0 ? Int64(clamping: swap.xsu_used) : nil,
                     pressure: pressure, processes: usage, processReadFailures: processes.unreadable,
                     processesTruncated: processes.truncated, thermal: thermal)
    }
}
