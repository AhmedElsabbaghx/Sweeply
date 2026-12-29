// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

let url = URL(fileURLWithPath: "/synthetic/fixture")
let pending = CleanItem(url: url, size: 1, captureIdentity: false)
var checks = 0
var failures = 0
func check(_ name: String, _ result: TrashResult, _ expected: String) {
    checks += 1
    if TrashResultPresentation.title(for: result) != expected {
        failures += 1; print("FAIL \(name)")
    } else { print("PASS \(name)") }
}
check("All moved", .init(trashed: [url]), "اتنقلوا للسلة")
check("Journal warning preserves actual move", .init(trashed: [url], warnings: ["journal update failed"]), "اتنقلوا للسلة مع تحذير")
check("Some failed", .init(trashed: [url], failed: [(url, "changed")]), "اتنقل جزء من العناصر")
check("Some await permission", .init(trashed: [url], needsAdmin: [pending]), "اتنقل جزء من العناصر")
check("Mixed failure and pending", .init(trashed: [url], failed: [(url, "changed")], needsAdmin: [pending]), "اتنقل جزء من العناصر")
check("Partial stays partial despite warning", .init(trashed: [url], failed: [(url, "changed")], warnings: ["journal"]), "اتنقل جزء من العناصر")
check("All refused", .init(failed: [(url, "changed")]), "النقل متنفّذش")
check("Only permission pending", .init(needsAdmin: [pending]), "النقل محتاج موافقتك")
check("Refused and pending, none moved", .init(failed: [(url, "changed")], needsAdmin: [pending]), "فيه عناصر متنقلتش")
check("Empty operation", .init(), "مفيش عناصر اتنقلت")
check("Warning alone does not claim move", .init(warnings: ["journal"]), "مفيش عناصر اتنقلت")
check("Byte count alone does not claim move", .init(freed: 100), "مفيش عناصر اتنقلت")
check("Unknown external reply", .init(uncertain: [(url, "no reply")]), "نتيجة النقل غير مؤكدة")
check("Moved and unknown", .init(trashed: [url], uncertain: [(url, "no reply")]), "اتنقل جزء من العناصر")
check("Failed and unknown", .init(failed: [(url, "denied")], uncertain: [(url, "no reply")]), "نتيجة النقل غير مؤكدة")
check("Unknown and permission pending", .init(uncertain: [(url, "no reply")], needsAdmin: [pending]), "نتيجة النقل غير مؤكدة")
print("\(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
