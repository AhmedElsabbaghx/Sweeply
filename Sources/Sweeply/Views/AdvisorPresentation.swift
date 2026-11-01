import Foundation

/// Reading order for one advisor plan: goal, evidence, next step. It adds no claim the engine did not make.
struct AdvisorPresentation {
    enum EvidenceLevel: Equatable { case available, limited, none }

    static let caution = "الخطوات دي اقتراحات للمراجعة، مش تشخيص مؤكد للسبب."

    let goalTitle: String
    let planTitle: String
    let evidenceLevel: EvidenceLevel
    let evidenceTitle: String
    let facts: [String]
    let limitations: [String]
    let nextStep: DiagnosticStep?
    let laterSteps: [DiagnosticStep]

    /// `scanNotCounted` is true when a saved or out-of-scope scan is on screen but the plan ignored it.
    init(plan: DiagnosticPlan, scanNotCounted: Bool) {
        goalTitle = plan.goal.title
        planTitle = plan.title
        facts = plan.facts
        limitations = (scanNotCounted ? ["نتيجة الفحص المعروضة فوق مش محسوبة كدليل حالي، لأنها محفوظة أو نطاقها اتغيّر."] : []) + plan.limitations
        nextStep = plan.steps.first
        laterSteps = Array(plan.steps.dropFirst())
        if facts.isEmpty {
            evidenceLevel = .none; evidenceTitle = "مفيش بيانات كفاية لسه"
        } else if limitations.isEmpty {
            evidenceLevel = .available; evidenceTitle = "مبني على البيانات المعروضة بس"
        } else {
            evidenceLevel = .limited; evidenceTitle = "البيانات ناقصة أو محتاجة تحديث"
        }
    }

    static func actionTitle(_ action: DiagnosticAction) -> String {
        action == .cleanup ? "ابدأ الفحص" : "افتح الأداة"
    }
}
