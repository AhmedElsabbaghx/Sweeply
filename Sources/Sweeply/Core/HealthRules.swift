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
}

struct HealthIssue: Equatable, Identifiable {
    enum Kind: String { case thermal, memory, disk, cpu, fans }
    let kind: Kind
    let title: String
    let detail: String
    var id: String { kind.rawValue }
}

/// Decides what is worth interrupting the user for. Most serious first.
enum HealthRules {
    static let busyCPU = 0.85
    static let busySamplesNeeded = 3
    static let lowDiskBytes: Int64 = 10_000_000_000

    static func issues(_ sample: HealthSample, topProcess: String? = nil) -> [HealthIssue] {
        var found: [HealthIssue] = []
        if sample.thermalState >= 2 {
            found.append(.init(kind: .thermal, title: "الجهاز سخن",
                               detail: "النظام بيهدّي الأداء عشان يبرّد الجهاز. شوف إيه اللي شغال دلوقتي."))
        }
        if sample.memoryPressure >= 2 {
            found.append(.init(kind: .memory, title: "الذاكرة تحت ضغط",
                               detail: "الجهاز ممكن يبطأ. اقفل اللي مش محتاجه من البرامج التقيلة."))
        }
        if sample.diskTotal > 0, sample.diskFree < lowDiskBytes || Double(sample.diskFree) / Double(sample.diskTotal) < 0.05 {
            found.append(.init(kind: .disk, title: "المساحة قربت تخلص",
                               detail: "راجع الملفات الزايدة قبل ما الجهاز يبطأ."))
        }
        if sample.cpu >= busyCPU, sample.cpuBusySamples >= busySamplesNeeded {
            let culprit = topProcess.map { "أكتر برنامج شغال دلوقتي هو \($0)." } ?? "شوف أكتر البرامج استهلاك."
            found.append(.init(kind: .cpu, title: "المعالج مشغول من فترة", detail: culprit))
        }
        if !sample.fansHeld, let share = sample.fanShare, share >= 0.9 {
            found.append(.init(kind: .fans, title: "المراوح شغالة على الآخر",
                               detail: "النظام بيبرّد الجهاز بأقصى سرعة. غالبًا فيه شغل تقيل."))
        }
        return found
    }

    /// A repeat of the same issue stays quiet for six hours.
    static func shouldNotify(lastNotified: Date?, now: Date) -> Bool {
        guard let lastNotified else { return true }
        return now.timeIntervalSince(lastNotified) >= 6 * 3600
    }
}
