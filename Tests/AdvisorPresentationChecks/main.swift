// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

var checks = 0, failures = 0
func expect(_ condition: Bool, _ name: String) {
    checks += 1
    if !condition { failures += 1 }
    print((condition ? "PASS " : "FAIL ") + name)
}

let now = Date(timeIntervalSince1970: 1_800_000_000)
func plan(_ goal: DiagnosisGoal, _ state: DiagnosticEvidence.ScanState, at: Date? = nil, diskTotal: Int64 = 1000) -> DiagnosticPlan {
    DiagnosisEngine.plan(goal: goal, evidence: .init(diskTotal: diskTotal, diskFree: 500, cleanupState: state, cleanupBytes: 100, scannedAt: at), now: now)
}

let storage = AdvisorPresentation(plan: plan(.storage, .completed, at: now), scanNotCounted: false)
expect(storage.evidenceLevel == .available && storage.limitations.isEmpty, "Fresh completed scan with disk data has no limitation")
expect(storage.evidenceTitle.contains("المعروضة"), "Available evidence stays limited to what is shown")
expect(storage.nextStep?.action == .folderSizes && storage.laterSteps.count == 2, "First engine step is next, the rest keep their order")
expect(storage.goalTitle == DiagnosisGoal.storage.title, "Goal is shown as chosen")

let old = AdvisorPresentation(plan: plan(.storage, .completed, at: now.addingTimeInterval(-3600)), scanNotCounted: false)
expect(old.evidenceLevel == .limited && old.limitations.contains { $0.contains("قديمة") }, "Old scan is limited and says so")
expect(!old.facts.contains { $0.contains("وجد") }, "Old scan size is not offered as a current fact")

let saved = AdvisorPresentation(plan: plan(.general, .notScanned), scanNotCounted: true)
expect(saved.evidenceLevel == .limited && saved.limitations.first?.contains("مش محسوبة") == true, "Saved scan on screen is declared as not counted, first")
expect(saved.limitations.count == plan(.general, .notScanned).limitations.count + 1, "Engine limitations are all kept")

for (state, word) in [(DiagnosticEvidence.ScanState.partial, "جزئي"), (.cancelled, "اتلغى")] {
    let shown = AdvisorPresentation(plan: plan(.storage, state), scanNotCounted: false)
    expect(shown.evidenceLevel == .limited && shown.limitations.contains { $0.contains(word) }, "Scan state stays visible: " + word)
}

let empty = AdvisorPresentation(plan: plan(.general, .notScanned, diskTotal: 0), scanNotCounted: false)
expect(empty.evidenceLevel == .none && empty.facts.isEmpty, "No facts is never presented as evidence")

let slow = AdvisorPresentation(plan: plan(.slowdown, .completed, at: now), scanNotCounted: false)
expect(slow.evidenceLevel == .limited && slow.nextStep?.action == .monitor, "Slowdown starts by measuring and stays limited")
expect(AdvisorPresentation.caution.contains("مش تشخيص"), "The caution denies a confirmed cause")

let unsupported = AdvisorPresentation(plan: plan(.unsupported, .notScanned), scanNotCounted: false)
expect(unsupported.nextStep?.action == .monitor && unsupported.laterSteps.map(\.action) == [.care], "Unsupported goal offers only the reading tools")
expect(AdvisorPresentation.actionTitle(.cleanup) == "ابدأ الفحص" && AdvisorPresentation.actionTitle(.monitor) == "افتح الأداة", "Action titles keep their meaning")

print("\(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
