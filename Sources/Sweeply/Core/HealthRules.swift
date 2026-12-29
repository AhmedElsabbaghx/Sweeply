// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

struct HealthSample: Equatable {
    var cpu: Double
    var cpuBusySamples: Int
    var memoryPressure: Int
    var diskFree: Int64
    var diskTotal: Int64
    var thermalState: Int
    var fanShare: Double?
    var fansHeld: Bool
    var uptimeDays: Double = 0
    var swapUsed: Int64 = 0
    var memoryTotal: Int64 = 0
    var heavyByMemory: HeavyProcess? = nil
    var heavyByCPU: String? = nil
    var cacheGrowth: Int64 = 0
}

struct HeavyProcess: Equatable {
    let name: String
    let memory: Int64
}

struct HealthIssue: Equatable, Identifiable {
    enum Kind: String { case thermal, memory, disk, cpu, fans, heavyApp, cache, restart }
    let kind: Kind
    let title: String
    let detail: String
    var processName: String? = nil
    var englishTitle: String? = nil
    var englishDetail: String? = nil

    func localizedTitle(english: Bool) -> String { english ? englishTitle ?? title : title }
    func localizedDetail(english: Bool) -> String { english ? englishDetail ?? detail : detail }
    var id: String { kind.rawValue }
}

/// Decides what is worth interrupting the user for. Most serious first.
enum HealthRules {
    static let busyCPU = 0.85
    static let busySamplesNeeded = 3
    static let lowDiskBytes: Int64 = 10_000_000_000
    static let heavySwapBytes: Int64 = 6_000_000_000
    static let restartSwapBytes: Int64 = 4_000_000_000
    static let cacheGrowthBytes: Int64 = 2_000_000_000
    static let cacheSettlingDays = 7.0
    static let heavyMemoryShare = 0.25
    static let restartDays = 7.0
    static let earlyRestartDays = 3.0
    static let ignoredProcesses: Set<String> = ["kernel_task", "WindowServer", "launchd"]

    /// Scheduled media analysis can repeatedly use a core without indicating a problem.
    static func showsProcessAlert(_ name: String) -> Bool { name != "mediaanalysisd" }

    static func issues(_ sample: HealthSample, topProcess: String? = nil) -> [HealthIssue] {
        var found: [HealthIssue] = []
        if sample.thermalState >= 2 {
            found.append(.init(kind: .thermal, title: "الجهاز سخن",
                               detail: "النظام بيهدّي الأداء عشان يبرّد الجهاز. شوف إيه اللي شغال دلوقتي.",
                               englishTitle: "High temperature", englishDetail: "The system is reducing performance to cool down."))
        }
        if sample.memoryPressure >= 2 || sample.swapUsed >= heavySwapBytes {
            found.append(.init(kind: .memory, title: "الجهاز بدأ يتقل",
                               detail: "الجهاز ممكن يبطأ. اقفل اللي مش محتاجه من البرامج التقيلة.",
                               englishTitle: "Memory pressure", englishDetail: "Your Mac may slow down. Save your work and quit apps you no longer need."))
        }
        if sample.diskTotal > 0, sample.diskFree < lowDiskBytes || Double(sample.diskFree) / Double(sample.diskTotal) < 0.05 {
            found.append(.init(kind: .disk, title: "المساحة قربت تخلص",
                               detail: "راجع الملفات الزايدة قبل ما الجهاز يبطأ.",
                               englishTitle: "Low disk space", englishDetail: "Review files you no longer need."))
        }
        if sample.cpu >= busyCPU, sample.cpuBusySamples >= busySamplesNeeded {
            let topProcess = topProcess.flatMap { showsProcessAlert($0) ? $0 : nil }
            let culprit = topProcess.map { "أكتر برنامج شغال دلوقتي هو \($0)." } ?? "شوف أكتر البرامج استهلاك."
            found.append(.init(kind: .cpu, title: "المعالج مشغول من فترة", detail: culprit,
                               englishTitle: "Sustained CPU load",
                               englishDetail: topProcess.map { "Highest CPU use: \($0)." } ?? "Review the processes using the most CPU."))
        }
        if !sample.fansHeld, let share = sample.fanShare, share >= 0.9 {
            found.append(.init(kind: .fans, title: "المراوح شغالة على الآخر",
                               detail: "النظام بيبرّد الجهاز بأقصى سرعة. غالبًا فيه شغل تقيل.",
                               englishTitle: "Fans running at full speed", englishDetail: "The system is cooling your Mac at full speed."))
        }
        if let heavy = sample.heavyByCPU, showsProcessAlert(heavy) {
            found.append(.init(kind: .heavyApp, title: "فيه برنامج تقيل", detail: "العملية \(heavy) بتستهلك معالج كتير من فترة.", processName: heavy,
                               englishTitle: "High CPU use", englishDetail: "\(heavy) has been using a lot of CPU for a while."))
        } else if let heavy = sample.heavyByMemory, showsProcessAlert(heavy.name), sample.memoryTotal > 0,
                  Double(heavy.memory) / Double(sample.memoryTotal) >= heavyMemoryShare {
            found.append(.init(kind: .heavyApp, title: "فيه برنامج تقيل", detail: "العملية \(heavy.name) بتستخدم جزء كبير من الذاكرة.", processName: heavy.name,
                               englishTitle: "High memory use", englishDetail: "\(heavy.name) is using a large share of memory."))
        }
        if let issue = cacheIssue(growth: sample.cacheGrowth) { found.append(issue) }
        if needsRestart(sample) {
            found.append(.init(kind: .restart, title: "الجهاز محتاج ريستارت",
                               detail: "الجهاز شغال من \(uptimeText(days: sample.uptimeDays)). اعمل ريستارت وقت ما تفضى، وسيف شغلك الأول.",
                               englishTitle: "Restart suggested", englishDetail: "Save your work and restart your Mac when convenient."))
        }
        return found
    }

    static func cacheIssue(growth: Int64) -> HealthIssue? {
        guard growth >= cacheGrowthBytes else { return nil }
        return .init(kind: .cache, title: "الكاش زاد", detail: "الكاش زاد 2 جيجا أو أكتر عن حجمه المعتاد. افتح Sweeply وراجعه.",
                               englishTitle: "Cache has grown", englishDetail: "The cache is at least 2 GB larger than usual. Open Sweeply to review it.")
    }

    /// Replace only cache evidence; a cache cleanup must never dismiss unrelated warnings.
    static func replacingCacheIssue(in issues: [HealthIssue], growth: Int64) -> [HealthIssue] {
        var refreshed = issues.filter { $0.kind != .cache }
        if let issue = cacheIssue(growth: growth) { refreshed.append(issue) }
        return refreshed
    }

    static func needsRestart(_ sample: HealthSample) -> Bool {
        if sample.uptimeDays >= restartDays { return true }
        return sample.uptimeDays >= earlyRestartDays && (sample.memoryPressure >= 2 || sample.swapUsed >= restartSwapBytes)
    }

    static func uptimeText(days: Double) -> String {
        let whole = Int(days)
        switch whole {
        case ..<1: return AppLanguage.text("أقل من يوم", "Less than a day")
        case 1: return AppLanguage.text("يوم", "One day")
        case 2: return AppLanguage.text("يومين", "Two days")
        case 3...10: return AppLanguage.text("\(AppLanguage.number(whole)) أيام", "\(whole) days")
        default: return AppLanguage.text("\(AppLanguage.number(whole)) يوم", "\(whole) days")
        }
    }

    /// Two readings in a row, so one busy moment never raises an alarm.
    static func heavyStreak(previous: String?, current: String?, cpu: Double) -> (candidate: String?, confirmed: String?) {
        guard let current, cpu >= 80, showsProcessAlert(current), !ignoredProcesses.contains(current) else { return (nil, nil) }
        return (current, previous == current ? current : nil)
    }

    /// The baseline follows confirmed cache sizes down; merely notifying is not resolution.
    static func cacheBaseline(saved: Int64?, current: Int64, settling: Bool = false) -> Int64 {
        guard let saved, !settling else { return current }
        return min(saved, current)
    }

    /// Apps fill their caches again within days of a cleanup. That is their normal size, not growth, so the baseline follows it for a week.
    static func cacheSettling(handled: Date?, now: Date) -> Bool {
        guard let handled, handled <= now else { return false }
        return now.timeIntervalSince(handled) < cacheSettlingDays * 86_400
    }

    /// The scan can run every day; its reminder waits a week, or until the amount has doubled.
    static func reminderDue(bytes: Int64, lastBytes: Int64, last: Date?, now: Date) -> Bool {
        guard let last, last <= now else { return true }
        return now.timeIntervalSince(last) >= 7 * 86_400 || bytes >= lastBytes * 2
    }

    /// A repeat of the same issue stays quiet for six hours.
    static func shouldNotify(lastNotified: Date?, now: Date, kind: HealthIssue.Kind = .cpu) -> Bool {
        guard let lastNotified else { return true }
        return now.timeIntervalSince(lastNotified) >= (kind == .restart ? 24 : 6) * 3600
    }
}
