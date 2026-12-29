// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

// Compiled with the Core sources and BrowserCachePresentation.swift by test-browser-review-ui.sh.
// Pure presentation rules only: nothing here touches the filesystem or the Trash.
var failures = 0, checks = 0
func expect(_ condition: Bool, _ name: String) {
    checks += 1
    if condition { print("PASS \(name)") } else { failures += 1; print("FAIL \(name)") }
}

let definition = BrowserDefinition(id: "chrome", name: "Google Chrome", bundleID: "com.google.Chrome", layout: .chromium(relativeRoot: "Google/Chrome"))
let path = "/fixture/" + String(repeating: "very-long-folder/", count: 40) + "Cache"

func location(_ state: BrowserCacheLocation.State, size: Int64 = 4096, offered: Bool? = nil, name: String = "Cache") -> BrowserCacheLocation {
    let url = URL(fileURLWithPath: path + "-" + name + "-\(state.title)")
    return BrowserCacheLocation(browserID: "chrome", profileID: "Default", name: name, url: url, state: state, size: size,
                                item: (offered ?? (state == .ready)) ? CleanItem(url: url, size: size) : nil)
}
func coverage(_ status: BrowserCoverage.Status, _ locations: [BrowserCacheLocation], notes: [String] = [], unknown: [String] = [],
              definition: BrowserDefinition = definition) -> BrowserCoverage {
    let profile = BrowserProfile(browserID: definition.id, folder: "Default", displayName: "ملف طويل جدًا " + String(repeating: "x", count: 300),
                                 keptPersonalData: ["Cookies", "History"], locations: locations)
    return BrowserCoverage(browser: definition, installed: true, wasRunning: false, status: status, profiles: [profile], unknownFolders: unknown, notes: notes)
}
func report(_ browsers: [BrowserCoverage], limit: Bool = false) -> BrowserCacheReport {
    var value = BrowserCacheReport(); value.browsers = browsers; value.workLimitReached = limit; return value
}

// Rows: only a ready, offered location with no lock and no running browser can be selected.
let ready = location(.ready)
expect(BrowserRowPresentation(location: ready, browserRunning: false, lock: nil).canSelect, "Ready location is selectable")
expect(BrowserRowPresentation(location: ready, browserRunning: false, lock: nil).lockReasons.isEmpty, "Ready location has no lock reason")
let running = BrowserRowPresentation(location: ready, browserRunning: true, lock: nil)
expect(!running.canSelect && running.statusTitle == "المتصفح شغال" && running.tone == .warning, "Running browser locks a ready location and says why")
for lock in [BrowserReviewLock.scanning, .noResult, .cancelled, .scopeChanged] {
    let row = BrowserRowPresentation(location: ready, browserRunning: false, lock: lock)
    expect(!row.canSelect && row.lockReasons.contains(lock.reason), "Review lock blocks selection with its reason: \(lock)")
}
expect(!BrowserRowPresentation(location: location(.ready, offered: false), browserRunning: false, lock: nil).canSelect, "Ready state without an item is not selectable")

let lockedStates: [BrowserCacheLocation.State] = [.empty, .partial, .missing, .unreadable, .excluded, .symbolicLink, .unexpected, .changed, .refused("مسار محمي"), .notMeasured]
for state in lockedStates {
    let row = BrowserRowPresentation(location: location(state), browserRunning: false, lock: nil)
    expect(!row.canSelect && !row.lockReasons.isEmpty, "State locks with a reason: \(state.title)")
    // An item should never be there, but the state alone must still refuse it.
    let forced = BrowserRowPresentation(location: location(state, offered: true), browserRunning: false, lock: nil)
    expect(!forced.canSelect, "State refuses even if an item is present: \(state.title)")
}
expect(BrowserRowPresentation(location: location(.refused("مسار محمي")), browserRunning: false, lock: nil).lockReasons == ["مسار محمي"], "Engine refusal reason is shown unchanged")
expect(BrowserRowPresentation(location: location(.refused(String(repeating: "س", count: 500))), browserRunning: false, lock: nil).statusTitle == "مرفوض", "Long refusal stays out of the short badge")

// Unknown stays unknown.
expect(BrowserRowPresentation(location: location(.unreadable, size: 0), browserRunning: false, lock: nil).sizeText == "الحجم مش معروف", "Unreadable size is unknown, not zero")
expect(BrowserRowPresentation(location: location(.notMeasured, size: 0), browserRunning: false, lock: nil).sizeText == "الحجم مش معروف", "Unmeasured size is unknown, not zero")
expect(BrowserRowPresentation(location: location(.partial, size: 4096), browserRunning: false, lock: nil).sizeText.hasPrefix("المقاس"), "Partial size describes measured bytes without claiming a lower bound")
expect(BrowserRowPresentation(location: location(.empty, size: 0), browserRunning: false, lock: nil).sizeText == "فاضي", "Only a measured empty folder says empty")
for state in [BrowserCacheLocation.State.partial, .unreadable, .notMeasured] {
    expect(BrowserRowPresentation(location: location(state), browserRunning: false, lock: nil).lockReasons.joined().contains("مش معناه إنه نضيف"), "Unknown is not called clean: \(state.title)")
}

// Spoken text carries the lock, not only the visual lock icon.
let spokenLocked = BrowserRowPresentation(location: location(.unreadable), browserRunning: false, lock: nil).spokenSummary(name: "Cache")
expect(spokenLocked.contains("مقفول") && spokenLocked.contains("مقدرناش نقراه"), "Spoken summary states the lock reason")
expect(BrowserRowPresentation(location: ready, browserRunning: false, lock: nil).spokenSummary(name: "Cache").contains("متاح للمراجعة"), "Spoken summary states availability")

// Result summary.
let complete = BrowserResultSummary(report: report([coverage(.covered, [ready])]), outcome: .completed, lock: nil, runningBundleIDs: [])
expect(complete.kind == .complete && complete.title.contains("للمسارات المدعومة"), "Complete result is limited to supported paths")
expect(complete.counts == ["جاهز للمراجعة: 1"], "Complete result counts what is ready")
expect(BrowserResultSummary(report: report([coverage(.partial, [ready])]), outcome: .completed, lock: nil, runningBundleIDs: []).kind == .partial, "A partial browser makes the result partial")
expect(BrowserResultSummary(report: report([coverage(.covered, [ready])]), outcome: .partial, lock: nil, runningBundleIDs: []).kind == .partial, "Scan read problems make the result partial")
let coverageOnly = BrowserResultSummary(report: report([coverage(.partial, [ready])]), outcome: .completed, lock: nil, runningBundleIDs: [])
expect(coverageOnly.title.contains("تغطية") && !coverageOnly.title.contains("نتيجة جزئية") && coverageOnly.detail.contains("الفحص خلص"), "A finished scan with limited coverage does not contradict the status card")
let scanPartial = BrowserResultSummary(report: report([coverage(.covered, [ready])]), outcome: .partial, lock: nil, runningBundleIDs: [])
expect(scanPartial.title == "نتيجة جزئية", "A partial scan keeps the partial title")
let limited = BrowserResultSummary(report: report([coverage(.covered, [ready])], limit: true), outcome: .completed, lock: nil, runningBundleIDs: [])
expect(limited.kind == .partial && limited.title == "نتيجة جزئية" && limited.detail.contains("مش معناه إنه نضيف"), "Work limit makes the result partial and unknown")
let unsupportedDefinition = BrowserDefinition(id: "opera", name: "Opera", bundleID: "com.operasoftware.Opera", layout: .unsupported)
let withUnsupported = BrowserResultSummary(report: report([BrowserCoverage(browser: unsupportedDefinition, installed: true, wasRunning: false, status: .unsupported, profiles: [], unknownFolders: [], notes: [])]), outcome: .completed, lock: nil, runningBundleIDs: [])
expect(withUnsupported.kind == .partial && withUnsupported.counts.contains("مش مدعوم: Opera"), "Unsupported browser is named and never complete")
let none = BrowserResultSummary(report: report([coverage(.notFound, [])]), outcome: .completed, lock: nil, runningBundleIDs: [])
expect(none.kind == .noBrowsers && none.detail.contains("مش معناه"), "Empty result does not claim the Mac has no cache")
let cancelledSummary = BrowserResultSummary(report: report([coverage(.covered, [ready])]), outcome: .cancelled, lock: .cancelled, runningBundleIDs: [])
expect(cancelledSummary.kind == .readOnly && cancelledSummary.counts == ["كان جاهز وقت الفحص: 1"], "Cancelled result is read only and does not call items ready")
let mixed = BrowserResultSummary(report: report([coverage(.partial, [ready, location(.partial), location(.notMeasured), location(.unreadable), location(.excluded), location(.changed), location(.symbolicLink), location(.empty), location(.missing)])]), outcome: .completed, lock: nil, runningBundleIDs: ["com.google.Chrome"])
expect(mixed.counts == ["مقفول لأن المتصفح شغال: 1", "جزئي أو ماتقاسش: 2", "مش مقروء: 1", "مستثنى: 1", "اتغيّر أثناء الفحص: 1", "مرفوض: 1"], "Counts separate each state and running locks")

expect(BrowserReviewLock.current(isRunning: true, hasResult: true, outcome: .completed, scopeChanged: false) == .scanning, "Running scan locks review")
expect(BrowserReviewLock.current(isRunning: false, hasResult: true, outcome: .cancelled, scopeChanged: false) == .cancelled, "Cancelled scan locks review")
expect(BrowserReviewLock.current(isRunning: false, hasResult: true, outcome: .completed, scopeChanged: true) == .scopeChanged, "Changed exclusions lock review")
expect(BrowserReviewLock.current(isRunning: false, hasResult: false, outcome: nil, scopeChanged: false) == .noResult, "No result locks review")
expect(BrowserReviewLock.current(isRunning: false, hasResult: true, outcome: .partial, scopeChanged: false) == nil, "A finished partial scan can still review measured items")

// Selection.
expect(BrowserSelection.toggled([], id: "a", selectable: ["a"]) == ["a"], "Selectable row toggles on")
expect(BrowserSelection.toggled(["a"], id: "a", selectable: ["a"]) == [], "Selectable row toggles off")
expect(BrowserSelection.toggled([], id: "locked", selectable: ["a"]) == [], "Locked row cannot be selected")
expect(BrowserSelection.toggled(["old"], id: "a", selectable: ["a"]) == ["a"], "Toggling drops an entry that is no longer selectable")
expect(BrowserSelection.pruned(["a", "b"], selectable: ["b"]) == ["b"], "Pruning keeps only selectable rows")
expect(BrowserSelection.pruned(["a"], selectable: []) == [], "Lock leaves no selection to come back later")
let chrome = coverage(.covered, [ready])
expect(BrowserSelection.blockMessage(lock: .cancelled, selectedBrowsers: [], liveBundleIDs: []) == BrowserReviewLock.cancelled.reason, "Lock blocks the move at confirmation")
expect(BrowserSelection.blockMessage(lock: nil, selectedBrowsers: [chrome], liveBundleIDs: ["com.google.Chrome"])?.contains("Google Chrome") == true, "Browser opened after selection blocks the move")
expect(BrowserSelection.blockMessage(lock: nil, selectedBrowsers: [chrome], liveBundleIDs: ["other"]) == nil, "Another app does not block the move")

// Details keep the full text.
let profile = chrome.profiles[0]
let longReason = String(repeating: "سبب طويل ", count: 80)
let long = location(.refused(longReason), name: String(repeating: "name", count: 100))
let detail = BrowserDetail.location(long, profile: profile, browser: chrome, browserRunning: true, lock: .scopeChanged)
expect(detail.title == long.name && detail.copyText.contains(long.name), "Details keep the full name")
expect(detail.copyText.contains(long.url.path), "Details keep the full path")
expect(detail.copyText.contains(longReason) && detail.copyText.contains("المتصفح شغال") && detail.copyText.contains(BrowserReviewLock.scopeChanged.reason), "Details keep every lock reason")
expect(detail.sections.first { $0.heading == "المسار" }?.isPath == true, "Path section reads left to right")
expect(Set(detail.sections.map(\.id)).count == detail.sections.count, "Section identities are unique")
let readyDetail = BrowserDetail.location(ready, profile: profile, browser: chrome, browserRunning: false, lock: nil)
expect(!readyDetail.sections.contains { $0.heading == "ليه مقفول" }, "Unlocked row shows no lock section")
let note = String(repeating: "ملاحظة طويلة ", count: 60)
let noted = coverage(.partial, [ready], notes: [note], unknown: ["Stranger"])
let browserDetail = BrowserDetail.browser(noted, status: "تغطية جزئية", running: true)
expect(browserDetail.copyText.contains(note) && browserDetail.copyText.contains("Stranger") && browserDetail.copyText.contains("شغال"), "Browser details keep notes, unknown folders and running state")
let profileDetail = BrowserDetail.profile(profile, browser: chrome)
expect(profileDetail.title == profile.displayName && profileDetail.copyText.contains("Cookies"), "Profile details keep the full name and kept data")

for lock in [BrowserReviewLock.scanning, .noResult, .cancelled, .scopeChanged] {
    let locked = BrowserRowPresentation(location: ready, browserRunning: false, lock: lock)
    expect(locked.statusTitle == "للقراءة بس" && locked.tone == .warning, "Locked row never keeps the ready badge")
    expect(!locked.spokenSummary(name: "Cache").contains("جاهز"), "Locked row is not spoken as ready")
}
let notOffered = BrowserRowPresentation(location: location(.ready, offered: false), browserRunning: false, lock: nil)
expect(!notOffered.canSelect && notOffered.statusTitle == "مش متاح", "Ready state without an item is not called ready")

let ids: Set<String> = [BrowserDetail.rowID(browser: chrome), BrowserDetail.rowID(profile: profile), ready.id]
expect(ids.count == 3, "Row identities of browser, profile and location cannot collide")

for state in [BrowserCacheLocation.State.partial, .changed, .unexpected, .notMeasured, .refused("blocked")] {
    let text = BrowserRowPresentation(location: location(state, size: 8192), browserRunning: false, lock: nil).sizeText
    expect(text.contains("المقاس") && !text.contains("على الأقل"), "Uncertain or historical bytes do not claim a mathematical lower bound: \(state.title)")
}

print("\(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
