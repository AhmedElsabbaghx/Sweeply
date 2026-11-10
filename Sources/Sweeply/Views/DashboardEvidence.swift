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
        case .initial: "جاهز للفحص"
        case .scanning: "الفحص شغّال"
        case .stopping: "بنوقف بأمان"
        case .historical: "نتيجة محفوظة"
        case .scopeChanged: "النطاق اتغيّر"
        case .partial: "نتيجة جزئية"
        case .completed: "جاهز للمراجعة"
        case .nothingFound: "مفيش عناصر للمراجعة"
        case .cancelled: "الفحص اتلغى"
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
        case .historical, .scopeChanged: "حجم في النتيجة السابقة"
        case .partial: "حجم اللي قدرنا نقراه"
        default: "مقاس خلال الفحص"
        }
    }
    var message: String {
        switch self {
        case .initial: "نراجع الكاش والسجلات وملفات التثبيت. إنت بتراجع الاختيار قبل أي نقل للسلة."
        case .scanning: "بنقرأ الملفات في النطاق المحدد. تقدم الفحص بعدد العناصر، من غير نسبة اكتمال تقديرية."
        case .stopping: "مستنيين القراءة الحالية ترجع؛ مفيش ملفات بتتنقل أثناء الفحص."
        case .historical: "الاختيار مقفول في النتيجة المحفوظة؛ الملفات ممكن تكون اتغيّرت. افحص من جديد، وبعد ما يخلص راجع العناصر المتاحة واختار بنفسك."
        case .scopeChanged: "الاستثناءات اتغيّرت. افحص تاني قبل مراجعة أي نقل."
        case .partial: "النتيجة بتغطي اللي اتقرا بس. راجع الأماكن غير المقروءة قبل الاختيار."
        case .completed: "الفحص خلص في الأماكن المحددة. راجع الأسباب والاختيارات قبل ما تقرر."
        case .nothingFound: "الفحص ملقاش عناصر تنظيف في الأماكن المحددة. ده مش تقييم شامل لحالة الجهاز."
        case .cancelled: "النتيجة غير المكتملة مش متاحة للتنظيف. تقدر تبدأ من جديد."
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
