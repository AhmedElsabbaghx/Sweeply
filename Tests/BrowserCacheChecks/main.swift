// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation

// Compiled with the Core sources by test-browser-startup.sh. Works only inside its own fixture folder,
// under the current directory, because the Trash route refuses temporary system paths.
var failures = 0, checks = 0
func expect(_ condition: Bool, _ name: String) {
    checks += 1
    if condition { print("PASS \(name)") } else { failures += 1; print("FAIL \(name)") }
}

let fm = FileManager.default
let base = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".test-browser-\(UUID().uuidString)")
try fm.createDirectory(at: base, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: base) }

func folder(_ path: String, in parent: URL) -> URL {
    let url = parent.appendingPathComponent(path)
    try? fm.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
func file(_ path: String, in parent: URL, bytes: Int = 8192) {
    let url = parent.appendingPathComponent(path)
    try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    fm.createFile(atPath: url.path, contents: Data(repeating: 7, count: bytes))
}
func write(_ text: String, _ path: String, in parent: URL) {
    let url = parent.appendingPathComponent(path)
    try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? text.write(to: url, atomically: true, encoding: .utf8)
}
func environment(_ home: URL, installed: Set<String> = [], running: Set<String> = []) -> BrowserEnvironment {
    BrowserEnvironment(home: home, isInstalled: { installed.contains($0) }, runningBundleIDs: { running }, actionReason: { _ in nil })
}
let support = "Library/Application Support", caches = "Library/Caches"

/// Chrome fixture with one cache and every kind of personal data beside it.
func chromeHome(_ name: String, profile: String = "Default") -> URL {
    let home = folder(name, in: base)
    file("\(support)/Google/Chrome/\(profile)/Preferences", in: home, bytes: 10)
    for keep in ["Cookies", "Login Data", "History", "Bookmarks", "Web Data", "Sessions/Session_1", "Local Storage/leveldb/1.log", "IndexedDB/x/1", "Extensions/e/1"] {
        file("\(support)/Google/Chrome/\(profile)/\(keep)", in: home, bytes: 100)
    }
    file("\(caches)/Google/Chrome/\(profile)/Cache/Cache_Data/f_1", in: home, bytes: 40960)
    file("\(caches)/Google/Chrome/\(profile)/Code Cache/js/a", in: home, bytes: 8192)
    file("\(support)/Google/Chrome/\(profile)/GPUCache/data_0", in: home, bytes: 4096)
    return home
}
func run(_ home: URL, exclusions: [URL] = [], installed: Set<String> = [], running: Set<String> = [],
         limits: BrowserCacheLimits = .init(), cancelled: Bool = false) -> (report: BrowserCacheReport, scan: ScanReport<Int>) {
    let context = ScanContext(exclusions: .init(urls: exclusions))
    if cancelled { context.cancel() }
    let report = BrowserCacheScanner.scan(context: context, environment: environment(home, installed: installed, running: running), limits: limits)
    return (report, ScanReport(value: report.items.count, context: context))
}
func browser(_ report: BrowserCacheReport, _ id: String) -> BrowserCoverage { report.browsers.first { $0.browser.id == id }! }
func location(_ report: BrowserCacheReport, _ id: String, _ name: String, profile: String = "Default") -> BrowserCacheLocation? {
    browser(report, id).profiles.first { $0.folder == profile }?.locations.first { $0.name == name }
}

// Normal profile
let normalHome = chromeHome("normal")
write(#"{"profile":{"info_cache":{"Default":{"name":"الشغل"}}}}"#, "\(support)/Google/Chrome/Local State", in: normalHome)
let normal = run(normalHome, installed: ["com.google.Chrome"])
let chrome = browser(normal.report, "chrome")
expect(normal.scan.outcome == .completed, "A readable browser completes")
expect(chrome.status == .covered, "A full supported browser reads as covered")
expect(chrome.profiles.count == 1 && chrome.profiles[0].displayName == "الشغل", "The profile name comes from its index")
expect(Set(normal.report.items.map(\.url.lastPathComponent)) == ["Cache", "Code Cache", "GPUCache"], "Only the known cache folders are offered")
expect(normal.report.items.allSatisfy { !$0.recommended }, "Nothing is selected for the user")
expect(normal.report.items.allSatisfy { $0.snapshot != nil }, "Every offered folder has an identity")
let cacheFolder = normalHome.appendingPathComponent("\(caches)/Google/Chrome/Default/Cache")
expect(location(normal.report, "chrome", "Cache")?.size == FS.size(of: cacheFolder), "The size matches the app's other measurement")

// Personal data is never offered
let offered = normal.report.items.map { $0.url.path.lowercased() }
for word in ["cookies", "login data", "history", "bookmarks", "web data", "sessions", "local storage", "indexeddb", "extensions", "preferences"] {
    expect(!offered.contains { $0.contains(word) }, "Never offered: \(word)")
}
expect(Set(chrome.profiles[0].keptPersonalData).isSuperset(of: ["Cookies", "Login Data", "History", "Bookmarks"]), "Kept personal data is reported by name")
for word in ["cookies", "login data", "history", "bookmarks", "sessions"] {
    expect(BrowserCacheRules.isProtected(word), "Protected name: \(word)")
}

// Personal data found inside a cache folder refuses that folder
let oddHome = chromeHome("odd")
file("\(caches)/Google/Chrome/Default/Cache/Cookies", in: oddHome, bytes: 100)
let odd = run(oddHome)
expect(location(odd.report, "chrome", "Cache")?.state == .unexpected && location(odd.report, "chrome", "Cache")?.item == nil, "A cache holding personal names is refused whole")
expect(browser(odd.report, "chrome").status == .partial, "An unexpected folder lowers the coverage")

// Missing
let emptyHome = folder("nothing", in: base)
let empty = run(emptyHome)
expect(empty.scan.outcome == .completed && empty.report.items.isEmpty, "A home with no browsers has no items")
expect(empty.report.browsers.allSatisfy { $0.status == .notFound }, "Absent browsers read as not found")
let installedOnly = run(emptyHome, installed: ["com.google.Chrome"])
expect(browser(installedOnly.report, "chrome").status == .partial, "Installed with no data does not read as covered")
let opera = run(emptyHome, installed: ["com.operasoftware.Opera"])
expect(browser(opera.report, "opera").status == .unsupported && !browser(opera.report, "opera").notes.isEmpty, "An unsupported browser stays unknown, not clean")
let partialHome = chromeHome("nocode")
try fm.removeItem(at: partialHome.appendingPathComponent("\(caches)/Google/Chrome/Default/Code Cache"))
let partialMissing = run(partialHome)
expect(location(partialMissing.report, "chrome", "Code Cache")?.state == .missing, "A missing cache folder is marked missing")
expect(location(partialMissing.report, "chrome", "Cache")?.item != nil, "Other folders stay available")

let bareHome = folder("bare", in: base)
file("\(support)/Google/Chrome/Default/Preferences", in: bareHome, bytes: 10)
expect(browser(run(bareHome).report, "chrome").status == .partial, "A profile with no known cache folder does not read as covered")

// Malformed and speculative
let brokenHome = chromeHome("broken")
write("{not json", "\(support)/Google/Chrome/Local State", in: brokenHome)
let broken = run(brokenHome)
expect(browser(broken.report, "chrome").profiles.first?.displayName == "Default", "A broken index falls back to the folder name")
expect(browser(broken.report, "chrome").status == .partial, "A broken index is reported")
_ = folder("\(support)/Google/Chrome/Profile 9", in: brokenHome)
file("\(caches)/Google/Chrome/Profile 9/Cache/a", in: brokenHome)
file("\(caches)/Google/Chrome/Stranger/Cache/a", in: brokenHome)
let unknown = run(brokenHome)
expect(browser(unknown.report, "chrome").profiles.count == 1, "A folder with no Preferences file is not a profile")
expect(Set(browser(unknown.report, "chrome").unknownFolders) == ["Profile 9", "Stranger"], "Unattributed cache folders are named")
expect(!unknown.report.items.contains { $0.url.path.contains("Stranger") || $0.url.path.contains("Profile 9") }, "Unattributed cache folders are never offered")
let orphanHome = folder("orphan", in: base)
file("\(caches)/Google/Chrome/Default/Cache/a", in: orphanHome)
let orphan = run(orphanHome)
expect(orphan.report.items.isEmpty && browser(orphan.report, "chrome").unknownFolders == ["Default"], "Caches with no profile data cannot be attributed")
let foxHome = folder("fox", in: base)
file("\(support)/Firefox/Profiles/abc.default/places.sqlite", in: foxHome)
file("\(support)/Firefox/Profiles/abc.default/cookies.sqlite", in: foxHome)
file("\(caches)/Firefox/Profiles/abc.default/cache2/entries/1", in: foxHome)
let elsewhere = folder("elsewhere", in: foxHome)
file("cache2/secret", in: elsewhere)
write("""
[General]
Version=2
[Profile0]
Name=أساسي
IsRelative=1
Path=Profiles/abc.default
[Profile1]
Name=Traversal
IsRelative=1
Path=Profiles/../../../../elsewhere
[Profile2]
Name=Absolute
IsRelative=0
Path=\(elsewhere.path)
""", "\(support)/Firefox/profiles.ini", in: foxHome)
let fox = run(foxHome)
expect(browser(fox.report, "firefox").profiles.map(\.displayName) == ["أساسي"], "Firefox profiles come from profiles.ini")
expect(fox.report.items.map(\.url.lastPathComponent) == ["cache2"], "Firefox offers its cache folder alone")
expect(browser(fox.report, "firefox").notes.count == 2, "Traversal and absolute profile paths are refused and reported")
expect(!fox.report.items.contains { $0.url.path.contains("elsewhere") }, "A crafted profile path leads nowhere")
expect(browser(fox.report, "firefox").profiles[0].keptPersonalData.contains("places.sqlite"), "Firefox history is reported as kept")
let noIni = folder("noini", in: base)
file("\(support)/Firefox/Profiles/x/places.sqlite", in: noIni)
file("\(caches)/Firefox/Profiles/x/cache2/1", in: noIni)
expect(run(noIni).report.items.isEmpty, "Without profiles.ini nothing is guessed")
write(String(repeating: "x", count: 64), "\(support)/Firefox/profiles.ini", in: noIni)
expect(run(noIni).report.items.isEmpty, "A meaningless profiles.ini offers nothing")

// Safari
let safariHome = folder("safari", in: base)
file("\(caches)/com.apple.Safari/WebKitCache/v/1", in: safariHome)
file("\(caches)/com.apple.Safari/Cache.db", in: safariHome)
let safari = run(safariHome)
expect(safari.report.items.map(\.url.lastPathComponent) == ["WebKitCache"], "Safari's database stays out")
expect(browser(safari.report, "safari").status == .partial, "Safari is honest about its grouped view")

// Exclusions
let excludedHome = chromeHome("excluded")
let excludedTarget = excludedHome.appendingPathComponent("\(caches)/Google/Chrome/Default/Cache")
let excluded = run(excludedHome, exclusions: [excludedTarget])
expect(location(excluded.report, "chrome", "Cache")?.state == .excluded && location(excluded.report, "chrome", "Cache")?.item == nil, "An excluded folder is not offered")
expect(location(excluded.report, "chrome", "Code Cache")?.item != nil, "Its neighbor stays available")
let insideHome = chromeHome("inside")
let insideChild = insideHome.appendingPathComponent("\(caches)/Google/Chrome/Default/Cache/Cache_Data")
let inside = run(insideHome, exclusions: [insideChild])
expect(location(inside.report, "chrome", "Cache")?.state == .excluded && location(inside.report, "chrome", "Cache")?.item == nil, "A folder holding an exclusion cannot move")
expect(location(inside.report, "chrome", "Cache")?.size == 0, "Excluded content is not measured")
let refused = BrowserCacheScanner.scan(environment: BrowserEnvironment(home: normalHome, isInstalled: { _ in false }, runningBundleIDs: { [] }, actionReason: { _ in "محمي" }))
expect(refused.items.isEmpty, "The safety gate has the last word at scan time")

// Symbolic links
let outside = folder("outside", in: base)
file("treasure.bin", in: outside, bytes: 81920)
let linkHome = chromeHome("link")
let linkCache = linkHome.appendingPathComponent("\(caches)/Google/Chrome/Default/Cache")
try fm.removeItem(at: linkCache)
try fm.createSymbolicLink(at: linkCache, withDestinationURL: outside)
let linked = run(linkHome)
expect(location(linked.report, "chrome", "Cache")?.state == .symbolicLink && location(linked.report, "chrome", "Cache")?.item == nil, "A linked cache folder is refused")
let linkInsideHome = chromeHome("linkinside")
let codeCache = linkInsideHome.appendingPathComponent("\(caches)/Google/Chrome/Default/Code Cache")
let beforeLink = run(linkInsideHome)
try fm.createSymbolicLink(at: codeCache.appendingPathComponent("escape"), withDestinationURL: outside)
let linkedInside = run(linkInsideHome)
expect(location(linkedInside.report, "chrome", "Code Cache")?.size == location(beforeLink.report, "chrome", "Code Cache")?.size, "A link inside a cache is not followed")
let parentHome = chromeHome("linkparent")
let parentReal = parentHome.appendingPathComponent("\(caches)/Google/Chrome/Default")
let moved = folder("moved", in: base).appendingPathComponent("Default")
try fm.moveItem(at: parentReal, to: moved)
try fm.createSymbolicLink(at: parentReal, withDestinationURL: moved)
let linkedParent = run(parentHome)
expect(location(linkedParent.report, "chrome", "Cache")?.state == .symbolicLink && linkedParent.report.items.allSatisfy { !$0.url.path.contains("/Caches/") }, "A linked parent cannot lead a location elsewhere")
let profileLinkHome = chromeHome("linkprofile")
let realProfile = profileLinkHome.appendingPathComponent("\(support)/Google/Chrome/Default")
let movedProfile = folder("movedprofile", in: base).appendingPathComponent("Default")
try fm.moveItem(at: realProfile, to: movedProfile)
try fm.createSymbolicLink(at: realProfile, withDestinationURL: movedProfile)
expect(browser(run(profileLinkHome).report, "chrome").profiles.isEmpty, "A linked profile folder is not followed")
let fileHome = chromeHome("notfolder")
let asFile = fileHome.appendingPathComponent("\(caches)/Google/Chrome/Default/Cache")
try fm.removeItem(at: asFile)
fm.createFile(atPath: asFile.path, contents: Data([1]))
expect(location(run(fileHome).report, "chrome", "Cache")?.state == .unexpected, "A file in place of a cache folder is refused")

// Unreadable content
let lockedHome = chromeHome("locked")
let lockedChild = lockedHome.appendingPathComponent("\(caches)/Google/Chrome/Default/Cache/Cache_Data")
try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: lockedChild.path)
let locked = run(lockedHome)
try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: lockedChild.path)
expect(location(locked.report, "chrome", "Cache")?.state == .partial && location(locked.report, "chrome", "Cache")?.item == nil, "A partly unreadable folder cannot be offered")
expect(locked.scan.outcome == .partial, "The read problem reaches the scan report")
let lockedRootHome = chromeHome("lockedroot")
let lockedRoot = lockedRootHome.appendingPathComponent("\(caches)/Google/Chrome")
try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: lockedRoot.path)
let lockedRootScan = run(lockedRootHome)
try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: lockedRoot.path)
expect(!browser(lockedRootScan.report, "chrome").notes.isEmpty, "An unreadable cache root is said out loud")
expect(browser(lockedRootScan.report, "chrome").status == .partial, "An unreadable cache root never reads as covered")
expect(location(lockedRootScan.report, "chrome", "Cache")?.state == .unreadable, "Locations behind it read as unreadable, not missing")

let safariLocked = folder("safarilocked", in: base)
let safariRoots = ["\(caches)/com.apple.Safari", "Library/Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari"]
for root in safariRoots { _ = folder(root, in: safariLocked); try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: safariLocked.appendingPathComponent(root).path) }
let safariDenied = browser(run(safariLocked).report, "safari")
for root in safariRoots { try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: safariLocked.appendingPathComponent(root).path) }
expect(Set(safariDenied.notes).count == safariDenied.notes.count && !safariDenied.notes.isEmpty, "The same access note appears once")
expect(safariDenied.status == .partial, "Denied Safari caches never read as covered or absent")

// Changes after the scan
let changeHome = chromeHome("change")
let changeJournal = OperationJournal(directory: base.appendingPathComponent("History"))
let changeScan = run(changeHome).report
let changeItem = changeScan.items.first { $0.url.lastPathComponent == "Cache" }!
file("Cache_Data/new_file", in: changeItem.url, bytes: 100)
try fm.removeItem(at: changeItem.url)
_ = folder("Cache", in: changeItem.url.deletingLastPathComponent())
var moves = 0
let staleResult = TrashService.moveToTrash([changeItem], journal: changeJournal, move: { _ in moves += 1; return nil })
expect(moves == 0 && staleResult.failed.count == 1, "A replaced folder fails identity at the move")
let vanished = run(chromeHome("vanish")).report.items.first { $0.url.lastPathComponent == "Code Cache" }!
try fm.removeItem(at: vanished.url)
let goneResult = TrashService.moveToTrash([vanished], journal: changeJournal, move: { _ in moves += 1; return nil })
expect(moves == 0 && goneResult.failed.count == 1, "A vanished folder is refused without a move")

// The shared Trash route, with the mover replaced so nothing real moves
let routeHome = chromeHome("route")
let routeItems = run(routeHome).report.items
let routeJournal = OperationJournal(directory: base.appendingPathComponent("RouteHistory"))
var movedPaths: [String] = []
let routed = TrashService.moveToTrash(routeItems, journal: routeJournal, move: { movedPaths.append($0.path); return nil })
// The real route also refuses while Chrome is open on the machine running these checks.
let chromeOpen = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == "com.google.Chrome" }
expect(routed.failed.count == 3 && routed.trashed.isEmpty && movedPaths.count == (chromeOpen ? 0 : 3), "Selected folders reach the validated mover only with their browser closed, and unchanged sources never imply success")
expect(routed.trashed.allSatisfy { $0.path.contains("Cache") }, "Only cache folders were handed to the mover")
expect(fm.fileExists(atPath: routeHome.appendingPathComponent("\(support)/Google/Chrome/Default/Cookies").path), "Personal data beside them is untouched")

// Cancellation and limits
let cancelled = run(normalHome, cancelled: true)
expect(cancelled.scan.outcome == .cancelled && cancelled.report.items.isEmpty, "A cancelled scan offers nothing")
let bigHome = chromeHome("big")
for index in 0..<3000 { file("\(caches)/Google/Chrome/Default/Cache/many/f\(index)", in: bigHome, bytes: 10) }
// Cancels at a known moment: right after Chrome's inspection starts, before anything of it is measured.
let midContext = ScanContext()
let midEnvironment = BrowserEnvironment(home: bigHome, isInstalled: { if $0 == "com.google.Chrome" { midContext.cancel() }; return false },
                                        runningBundleIDs: { [] }, actionReason: { _ in nil })
let mid = BrowserCacheScanner.scan(context: midContext, environment: midEnvironment)
expect(ScanReport(value: 0, context: midContext).outcome == .cancelled, "A scan cancelled midway reports cancelled")
expect(mid.items.isEmpty, "Nothing interrupted by cancel is offered")
expect(mid.browsers.count < BrowserDefinition.catalog.count, "Browsers after the cancel are not inspected")
var tiny = BrowserCacheLimits(); tiny.visitedEntries = 50
let limited = run(bigHome, limits: tiny)
expect(limited.report.workLimitReached, "The work limit is reported")
expect(location(limited.report, "chrome", "Cache")?.state == .notMeasured && location(limited.report, "chrome", "Cache")?.item == nil, "A folder past the limit is not offered")
var fewProfiles = BrowserCacheLimits(); fewProfiles.profilesPerBrowser = 1
let manyHome = chromeHome("many")
file("\(support)/Google/Chrome/Profile 1/Preferences", in: manyHome, bytes: 10)
let few = run(manyHome, limits: fewProfiles)
expect(browser(few.report, "chrome").profiles.count == 1 && !browser(few.report, "chrome").notes.isEmpty, "The profile limit is reported")
var smallIndex = BrowserCacheLimits(); smallIndex.profileIndexBytes = 4
let hugeIndex = chromeHome("hugeindex")
write(#"{"profile":{}}"#, "\(support)/Google/Chrome/Local State", in: hugeIndex)
expect(!browser(run(hugeIndex, limits: smallIndex).report, "chrome").notes.isEmpty, "An oversized index is not read")

// Hard links count once
let hardHome = chromeHome("hard")
let hardCache = hardHome.appendingPathComponent("\(caches)/Google/Chrome/Default/Code Cache")
let hardBefore = location(run(hardHome).report, "chrome", "Code Cache")?.size
try fm.linkItem(at: hardCache.appendingPathComponent("js/a"), to: hardCache.appendingPathComponent("js/b"))
expect(location(run(hardHome).report, "chrome", "Code Cache")?.size == hardBefore, "A hard link is measured once")

// Separation across profiles and browsers
let splitHome = chromeHome("split")
file("\(support)/Google/Chrome/Profile 1/Preferences", in: splitHome, bytes: 10)
file("\(caches)/Google/Chrome/Profile 1/Cache/a", in: splitHome, bytes: 90112)
file("\(support)/BraveSoftware/Brave-Browser/Default/Preferences", in: splitHome, bytes: 10)
file("\(caches)/BraveSoftware/Brave-Browser/Default/Cache/a", in: splitHome, bytes: 12288)
write(#"{"profile":{"info_cache":{"Default":{"name":"نفس الاسم"},"Profile 1":{"name":"نفس الاسم"}}}}"#, "\(support)/Google/Chrome/Local State", in: splitHome)
let split = run(splitHome, running: ["com.brave.Browser"])
let profileOne = location(split.report, "chrome", "Cache", profile: "Profile 1")
let profileDefault = location(split.report, "chrome", "Cache")
let brave = location(split.report, "brave", "Cache")
expect(browser(split.report, "chrome").profiles.count == 2, "Two profiles stay two with the same display name")
expect(profileOne?.size != profileDefault?.size && brave?.size != profileDefault?.size, "Each profile and browser is measured alone")
let ids = split.report.browsers.flatMap(\.locations).map(\.id)
expect(Set(ids).count == ids.count, "Location identities never collide")
expect(profileOne?.url != profileDefault?.url && brave?.url != profileDefault?.url, "Each location points at its own folder")
expect(browser(split.report, "brave").wasRunning && !browser(split.report, "chrome").wasRunning, "Running state belongs to the right browser")
expect(!split.report.items.contains { $0.url.path.hasPrefix(normalHome.path + "/") }, "Another home's data never appears")

// Long and unusual names
let longName = String(repeating: "اسم طويل جدا ", count: 12)
let longHome = chromeHome("long")
write("{\"profile\":{\"info_cache\":{\"Default\":{\"name\":\"\(longName)\"}}}}", "\(support)/Google/Chrome/Local State", in: longHome)
expect(browser(run(longHome).report, "chrome").profiles[0].displayName == longName, "Long profile names survive intact")
let oddName = "Prof'ile \"x\" ملف"
let oddProfile = chromeHome("oddname", profile: oddName)
expect(run(oddProfile).report.items.count == 3 && browser(run(oddProfile).report, "chrome").profiles[0].folder == oddName, "Unusual folder names work")

// Startup items
let startup = folder("startup", in: base)
func plist(_ name: String, _ dict: [String: Any], in dir: URL = startup) {
    try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0).write(to: dir.appendingPathComponent(name + ".plist"))
}
let realProgram = startup.appendingPathComponent("tool"); fm.createFile(atPath: realProgram.path, contents: Data([1]))
plist("normal", ["Label": "fixture.normal", "Program": realProgram.path, "RunAtLoad": true, "KeepAlive": true])
plist("gone", ["Label": "fixture.gone", "ProgramArguments": ["/nonexistent/Some.app/Contents/MacOS/x", "-a"], "StartInterval": 60, "Disabled": true])
plist("apple", ["Label": "com.apple.fixture", "Program": "/usr/bin/true"])
plist("owner", ["Label": "fixture.owner", "BundleProgram": "Contents/x", "AssociatedBundleIdentifiers": ["com.example.owner"], "WatchPaths": ["/tmp"], "MachServices": ["a": true]])
plist("nolabel", ["Program": "/usr/bin/true"])
try Data("invalid".utf8).write(to: startup.appendingPathComponent("broken.plist"))
try fm.createSymbolicLink(at: startup.appendingPathComponent("linked.plist"), withDestinationURL: realProgram)
try Data(count: LoginItemsService.maxPlistBytes + 1).write(to: startup.appendingPathComponent("huge.plist"))
try Data("x".utf8).write(to: startup.appendingPathComponent("note.txt"))
let launchd: LoginItemsService.Runner = { args in
    args.first == "print-disabled" ? LaunchctlResult(status: 0, output: "disabled services = {\n\t\"fixture.normal\" => disabled\n\t\"fixture.gone\" => enabled\n}\n") : LaunchctlResult(status: 0, output: "")
}
let startupContext = ScanContext()
let startupReport = LoginItemsService.inspect(context: startupContext, roots: [(startup, .user)], runner: launchd, actionReason: { _ in nil })
func launch(_ label: String) -> LaunchItem? { startupReport.items.first { $0.label == label } }
expect(startupReport.items.count == 5, "Valid startup files are listed")
expect(launch("fixture.normal")?.disabled == true && launch("fixture.normal")?.disabledByLaunchd == true, "launchd's record wins over the file")
expect(launch("fixture.gone")?.disabled == false && launch("fixture.gone")?.disabledByLaunchd == false, "launchd can also say enabled against the file")
expect(launch("fixture.normal")?.runAtLoad == true && launch("fixture.normal")?.keepAlive == true, "Start conditions are read")
expect(launch("fixture.normal")?.programState == .exists, "An existing program is recognized")
expect(launch("fixture.gone")?.programState == .missing, "A missing program is flagged")
expect(launch("fixture.gone")?.owner == "Some", "The owner app comes from the program path")
expect(launch("fixture.gone")?.triggers.contains("بمواعيد") == true, "Timed start is shown")
expect(launch("fixture.owner")?.owner == "com.example.owner", "The owner can come from the file")
expect(launch("fixture.owner")?.programState == .unknown, "A relative program stays unknown")
expect(launch("com.apple.fixture")?.editable == false, "Apple services have no direct action")
expect(launch("fixture.normal")?.editable == true, "A user agent can go to review")
expect(launch("fixture.normal")?.item.recommended == false, "Nothing is selected for the user")
expect(startupReport.items.contains { $0.label == "nolabel" }, "A file without a label falls back to its name")
expect(Set(startupReport.problems.map(\.url.lastPathComponent)) == ["broken.plist", "linked.plist", "huge.plist"], "Malformed, linked and oversized files are shown, not dropped")
expect(startupContext.snapshot.issueCount == 1, "The malformed file reaches the scan report")
expect(startupReport.launchdStateKnown, "A readable launchd record is known")
let allUsers = LoginItemsService.inspect(roots: [(startup, .allUsers)], runner: launchd, actionReason: { _ in nil })
expect(allUsers.items.allSatisfy { !$0.editable }, "All-user entries have no direct action")
let daemons = LoginItemsService.inspect(roots: [(startup, .daemon)], runner: launchd, actionReason: { _ in nil })
expect(daemons.items.allSatisfy { !$0.editable }, "System services have no direct action")
let blocked = LoginItemsService.inspect(roots: [(startup, .user)], runner: launchd, actionReason: { _ in "مستثنى" })
expect(blocked.items.allSatisfy { !$0.editable && $0.blockReason != nil }, "The safety gate blocks a user agent")
let noLaunchd = LoginItemsService.inspect(roots: [(startup, .user)], runner: { _ in nil }, actionReason: { _ in nil })
expect(!noLaunchd.launchdStateKnown, "An unreadable launchd record is reported")
expect(noLaunchd.items.first { $0.label == "fixture.gone" }?.disabled == true, "Then the file's own state is used")
let excludedStartup = ScanContext(exclusions: .init(urls: [startup.appendingPathComponent("normal.plist")]))
let startupExcluded = LoginItemsService.inspect(context: excludedStartup, roots: [(startup, .user)], runner: launchd, actionReason: { _ in nil })
expect(!startupExcluded.items.contains { $0.label == "fixture.normal" }, "An excluded startup file is skipped")
let cancelledStartup = ScanContext(); cancelledStartup.cancel()
let stopped = LoginItemsService.inspect(context: cancelledStartup, roots: [(startup, .user)], runner: launchd, actionReason: { _ in nil })
expect(stopped.items.isEmpty && stopped.problems.isEmpty, "A cancelled startup scan offers nothing")
expect(LoginItemsService.parseDisabled("\"a.b\" => disabled\n\"c\" => false\nnoise\n\"d\" => maybe") == ["a.b": true, "c": false], "The launchd record parser ignores noise")

// Startup items that change after the scan, with nothing real moved
let changing = folder("changing", in: base)
plist("agent", ["Label": "fixture.changing", "Program": "/usr/bin/true"], in: changing)
let changedItem = LoginItemsService.inspect(roots: [(changing, .user)], runner: launchd, actionReason: { _ in nil }).items[0]
plist("agent", ["Label": "fixture.changing", "Program": "/usr/bin/false"], in: changing)
var startupMoves = 0
let startupMove = TrashService.moveToTrash([changedItem.item], journal: changeJournal, move: { _ in startupMoves += 1; return nil })
expect(startupMoves == 0 && startupMove.failed.count == 1, "A startup file changed after the scan is refused")

// Stopping reports what actually happened
let stillLoaded = LoginItemsService.stopBeforeTrash(url: changing, label: "x") { args in LaunchctlResult(status: 0, output: "") }
expect(stillLoaded != nil, "A service still loaded after bootout produces a warning")
let stoppedService = LoginItemsService.stopBeforeTrash(url: changing, label: "x") { args in LaunchctlResult(status: args[0] == "print" ? 113 : 0, output: "") }
expect(stoppedService == nil, "A stopped service produces no warning")
expect(LoginItemsService.stopBeforeTrash(url: changing, label: "x") { _ in nil } != nil, "An unknown result is not reported as stopped")
let stopLog = StartupStopLog(); stopLog.add("a")
expect(stopLog.drain() == ["a"] && stopLog.drain().isEmpty, "Warnings are delivered once")

// Independent review regressions: direct child identity cannot detect deeper additions.
let lateHome = chromeHome("late-personal-data")
let lateItem = run(lateHome).report.items.first { $0.name == "Cache" }!
file("Cache_Data/Cookies", in: lateItem.url, bytes: 100)
expect(lateItem.snapshot?.matches(lateItem.url) == true, "A deeper personal file leaves the reviewed cache root identity unchanged")
var lateMoves = 0
let lateResult = TrashService.moveToTrash([lateItem], journal: changeJournal, move: { _ in lateMoves += 1; return nil })
expect(lateMoves == 0 && lateResult.failed.count == 1, "Personal data added below a cache after review is refused at execution")

// Proofs survive serialization and are checked after the pre-move hook, not only by the view.
let proofHome = chromeHome("proof")
let proofItem = run(proofHome).report.items.first { $0.name == "Cache" }!
let roundTrip = try JSONDecoder().decode(CleanItem.self, from: JSONEncoder().encode(proofItem))
expect(roundTrip.browserCacheProof == proofItem.browserCacheProof && roundTrip.browserCacheProof != nil, "Cache execution evidence survives a Codable round trip")
let legacyData = try JSONSerialization.jsonObject(with: JSONEncoder().encode(proofItem)) as! [String: Any]
var legacyObject = legacyData; legacyObject.removeValue(forKey: "browserCacheProof")
let legacy = try JSONDecoder().decode(CleanItem.self, from: JSONSerialization.data(withJSONObject: legacyObject))
expect(legacy.browserCacheProof == nil, "Older item payloads remain decodable")
expect(proofItem.browserCacheProof?.refusal(for: proofItem, runningBundleIDs: { ["com.google.Chrome"] }) != nil, "The execution proof refuses a running owner without a UI check")
var runningReads = 0
expect(proofItem.browserCacheProof?.refusal(for: proofItem, runningBundleIDs: { runningReads += 1; return runningReads == 1 ? [] : ["com.google.Chrome"] }) != nil && runningReads == 2, "Browser launch during preflight is checked again after traversal")
expect(proofItem.browserCacheProof?.refusal(for: proofItem, runningBundleIDs: { [] }) == nil, "An unchanged cache with a closed owner still passes")
let injected = TrashService.moveToTrash([proofItem], before: { _ in
    let file = proofItem.url.appendingPathComponent("Cache_Data/History")
    try? Data([1]).write(to: file)
}, journal: changeJournal, move: { _ in lateMoves += 1; return nil })
expect(injected.trashed.isEmpty && injected.failed.count == 1 && lateMoves == 0, "The real execution route checks deep personal data after the pre-move hook")
let parentSelection = CleanItem(url: proofItem.url.deletingLastPathComponent(), size: proofItem.size)
let parentResult = TrashService.moveToTrash([parentSelection, proofItem], journal: changeJournal, move: { _ in lateMoves += 1; return nil })
expect(parentResult.trashed.isEmpty && lateMoves == 0, "Normalizing an overlapping parent cannot bypass cache evidence")
let detachedHome = chromeHome("detached-profile")
let detached = run(detachedHome).report.items.first { $0.name == "Cache" }!
try fm.removeItem(at: detachedHome.appendingPathComponent("\(support)/Google/Chrome/Default/Preferences"))
expect(detached.browserCacheProof?.refusal(for: detached, runningBundleIDs: { [] }) != nil, "Cache attribution is rechecked when the profile disappears")

let duplicateFox = folder("duplicate-fox", in: base)
file("\(support)/Firefox/Profiles/shared/places.sqlite", in: duplicateFox)
file("\(caches)/Firefox/Profiles/shared/cache2/entries/a", in: duplicateFox)
write("[Profile0]\nIsRelative=1\nPath=Profiles/shared\n[Profile1]\nIsRelative=1\nPath=Profiles/shared\n", "\(support)/Firefox/profiles.ini", in: duplicateFox)
let duplicateProfiles = browser(run(duplicateFox).report, "firefox").profiles
expect(duplicateProfiles.count == 1, "Repeated Firefox profile paths yield one stable UI identity")

let distinctDomains: LoginItemsService.Runner = { args in
    LaunchctlResult(status: 0, output: args.last == "system" ? "\"fixture.normal\" => false" : "\"fixture.normal\" => true")
}
let sharedAgent = LoginItemsService.inspect(roots: [(startup, .allUsers)], runner: distinctDomains, actionReason: { _ in nil })
expect(sharedAgent.items.first { $0.label == "fixture.normal" }?.disabledByLaunchd == true, "Shared LaunchAgents use the current GUI domain rather than the daemon domain")
let systemDaemon = LoginItemsService.inspect(roots: [(startup, .daemon)], runner: distinctDomains, actionReason: { _ in nil })
expect(systemDaemon.items.first { $0.label == "fixture.normal" }?.disabledByLaunchd == false, "LaunchDaemons retain the system domain")

// Browser metadata discovery is bounded before sorting or retaining profile/unknown arrays.
let metadataHome = chromeHome("metadata-limit")
for i in 0..<300 { file("\(support)/Google/Chrome/noise-\(i)", in: metadataHome, bytes: 1) }
var metadataLimits = BrowserCacheLimits(); metadataLimits.discoveryEntries = 40
let metadataResult = run(metadataHome, limits: metadataLimits)
expect(metadataResult.report.workLimitReached && metadataResult.scan.progress.inspected <= 40, "Discovery budget limits actual metadata work across browsers")
expect(browser(metadataResult.report, "chrome").status == .partial && metadataResult.report.items.isEmpty, "Exhausted discovery cannot look covered or offer unverified caches")
let orderedHome = chromeHome("ordered", profile: "Zed")
for name in ["Charlie", "Beta", "Alpha"] { file("\(support)/Google/Chrome/\(name)/Preferences", in: orderedHome, bytes: 1) }
var orderedLimits = BrowserCacheLimits(); orderedLimits.profilesPerBrowser = 2
let orderedReport = browser(run(orderedHome, limits: orderedLimits).report, "chrome")
expect(orderedReport.profiles.map(\.folder) == ["Alpha", "Beta"] && orderedReport.status == .partial, "Streaming discovery retains lexical first profiles with explicit partial coverage")
let unknownHome = folder("unknown-bounded", in: base)
for i in 0..<30 { _ = folder("\(caches)/Google/Chrome/unknown-\(String(format: "%02d", i))", in: unknownHome) }
var unknownLimits = BrowserCacheLimits(); unknownLimits.unknownFoldersListed = 3
let unknownBounded = browser(run(unknownHome, limits: unknownLimits).report, "chrome")
expect(unknownBounded.unknownFolders == ["unknown-00", "unknown-01", "unknown-02"] && unknownBounded.notes.contains { $0.contains("العدد الكلي") }, "Unknown folder output is bounded and admits omitted names")
let indexLinkHome = chromeHome("index-link")
let indexLinkRoot = indexLinkHome.appendingPathComponent("\(support)/Google/Chrome")
let indexTarget = indexLinkHome.appendingPathComponent("names.json")
try Data(#"{"profile":{"info_cache":{"Default":{"name":"Injected"}}}}"#.utf8).write(to: indexTarget)
try fm.createSymbolicLink(at: indexLinkRoot.appendingPathComponent("Local State"), withDestinationURL: indexTarget)
let indexLinked = browser(run(indexLinkHome).report, "chrome")
expect(indexLinked.status == .partial && indexLinked.profiles.first?.displayName == "Default", "Linked Chromium index is refused with honest folder-name fallback")
let excludedIndexHome = chromeHome("excluded-index")
write(#"{"profile":{"info_cache":{"Default":{"name":"Private"}}}}"#, "\(support)/Google/Chrome/Local State", in: excludedIndexHome)
let indexExcluded = browser(run(excludedIndexHome, exclusions: [excludedIndexHome.appendingPathComponent("\(support)/Google/Chrome/Local State")]).report, "chrome")
expect(indexExcluded.profiles.first?.displayName == "Default" && indexExcluded.status == .partial, "An excluded index is not read for display names")
let foxLimitsHome = folder("fox-limit", in: base)
for name in ["first", "second"] {
    file("\(support)/Firefox/Profiles/\(name)/places.sqlite", in: foxLimitsHome)
    file("\(caches)/Firefox/Profiles/\(name)/cache2/entries/a", in: foxLimitsHome)
}
write("[Profile0]\nIsRelative=1\nPath=Profiles/first\n[Profile1]\nIsRelative=1\nPath=Profiles/second\n", "\(support)/Firefox/profiles.ini", in: foxLimitsHome)
var oneFox = BrowserCacheLimits(); oneFox.profilesPerBrowser = 1
let cappedFox = browser(run(foxLimitsHome, limits: oneFox).report, "firefox")
expect(cappedFox.profiles.count == 1 && cappedFox.notes.contains { $0.contains("حد الملفات") }, "Firefox profile truncation is explicit instead of silently discarding sections")
let nulFoxHome = folder("fox-nul", in: base)
file("\(support)/Firefox/Profiles/first/places.sqlite", in: nulFoxHome)
file("\(caches)/Firefox/Profiles/first/cache2/entries/a", in: nulFoxHome)
write("[Profile0]\nIsRelative=1\nPath=Profiles/first\0ignored\n", "\(support)/Firefox/profiles.ini", in: nulFoxHome)
expect(run(nulFoxHome).report.items.isEmpty, "NUL-bearing Firefox paths cannot be truncated by filesystem calls")
let noisyFox = folder("fox-noise", in: base)
write(String(repeating: "unused=value\n", count: 1000), "\(support)/Firefox/profiles.ini", in: noisyFox)
var parserBudget = BrowserCacheLimits(); parserBudget.discoveryEntries = 30
let noisyResult = run(noisyFox, limits: parserBudget)
expect(noisyResult.report.workLimitReached && noisyResult.scan.progress.inspected <= 30 && noisyResult.report.items.isEmpty, "Large irrelevant indexes obey parsing and cancellation work budgets")
var negativeLimits = BrowserCacheLimits(); negativeLimits.profilesPerBrowser = -1; negativeLimits.unknownFoldersListed = -1
expect(run(normalHome, limits: negativeLimits).report.items.isEmpty, "Nonpositive output caps cannot crash prefix or allocate without bounds")

let lockLinksHome = chromeHome("runtime-links")
for name in ["SingletonLock", "SingletonCookie", "SingletonSocket", "RunningChromeVersion"] {
    try fm.createSymbolicLink(at: lockLinksHome.appendingPathComponent("\(support)/Google/Chrome/\(name)"), withDestinationURL: URL(fileURLWithPath: "/nonexistent/runtime"))
}
expect(browser(run(lockLinksHome).report, "chrome").status == .covered, "Unrelated Chromium runtime links do not falsely imply incomplete profile coverage")
let unreadableProfileHome = chromeHome("unreadable-profile")
let privateProfile = folder("\(support)/Google/Chrome/Profile Hidden", in: unreadableProfileHome)
try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: privateProfile.path)
let unreadableProfile = browser(run(unreadableProfileHome).report, "chrome")
try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: privateProfile.path)
expect(unreadableProfile.status == .partial && !unreadableProfile.notes.isEmpty, "An unreadable candidate profile cannot silently look fully covered")

let tooManyLinksHome = chromeHome("many-links")
for n in 0..<70 {
    try fm.createSymbolicLink(at: tooManyLinksHome.appendingPathComponent("\(support)/Google/Chrome/link-\(n)"), withDestinationURL: URL(fileURLWithPath: "/nonexistent/runtime"))
}
let tooManyLinks = browser(run(tooManyLinksHome).report, "chrome")
expect(tooManyLinks.status == .partial && tooManyLinks.notes.contains { $0.contains("خارج حد التحقق") }, "Truncating linked-name attribution is explicit rather than silently complete")

// Integration: reaching a hard-link table cap must not recount known identities or guess unknown ones.
let cappedLinkHome = chromeHome("capped-hardlinks")
let cappedLinkCache = cappedLinkHome.appendingPathComponent("\(caches)/Google/Chrome/Default/Code Cache")
let cappedLinkFile = cappedLinkCache.appendingPathComponent("js/a")
let singleAllocated = FS.size(of: cappedLinkFile)
try fm.linkItem(at: cappedLinkFile, to: cappedLinkCache.appendingPathComponent("js/b"))
var oneTracked = BrowserCacheLimits(); oneTracked.trackedHardLinks = 1
let exactlyTracked = location(run(cappedLinkHome, limits: oneTracked).report, "chrome", "Code Cache")!
expect(exactlyTracked.state == .ready && exactlyTracked.size == singleAllocated, "A known hard link still deduplicates when the tracking table is exactly full")
var noneTracked = BrowserCacheLimits(); noneTracked.trackedHardLinks = 0
let untracked = location(run(cappedLinkHome, limits: noneTracked).report, "chrome", "Code Cache")!
expect(untracked.state == .partial && untracked.item == nil && untracked.size == 0, "Untracked hard-link bytes are withheld instead of counted repeatedly")
file("js/c", in: cappedLinkCache, bytes: 8192)
try fm.linkItem(at: cappedLinkCache.appendingPathComponent("js/c"), to: cappedLinkCache.appendingPathComponent("js/d"))
let mixedLinks = location(run(cappedLinkHome, limits: oneTracked).report, "chrome", "Code Cache")!
expect(mixedLinks.state == .partial && mixedLinks.size == singleAllocated && mixedLinks.item == nil, "An unknown hard-link identity keeps partial size to the tracked unique bytes")

print("\(checks) checks, \(failures) failures")
try? fm.removeItem(at: base)
exit(failures == 0 ? 0 : 1)
