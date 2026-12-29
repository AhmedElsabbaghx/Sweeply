// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Reading order for one advisor plan: goal, evidence, next step. It adds no claim the engine did not make.
struct AdvisorPresentation {
    enum EvidenceLevel: Equatable { case available, limited, none }

    static var caution: String { AppLanguage.text("الخطوات دي اقتراحات للمراجعة، مش تشخيص مؤكد للسبب.", "These steps are suggestions for review, not a confirmed diagnosis.") }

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
        limitations = (scanNotCounted ? [AppLanguage.text("نتيجة الفحص المعروضة فوق مش محسوبة كدليل حالي، لأنها محفوظة أو نطاقها اتغيّر.", "The scan above is saved or its scope changed, so it is not current evidence.")] : []) + plan.limitations
        nextStep = plan.steps.first
        laterSteps = Array(plan.steps.dropFirst())
        if facts.isEmpty {
            evidenceLevel = .none; evidenceTitle = AppLanguage.text("مفيش بيانات كفاية لسه", "Not enough evidence yet")
        } else if limitations.isEmpty {
            evidenceLevel = .available; evidenceTitle = AppLanguage.text("مبني على البيانات المعروضة بس", "Based only on the evidence shown")
        } else {
            evidenceLevel = .limited; evidenceTitle = AppLanguage.text("البيانات ناقصة أو محتاجة تحديث", "Evidence is incomplete or needs refreshing")
        }
    }

    static func actionTitle(_ action: DiagnosticAction) -> String {
        action == .cleanup ? AppLanguage.text("ابدأ الفحص", "Start scan") : AppLanguage.text("افتح الأداة", "Open tool")
    }
}
