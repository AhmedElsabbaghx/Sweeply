// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Presentation-only evidence priority. A saved result or a changed scope is never labelled current.
enum DashboardEvidence: Equatable {
    case initial, scanning, stopping, historical, scopeChanged, partial, completed, nothingFound, cancelled

    static func resolve(running: Bool, cancelling: Bool, restored: Bool, scopeChanged: Bool,
                        outcome: ScanReport<[CleanGroup]>.Outcome?, itemCount: Int = 1) -> Self {
        if cancelling { return .stopping }
        if running { return .scanning }
        if scopeChanged { return .scopeChanged }
        if restored { return .historical }
        switch outcome {
        case .completed: return itemCount == 0 ? .nothingFound : .completed
        case .partial: return .partial
        case .cancelled: return .cancelled
        case nil: return .initial
        }
    }
    var title: String {
        switch self {
        case .initial: AppLanguage.text("جاهز للفحص", "Ready to scan")
        case .scanning: AppLanguage.text("الفحص شغّال", "Scanning")
        case .stopping: AppLanguage.text("بنوقف بأمان", "Stopping safely")
        case .historical: AppLanguage.text("نتيجة محفوظة", "Saved result")
        case .scopeChanged: AppLanguage.text("النطاق اتغيّر", "Scope changed")
        case .partial: AppLanguage.text("نتيجة جزئية", "Partial result")
        case .completed: AppLanguage.text("جاهز للمراجعة", "Ready to review")
        case .nothingFound: AppLanguage.text("مفيش عناصر للمراجعة", "No items to review")
        case .cancelled: AppLanguage.text("الفحص اتلغى", "Scan cancelled")
        }
    }
    var symbol: String {
        switch self {
        case .initial: "sparkle"
        case .scanning: "magnifyingglass"
        case .stopping, .cancelled: "pause.circle"
        case .historical: "clock.arrow.circlepath"
        case .scopeChanged, .partial: "exclamationmark.triangle"
        case .completed, .nothingFound: "checkmark.circle"
        }
    }
    var needsAttention: Bool { [.historical, .scopeChanged, .partial, .cancelled].contains(self) }
    var hasCurrentResult: Bool { self == .completed || self == .partial }
    var showsMeasuredBytes: Bool { hasCurrentResult || self == .nothingFound || self == .historical || self == .scopeChanged }
    var measurementLabel: String {
        switch self {
        case .historical, .scopeChanged: AppLanguage.text("حجم في النتيجة السابقة", "Size in previous result")
        case .partial: AppLanguage.text("حجم اللي قدرنا نقراه", "Size of readable items")
        default: AppLanguage.text("مقاس خلال الفحص", "Measured during scan")
        }
    }
    var message: String {
        switch self {
        case .initial: AppLanguage.text("نراجع الكاش والسجلات وملفات التثبيت. إنت بتراجع الاختيار قبل أي نقل للسلة.", "Review cache, logs, and installers. Confirm your choices before any move to Trash.")
        case .scanning: AppLanguage.text("بنقرأ الملفات في النطاق المحدد. تقدم الفحص بعدد العناصر، من غير نسبة اكتمال تقديرية.", "Reading files within the selected scope. Progress shows inspected items without an estimated completion percentage.")
        case .stopping: AppLanguage.text("مستنيين القراءة الحالية ترجع؛ مفيش ملفات بتتنقل أثناء الفحص.", "Waiting for the current read to return. No files are moved while scanning.")
        case .historical: AppLanguage.text("الاختيار مقفول في النتيجة المحفوظة؛ الملفات ممكن تكون اتغيّرت. افحص من جديد، وبعد ما يخلص راجع العناصر المتاحة واختار بنفسك.", "Selection is locked in saved results because files may have changed. Scan again, review available items, and make your choices.")
        case .scopeChanged: AppLanguage.text("الاستثناءات اتغيّرت. افحص تاني قبل مراجعة أي نقل.", "Exclusions changed. Scan again before reviewing a move.")
        case .partial: AppLanguage.text("النتيجة بتغطي اللي اتقرا بس. راجع الأماكن غير المقروءة قبل الاختيار.", "Results cover only readable locations. Review reading gaps before selecting.")
        case .completed: AppLanguage.text("الفحص خلص في الأماكن المحددة. راجع الأسباب والاختيارات قبل ما تقرر.", "Scan complete within selected locations. Review reasons and selections before deciding.")
        case .nothingFound: AppLanguage.text("الفحص ملقاش عناصر تنظيف في الأماكن المحددة. ده مش تقييم شامل لحالة الجهاز.", "No cleanup items found within selected locations. This is not a full assessment of your Mac.")
        case .cancelled: AppLanguage.text("النتيجة غير المكتملة مش متاحة للتنظيف. تقدر تبدأ من جديد.", "Incomplete results cannot be used for cleanup. You can start again.")
        }
    }
}

struct DashboardDiskReading: Equatable {
    let total: Int64
    let free: Int64
    var usedFraction: Double? {
        guard total > 0, free >= 0, free <= total else { return nil }
        return Double(total - free) / Double(total)
    }
}
