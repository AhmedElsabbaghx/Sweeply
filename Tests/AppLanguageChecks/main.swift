// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

var checks = 0
var failures = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    checks += 1
    if !condition() { failures += 1; print("FAIL " + message) }
}
func language(_ value: String) {
    UserDefaults.standard.setVolatileDomain([AppLanguage.preferenceKey: value], forName: UserDefaults.argumentDomain)
}

language("en")
check(AppLanguage.english, "same persisted key enables English throughout the app")
check(AppLanguage.text("عربي", "English") == "English", "English selected")
check(AppLanguage.localized("ملفات النظام الزايدة") == "System Junk", "saved category translates without rescan")
let path = "/fixture/{1}/ملف مهم.app"
let original = "التطبيق نفسه — حصر مالكي البيانات غير مكتمل، فالبواقي مش متاحة للإزالة في الفحص ده. "
check(AppLanguage.localized(original).contains("incomplete"), "retained ownership warning is translated")
let reason = "مسار بيانات مستثنى، فمش بنقراه: " + path
let englishReason = AppLanguage.localized(reason)
check(englishReason.hasSuffix(path), "path contents are preserved")
check(AppLanguage.localized("رقم العملية: 123") == "Process ID: 123", "interpolated retained label translates")
check(AppLanguage.date(Date(timeIntervalSince1970: 0)).contains("Jan"), "English date uses the selected locale")
let unrelated = "/fixture/notes.txt"
check(AppLanguage.localized(unrelated) == unrelated, "unknown data stays literal")
language("ar")
check(!AppLanguage.english, "switch back to Arabic")
check(AppLanguage.text("عربي", "English") == "عربي", "Arabic selected")
check(AppLanguage.localized("System Junk") == "ملفات النظام الزايدة", "saved English category translates back")
let captured = "/fixture/{1}/notes.app"
let englishWithCapture = "Profile " + captured
check(AppLanguage.localized(englishWithCapture) == "الملف الشخصي " + captured, "placeholder-like filename remains literal")
language("en")
let began = Date()
for _ in 0..<1000 { _ = AppLanguage.localized(reason) }
check(Date().timeIntervalSince(began) < 1, "repeated descriptions use bounded cached translation")
for (languages, expected) in [(["ar-EG", "en"], "ar"), (["ar"], "ar"), (["en-EG", "ar-EG"], "en"), (["fr-FR", "ar"], "en"), (["arn-CL"], "en"), ([], "en")] {
    check(AppLanguage.forMac(languages) == expected, "a first launch follows the Mac's language: \(languages)")
}
let data = try Data(contentsOf: URL(fileURLWithPath: "Resources/AppTranslations.plist"))
let catalog = try PropertyListDecoder().decode([String: String].self, from: data)
check(catalog.count > 1200, "full product translation catalog is packaged")
let slots = try NSRegularExpression(pattern: #"\{\d+\}"#)
for (source, target) in catalog {
    let sourceSlots = slots.matches(in: source, range: NSRange(source.startIndex..., in: source))
        .map { String(source[Range($0.range, in: source)!]) }.sorted()
    let targetSlots = slots.matches(in: target, range: NSRange(target.startIndex..., in: target))
        .map { String(target[Range($0.range, in: target)!]) }.sorted()
    check(sourceSlots == targetSlots, "interpolation slots preserved")
}
print("\(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
