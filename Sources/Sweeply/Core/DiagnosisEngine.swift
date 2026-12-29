// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum DiagnosisGoal: String, CaseIterable, Identifiable {
    case storage, slowdown, startup, applications, duplicates, general, unsupported
    var id: String { rawValue }
    var title: String {
        switch self {
        case .storage: AppLanguage.text("المساحة بتخلص", "Running out of space")
        case .slowdown: AppLanguage.text("الماك بطيء", "My Mac is slow")
        case .startup: AppLanguage.text("برامج بتفتح لوحدها", "Startup apps")
        case .applications: AppLanguage.text("عايز أشيل تطبيق", "Remove an app")
        case .duplicates: AppLanguage.text("ملفات مكررة", "Duplicate files")
        case .general: AppLanguage.text("عايز أراجع حالة الجهاز", "Review device health")
        case .unsupported: AppLanguage.text("المشكلة محتاجة تشخيص متخصص", "This issue requires specialist diagnosis")
        }
    }
}

enum DiagnosticAction: String, Identifiable {
    case cleanup, largeFiles, folderSizes, monitor, startup, applications, duplicates, history, care
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cleanup: AppLanguage.text("افحص ملفات التنظيف", "Scan cleanup files")
        case .largeFiles: AppLanguage.text("راجع الملفات الكبيرة", "Review large files")
        case .folderSizes: AppLanguage.text("استكشف أحجام المجلدات", "Explore folder sizes")
        case .monitor: AppLanguage.text("راقب الحمل الحالي", "Monitor current load")
        case .startup: AppLanguage.text("راجع بدء التشغيل", "Review startup items")
        case .applications: AppLanguage.text("راجع التطبيقات وبواقيها", "Review apps and associated files")
        case .duplicates: AppLanguage.text("افحص الملفات المكررة", "Scan duplicate files")
        case .history: AppLanguage.text("راجع السجل والاسترجاع", "Review History and recovery")
        case .care: AppLanguage.text("راجع الصيانة والأمان", "Review maintenance and security")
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
            facts.append(AppLanguage.text("المتاح حاليًا \(evidence.diskFree.bytes) من \(evidence.diskTotal.bytes) على ديسك النظام.", "Currently \(evidence.diskFree.bytes) free of \(evidence.diskTotal.bytes) on the system disk."))
            if Double(evidence.diskFree) / Double(evidence.diskTotal) < 0.1 {
                facts.append(AppLanguage.text("المتاح أقل من عُشر الديسك؛ دي عتبة تنبيه للمراجعة، مش تشخيص لعطل.", "Less than one tenth of the disk is available. This is a review threshold, not a fault diagnosis."))
            }
        } else { limitations.append(AppLanguage.text("قراءة مساحة الديسك غير متاحة؛ مش هنستنتج حالة المساحة.", "Disk capacity unavailable. No storage assessment can be made.")) }
        switch evidence.cleanupState {
        case .notScanned: limitations.append(AppLanguage.text("لسه مفيش فحص تنظيف نقدر نبني عليه تقدير.", "No cleanup scan is available for an estimate yet."))
        case .cancelled: limitations.append(AppLanguage.text("آخر فحص اتلغى؛ نتائجه مش أساس لتنفيذ تنظيف.", "The last scan was cancelled and cannot authorize cleanup."))
        case .partial: limitations.append(AppLanguage.text("آخر فحص جزئي؛ فيه أماكن متقريتش، والحجم مش إجمالي الجهاز.", "The last scan was partial. Some locations were unreadable. Its size is not a device total."))
        case .completed:
            if let date = evidence.scannedAt, now.timeIntervalSince(date) >= 0, now.timeIntervalSince(date) <= 900 {
                facts.append(AppLanguage.text("آخر فحص مكتمل في نطاقه وجد \(max(0, evidence.cleanupBytes).bytes) للمراجعة، مش وعد بمساحة هتتحرر.", "The last completed in-scope scan found \(max(0, evidence.cleanupBytes).bytes) to review. This does not promise freed disk space."))
            } else { limitations.append(AppLanguage.text("نتائج التنظيف قديمة أو توقيتها غير مؤكد؛ افحص تاني قبل اتخاذ قرار.", "Cleanup results are old or their timing is uncertain. Scan again before deciding.")) }
        }
        if let measured = evidence.performance {
            if measured.isSufficient && measured.isFresh(at: now), let cpu = measured.averageCPU {
                facts.append(AppLanguage.text("القياس القصير سجّل متوسط معالج \(Int((cpu * 100).rounded())) في المية؛ ده قياس وقتي مش اختبار شامل.", "The short measurement averaged \(Int((cpu * 100).rounded())) percent CPU. This is a temporary reading, not an exhaustive test."))
                facts.append(contentsOf: measured.evidenceFacts)
                limitations.append(contentsOf: measured.evidenceLimitations)
                if (measured.worstThermalState ?? -1) >= 2 {
                    facts.append(AppLanguage.text("النظام أبلغ عن حالة حرارة مرتفعة أثناء القياس؛ ده مؤشر للمراجعة، مش قراءة درجة حرارة أو إثبات لعطل.", "macOS reported an elevated thermal state during measurement. This is evidence to review, not a temperature reading or confirmed hardware fault."))
                }
            } else { limitations.append(AppLanguage.text("قياس الحمل ناقص أو قديم؛ أعده أثناء ظهور المشكلة قبل تقييم الحالة الحالية.", "Load measurement is incomplete or old. Repeat it while the problem occurs before assessing current health.")) }
        }
        let steps: [DiagnosticStep]
        let title: String
        switch goal {
        case .storage:
            title = AppLanguage.text("نحدد مصدر المساحة الأول", "Identify where space is used first")
            steps = [.init(action: .folderSizes, reason: AppLanguage.text("نحدد المجلدات الأكبر بدل حذف كاش عشوائي.", "Locate the largest folders before deciding which files to remove.")),
                     .init(action: .largeFiles, reason: AppLanguage.text("راجع الملفات اللي حجمها كبير أو عمرها طويل، واختار اللي مش محتاجه.", "Review large or old files and select what you no longer need.")),
                     .init(action: .cleanup, reason: AppLanguage.text("افحص الكاش والسجلات؛ التطبيق هيوضح أي نقص في القراءة.", "Scan cache and logs. Reading gaps will be shown."))]
        case .slowdown:
            title = AppLanguage.text("نقيس الحمل قبل اقتراح تنظيف", "Measure load before suggesting cleanup")
            limitations.append(AppLanguage.text("القياس القصير متاح تحت؛ اعمله أثناء ظهور البطء. مساحة الكاش أو الذاكرة المستخدمة لوحدها مش دليل على السبب.", "Use the short measurement below while the slowdown occurs. Cache size or memory use alone does not identify the cause."))
            let measured = evidence.performance.flatMap { $0.isSufficient && $0.isFresh(at: now) ? $0 : nil }
            let reason: String
            if let measured, let pressure = measured.worstPressure, pressure >= .warning {
                reason = AppLanguage.text("وصل تنبيه ضغط ذاكرة. راجع الذاكرة والعمليات في مراقب النشاط، واحفظ شغلك قبل إغلاق برنامج مش محتاجه؛ مش هنفضّي الذاكرة تلقائيًا.", "Memory pressure was reported. Review memory and processes in Activity Monitor. Save work before quitting an unneeded app. Memory is not cleared automatically.")
            } else if let measured, (measured.worstThermalState ?? -1) >= 2 {
                reason = AppLanguage.text("النظام أبلغ عن حالة حرارة مرتفعة. راجع التهوية والمهام الثقيلة وكرر القياس؛ التنبيه مش إثبات لعطل في الجهاز، والتنظيف مش حل تلقائي ليه.", "macOS reported elevated thermal state. Review ventilation and heavy tasks, then measure again. This does not establish a hardware fault or show cleanup will fix it.")
            } else if measured?.sustainedHighCPU == true {
                reason = AppLanguage.text("الحمل مرتفع خلال معظم القياس. راجع العمليات المقاسة والمهام الجارية؛ اسم العملية وحده مش كفاية لإيقافها.", "Load stayed high through most of the measurement. Review measured processes and active tasks. A name alone cannot authorize stopping.")
            } else if measured != nil {
                reason = AppLanguage.text("القياس مش بيؤكد حمل معالج مرتفع مستمر؛ كرره أثناء ظهور البطء وراجع حدود بيانات الذاكرة والعمليات.", "The measurement does not confirm sustained high CPU load. Repeat during slowdown and review memory and process-data limits.")
            } else {
                reason = AppLanguage.text("ابدأ القياس أثناء ظهور البطء، وبعده راجع العمليات بدل افتراض إن التنظيف هو الحل.", "Measure while the slowdown occurs, then review processes before deciding whether cleanup helps.")
            }
            steps = [.init(action: .monitor, reason: reason),
                     .init(action: .startup, reason: AppLanguage.text("راجع البرامج والخدمات اللي بتبدأ تلقائيًا؛ من غير إيقاف عشوائي.", "Review automatic startup apps and services before stopping anything.")),
                     .init(action: .folderSizes, reason: AppLanguage.text("راجع المساحة لو الديسك قريب من الامتلاء؛ التنظيف مش حل مضمون لكل بطء.", "Review storage if the disk is nearly full. Cleanup cannot guarantee a fix for every slowdown."))]
        case .startup:
            title = AppLanguage.text("نراجع مصدر البرامج اللي بتبدأ لوحدها", "Review automatic startup sources")
            steps = [.init(action: .startup, reason: AppLanguage.text("راجع اسم الخدمة ومسارها ونطاقها، واستخدم إعدادات النظام لما التحكم المباشر مش متاح.", "Review service name, path, and scope. Use System Settings when direct control is unavailable.")),
                     .init(action: .applications, reason: AppLanguage.text("لو البرنامج مش مطلوب، راجع إزالته وبياناته بدل حذف ملف مجهول.", "If an app is unnecessary, review removing the app and its data instead of deleting an unknown file."))]
        case .applications:
            title = AppLanguage.text("نراجع التطبيق وملكية بواقيه", "Review the app and leftover ownership")
            steps = [.init(action: .applications, reason: AppLanguage.text("اختار التطبيق واقفله قبل الإزالة. البيانات والإعدادات باختيار يدوي.", "Choose the app and quit it before removal. Select its data and settings manually.")),
                     .init(action: .history, reason: AppLanguage.text("بعد النقل راجع وجهة كل عنصر والاسترجاع المتاح من السجل.", "After moving, review each destination and available recovery in History."))]
        case .duplicates:
            title = AppLanguage.text("نقارن المحتوى ونحافظ على نسخة سليمة", "Compare contents and preserve a verified copy")
            steps = [.init(action: .duplicates, reason: AppLanguage.text("اختار المجلدات. المقارنة بالمحتوى، والتحقق من نسخة باقية بيتكرر قبل النقل.", "Choose folders. Contents are compared, and a surviving copy is revalidated before moving.")),
                     .init(action: .history, reason: AppLanguage.text("راجع العناصر المنقولة ووجهة استرجاعها لما تكون متاحة.", "Review moved items and their recovery destinations when available."))]
        case .general:
            title = AppLanguage.text("نبدأ بمراجعة خفيفة ومحددة", "Start with a focused review")
            steps = [.init(action: .monitor, reason: AppLanguage.text("راجع الحمل الحالي؛ قراءة واحدة مش حكم شامل على صحة الجهاز.", "Review current load. A single reading is not a complete health assessment.")),
                     .init(action: .care, reason: AppLanguage.text("شوف حماية الماك شغالة ولا لأ؛ قراءة بس من غير تغيير.", "See whether this Mac's protections are on. Nothing is changed.")),
                     .init(action: .cleanup, reason: AppLanguage.text("افحص ملفات التنظيف وراجع السبب قبل أي نقل.", "Scan cleanup files and review reasons before moving.")),
                     .init(action: .history, reason: AppLanguage.text("تابع اللي اتنفذ بالفعل بدل الاعتماد على رقم توفير تقديري.", "Track confirmed actions rather than estimated savings."))]
        case .unsupported:
            title = AppLanguage.text("محتاجين أداة تشخيص متخصصة للمشكلة دي", "Specialist diagnosis is needed for this issue")
            limitations.append(AppLanguage.text("المساعد الحالي متخصص في المساحة والملفات والتطبيقات وبدء التشغيل. مفيش هنا محرك فيروسات أو تشخيص شبكة أو إصلاح أعطال إقلاع.", "This assistant covers storage, files, apps, and startup items. It does not provide malware scanning, network diagnosis, or startup repair."))
            steps = [.init(action: .monitor, reason: AppLanguage.text("تقدر تعرض الحمل الحالي، لكنه مش اختبار أمان أو شبكة ولا تشخيص شامل.", "Current load is available, but is not a security test, network test, or full diagnosis.")),
                     .init(action: .care, reason: AppLanguage.text("هنا حالة حماية الماك، وأوامر صيانة لمشاكل زي موقع مش بيفتح أو بحث ناقص.", "Shows this Mac's protections, and repairs for problems such as a site that will not open or incomplete search."))]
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
