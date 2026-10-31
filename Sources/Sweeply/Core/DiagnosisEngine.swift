import Foundation

enum DiagnosisGoal: String, CaseIterable, Identifiable {
    case storage, slowdown, startup, applications, duplicates, general, unsupported
    var id: String { rawValue }
    var title: String {
        switch self {
        case .storage: "المساحة بتخلص"
        case .slowdown: "الماك بطيء"
        case .startup: "برامج بتفتح لوحدها"
        case .applications: "عايز أشيل تطبيق"
        case .duplicates: "ملفات مكررة"
        case .general: "عايز أراجع حالة الجهاز"
        case .unsupported: "المشكلة محتاجة تشخيص متخصص"
        }
    }
}

enum DiagnosticAction: String, Identifiable {
    case cleanup, largeFiles, folderSizes, monitor, startup, applications, duplicates, history
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cleanup: "افحص ملفات التنظيف"
        case .largeFiles: "راجع الملفات الكبيرة"
        case .folderSizes: "استكشف أحجام المجلدات"
        case .monitor: "راقب الحمل الحالي"
        case .startup: "راجع بدء التشغيل"
        case .applications: "راجع التطبيقات وبواقيها"
        case .duplicates: "افحص الملفات المكررة"
        case .history: "راجع السجل والاسترجاع"
        }
    }
}

struct DiagnosticStep: Identifiable {
    let action: DiagnosticAction
    let reason: String
    var id: String { action.id }
}

struct DiagnosticEvidence {
    enum ScanState { case notScanned, completed, partial, cancelled }
    let diskTotal: Int64
    let diskFree: Int64
    let cleanupState: ScanState
    let cleanupBytes: Int64
    let scannedAt: Date?
    var performance: PerformanceReport? = nil
}

struct DiagnosticPlan {
    let goal: DiagnosisGoal
    let title: String
    let facts: [String]
    let limitations: [String]
    let steps: [DiagnosticStep]
}

/// A transparent local rules engine. It does not claim a measured cause without evidence,
/// does not execute cleanup, and never sends the user's question or file names to a server.
enum DiagnosisEngine {
    static func inferGoal(_ text: String) -> DiagnosisGoal {
        let text = normalize(text)
        // Unsupported requests are not quietly reinterpreted as cleanup problems.
        if ["فيروس", "اختراق", "malware", "virus", "واي فاي", "wifi", "wi-fi", "انترنت", "شاشه سودا", "بطاريه بتخلص", "مبيفتحش"].contains(where: text.contains) {
            return .unsupported
        }
        let rules: [(DiagnosisGoal, [String])] = [
            (.duplicates, ["مكرر", "نسختين", "نسخ متشابهه", "duplicate"]),
            (.startup, ["بدء", "دخول", "بتفتح لوحدها", "بتشتغل لوحدها", "startup", "login"]),
            (.applications, ["اشيل تطبيق", "احذف برنامج", "امسح برنامج", "ازاله تطبيق", "uninstall"]),
            (.storage, ["مساحه", "ديسك", "تخزين", "مليان", "storage", "disk", "space"]),
            (.slowdown, ["بطي", "بيهنج", "بطء", "تهنيج", "slow", "lag"]),
            (.general, ["حاله", "راجع", "فحص", "check", "health"]),
        ]
        return rules.first { _, terms in terms.contains(where: text.contains) }?.0 ?? .unsupported
    }

    static func plan(goal: DiagnosisGoal, evidence: DiagnosticEvidence, now: Date = Date()) -> DiagnosticPlan {
        var facts: [String] = []
        var limitations: [String] = []
        if evidence.diskTotal > 0, evidence.diskFree >= 0, evidence.diskFree <= evidence.diskTotal {
            facts.append("المتاح حاليًا \(evidence.diskFree.bytes) من \(evidence.diskTotal.bytes) على ديسك النظام.")
            if Double(evidence.diskFree) / Double(evidence.diskTotal) < 0.1 {
                facts.append("المتاح أقل من عُشر الديسك؛ دي عتبة تنبيه للمراجعة، مش تشخيص لعطل.")
            }
        } else { limitations.append("قراءة مساحة الديسك غير متاحة؛ مش هنستنتج حالة المساحة.") }
        switch evidence.cleanupState {
        case .notScanned: limitations.append("لسه مفيش فحص تنظيف نقدر نبني عليه تقدير.")
        case .cancelled: limitations.append("آخر فحص اتلغى؛ نتائجه مش أساس لتنفيذ تنظيف.")
        case .partial: limitations.append("آخر فحص جزئي؛ فيه أماكن متقريتش، والحجم مش إجمالي الجهاز.")
        case .completed:
            if let date = evidence.scannedAt, now.timeIntervalSince(date) >= 0, now.timeIntervalSince(date) <= 900 {
                facts.append("آخر فحص مكتمل في نطاقه وجد \(max(0, evidence.cleanupBytes).bytes) للمراجعة، مش وعد بمساحة هتتحرر.")
            } else { limitations.append("نتائج التنظيف قديمة أو توقيتها غير مؤكد؛ افحص تاني قبل اتخاذ قرار.") }
        }
        if let measured = evidence.performance {
            if measured.isSufficient && measured.isFresh(at: now), let cpu = measured.averageCPU {
                facts.append("القياس القصير سجّل متوسط معالج \(Int((cpu * 100).rounded())) في المية؛ ده قياس وقتي مش اختبار شامل.")
                facts.append(contentsOf: measured.evidenceFacts)
                limitations.append(contentsOf: measured.evidenceLimitations)
                if (measured.worstThermalState ?? -1) >= 2 {
                    facts.append("النظام أبلغ عن حالة حرارة مرتفعة أثناء القياس؛ ده مؤشر للمراجعة، مش قراءة درجة حرارة أو إثبات لعطل.")
                }
            } else { limitations.append("قياس الحمل ناقص أو قديم؛ أعده أثناء ظهور المشكلة قبل تقييم الحالة الحالية.") }
        }
        let steps: [DiagnosticStep]
        let title: String
        switch goal {
        case .storage:
            title = "نحدد مصدر المساحة الأول"
            steps = [.init(action: .folderSizes, reason: "نحدد المجلدات الأكبر بدل حذف كاش عشوائي."),
                     .init(action: .largeFiles, reason: "راجع الملفات اللي حجمها كبير أو عمرها طويل، واختار اللي مش محتاجه."),
                     .init(action: .cleanup, reason: "افحص الكاش والسجلات؛ التطبيق هيوضح أي نقص في القراءة.")]
        case .slowdown:
            title = "نقيس الحمل قبل اقتراح تنظيف"
            limitations.append("القياس القصير متاح تحت؛ اعمله أثناء ظهور البطء. مساحة الكاش أو الذاكرة المستخدمة لوحدها مش دليل على السبب.")
            let measured = evidence.performance.flatMap { $0.isSufficient && $0.isFresh(at: now) ? $0 : nil }
            let reason: String
            if let measured, let pressure = measured.worstPressure, pressure >= .warning {
                reason = "وصل تنبيه ضغط ذاكرة. راجع الذاكرة والعمليات في مراقب النشاط، واحفظ شغلك قبل إغلاق برنامج مش محتاجه؛ مش هنفضّي الذاكرة تلقائيًا."
            } else if let measured, (measured.worstThermalState ?? -1) >= 2 {
                reason = "النظام أبلغ عن حالة حرارة مرتفعة. راجع التهوية والمهام الثقيلة وكرر القياس؛ التنبيه مش إثبات لعطل في الجهاز، والتنظيف مش حل تلقائي ليه."
            } else if measured?.sustainedHighCPU == true {
                reason = "الحمل مرتفع خلال معظم القياس. راجع العمليات المقاسة والمهام الجارية؛ اسم العملية وحده مش كفاية لإيقافها."
            } else if measured != nil {
                reason = "القياس مش بيؤكد حمل معالج مرتفع مستمر؛ كرره أثناء ظهور البطء وراجع حدود بيانات الذاكرة والعمليات."
            } else {
                reason = "ابدأ القياس أثناء ظهور البطء، وبعده راجع العمليات بدل افتراض إن التنظيف هو الحل."
            }
            steps = [.init(action: .monitor, reason: reason),
                     .init(action: .startup, reason: "راجع البرامج والخدمات اللي بتبدأ تلقائيًا؛ من غير إيقاف عشوائي."),
                     .init(action: .folderSizes, reason: "راجع المساحة لو الديسك قريب من الامتلاء؛ التنظيف مش حل مضمون لكل بطء.")]
        case .startup:
            title = "نراجع مصدر البرامج اللي بتبدأ لوحدها"
            steps = [.init(action: .startup, reason: "راجع اسم الخدمة ومسارها ونطاقها، واستخدم إعدادات النظام لما التحكم المباشر مش متاح."),
                     .init(action: .applications, reason: "لو البرنامج مش مطلوب، راجع إزالته وبياناته بدل حذف ملف مجهول.")]
        case .applications:
            title = "نراجع التطبيق وملكية بواقيه"
            steps = [.init(action: .applications, reason: "اختار التطبيق واقفله قبل الإزالة. البيانات والإعدادات باختيار يدوي."),
                     .init(action: .history, reason: "بعد النقل راجع وجهة كل عنصر والاسترجاع المتاح من السجل.")]
        case .duplicates:
            title = "نقارن المحتوى ونحافظ على نسخة سليمة"
            steps = [.init(action: .duplicates, reason: "اختار المجلدات. المقارنة بالمحتوى، والتحقق من نسخة باقية بيتكرر قبل النقل."),
                     .init(action: .history, reason: "راجع العناصر المنقولة ووجهة استرجاعها لما تكون متاحة.")]
        case .general:
            title = "نبدأ بمراجعة خفيفة ومحددة"
            steps = [.init(action: .monitor, reason: "راجع الحمل الحالي؛ قراءة واحدة مش حكم شامل على صحة الجهاز."),
                     .init(action: .cleanup, reason: "افحص ملفات التنظيف وراجع السبب قبل أي نقل."),
                     .init(action: .history, reason: "تابع اللي اتنفذ بالفعل بدل الاعتماد على رقم توفير تقديري.")]
        case .unsupported:
            title = "محتاجين أداة تشخيص متخصصة للمشكلة دي"
            limitations.append("المساعد الحالي متخصص في المساحة والملفات والتطبيقات وبدء التشغيل. مفيش هنا محرك فيروسات أو تشخيص شبكة أو إصلاح أعطال إقلاع.")
            steps = [.init(action: .monitor, reason: "تقدر تعرض الحمل الحالي، لكنه مش اختبار أمان أو شبكة ولا تشخيص شامل.")]
        }
        return DiagnosticPlan(goal: goal, title: title, facts: facts, limitations: limitations, steps: steps)
    }

    private static func normalize(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "ar"))
            .replacingOccurrences(of: "أ", with: "ا").replacingOccurrences(of: "إ", with: "ا")
            .replacingOccurrences(of: "آ", with: "ا").replacingOccurrences(of: "ى", with: "ي")
            .replacingOccurrences(of: "ة", with: "ه").replacingOccurrences(of: "ـ", with: "")
    }
}
