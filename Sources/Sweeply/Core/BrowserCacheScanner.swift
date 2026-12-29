// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Darwin

/// One browser's known layout. Only the exact folder names listed here can ever be offered;
/// there is no prefix matching, and everything else in a profile is left alone.
struct BrowserDefinition: Sendable, Hashable, Identifiable {
    enum Layout: Sendable, Hashable {
        /// Profiles under Application Support, with their caches mirrored under Library/Caches.
        case chromium(relativeRoot: String)
        case firefox
        /// No per-profile separation on disk that we can attribute.
        case safari
        /// Recognized, but its layout is not supported, so it stays unknown rather than looking clean.
        case unsupported
    }
    let id: String
    let name: String
    let bundleID: String
    let layout: Layout

    static let catalog: [BrowserDefinition] = [
        .init(id: "safari", name: "Safari", bundleID: "com.apple.Safari", layout: .safari),
        .init(id: "chrome", name: "Google Chrome", bundleID: "com.google.Chrome", layout: .chromium(relativeRoot: "Google/Chrome")),
        .init(id: "edge", name: "Microsoft Edge", bundleID: "com.microsoft.edgemac", layout: .chromium(relativeRoot: "Microsoft Edge")),
        .init(id: "brave", name: "Brave", bundleID: "com.brave.Browser", layout: .chromium(relativeRoot: "BraveSoftware/Brave-Browser")),
        .init(id: "vivaldi", name: "Vivaldi", bundleID: "com.vivaldi.Vivaldi", layout: .chromium(relativeRoot: "Vivaldi")),
        .init(id: "arc", name: "Arc", bundleID: "company.thebrowser.Browser", layout: .chromium(relativeRoot: "Arc/User Data")),
        .init(id: "dia", name: "Dia", bundleID: "company.thebrowser.dia", layout: .chromium(relativeRoot: "Dia/User Data")),
        .init(id: "firefox", name: "Firefox", bundleID: "org.mozilla.firefox", layout: .firefox),
        .init(id: "opera", name: "Opera", bundleID: "com.operasoftware.Opera", layout: .unsupported),
    ]
}

enum BrowserCacheRules {
    static let chromiumCaches = ["Cache", "Code Cache"]
    static let chromiumSupportCaches = ["GPUCache", "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache"]
    static let firefoxCaches = ["cache2", "startupCache"]
    static let safariCaches = ["WebKitCache", "fsCachedData"]

    /// Personal data names. Finding one inside a cache folder means the layout is not what we expect,
    /// so that folder is refused whole; at a profile's top level they are only reported as kept.
    static let protectedNames: Set<String> = [
        "cookies", "cookies-journal", "cookies.sqlite", "login data", "login data-journal", "logins.json", "key4.db",
        "history", "history-journal", "places.sqlite", "bookmarks", "bookmarks.plist", "web data", "web data-journal",
        "sessions", "session storage", "local storage", "indexeddb", "preferences", "secure preferences",
        "sessionstore.jsonlz4", "sessionstore-backups", "extensions", "formhistory.sqlite", "favicons", "top sites",
    ]

    static func isProtected(_ name: String) -> Bool { protectedNames.contains(name.lowercased()) }
}

struct BrowserCacheLimits: Sendable {
    var visitedEntries = 3_000_000
    var profilesPerBrowser = 64
    var discoveryEntries = 20_000
    var trackedHardLinks = 200_000
    var profileIndexBytes = 8 * 1024 * 1024
    var unknownFoldersListed = 20
}

struct BrowserCacheLocation: Identifiable, Sendable {
    enum State: Sendable, Equatable {
        case ready, empty, partial, missing, unreadable, excluded, symbolicLink, unexpected, changed, refused(String), notMeasured

        var title: String {
            switch self {
            case .ready: AppLanguage.text("جاهز للمراجعة", "Ready to review")
            case .empty: AppLanguage.text("فاضي", "Empty")
            case .partial: AppLanguage.text("قياس جزئي", "Partial measurement")
            case .missing: AppLanguage.text("مش موجود", "Missing")
            case .unreadable: AppLanguage.text("مقدرناش نقراه", "Unreadable")
            case .excluded: AppLanguage.text("مستثنى", "Excluded")
            case .symbolicLink: AppLanguage.text("رابط رمزي", "Symbolic link")
            case .unexpected: AppLanguage.text("محتوى غير متوقع", "Unexpected contents")
            case .changed: AppLanguage.text("اتغيّر أثناء الفحص", "Changed during scan")
            case .refused(let reason): reason
            case .notMeasured: AppLanguage.text("ماتقاسش", "Unmeasured")
            }
        }
    }

    let browserID: String
    let profileID: String
    let name: String
    let url: URL
    let state: State
    /// Measured on-disk size. Browsers rebuild caches, so this is not a promise of lasting free space.
    let size: Int64
    /// Present only when the whole folder was measured and may go to review.
    let item: CleanItem?

    /// The same folder name in another browser or profile must never share an identity.
    var id: String { browserID + "|" + profileID + "|" + url.path }
}

struct BrowserProfile: Identifiable, Sendable {
    let browserID: String
    let folder: String
    let displayName: String
    let keptPersonalData: [String]
    let locations: [BrowserCacheLocation]
    var id: String { browserID + "|" + folder }
}

struct BrowserCoverage: Identifiable, Sendable {
    enum Status: Sendable, Equatable { case covered, partial, notFound, unsupported }
    let browser: BrowserDefinition
    let installed: Bool
    let wasRunning: Bool
    let status: Status
    let profiles: [BrowserProfile]
    /// Cache folders that match no known profile. Reported, never offered.
    let unknownFolders: [String]
    let notes: [String]
    var id: String { browser.id }
    var locations: [BrowserCacheLocation] { profiles.flatMap(\.locations) }
}

struct BrowserCacheReport: Sendable {
    var browsers: [BrowserCoverage] = []
    var workLimitReached = false
    var items: [CleanItem] { browsers.flatMap { $0.locations.compactMap(\.item) } }
}

struct BrowserEnvironment: Sendable {
    var home: URL
    var isInstalled: @Sendable (String) -> Bool
    var runningBundleIDs: @Sendable () -> Set<String>
    var actionReason: @Sendable (URL) -> String?

    static var live: BrowserEnvironment {
        BrowserEnvironment(home: FS.home,
            isInstalled: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil },
            runningBundleIDs: { Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)) },
            actionReason: { SafetyGuard.reason($0) })
    }
}

/// Carried with the selected item, including permission retries and normalized parent selections.
/// Recheck the actual allowlisted folder, not only its root's timestamps: deeper content can change
/// without changing that root. This is a bounded preflight, not an atomic filesystem transaction.
struct BrowserCacheProof: Codable, Hashable, Sendable {
    let browserID: String
    let home: URL

    func refusal(for item: CleanItem, runningBundleIDs: () -> Set<String> = {
        Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }) -> String? {
        guard let browser = BrowserDefinition.catalog.first(where: { $0.id == browserID }) else {
            return AppLanguage.text("تعريف المتصفح مش مدعوم؛ افحصه تاني.", "Unsupported browser definition. Scan again.")
        }
        func runningReason() -> String? {
            runningBundleIDs().contains(browser.bundleID) ? browser.name + AppLanguage.text(" شغال دلوقتي؛ اقفله وافحص الكاش تاني.", " is running. Quit it and scan cache again.") : nil
        }
        if let reason = runningReason() { return reason }
        let environment = BrowserEnvironment(home: home, isInstalled: { _ in false },
            runningBundleIDs: { [] }, actionReason: { _ in nil })
        let report = BrowserCacheScanner.scan(context: ScanContext(exclusions: .current), environment: environment,
                                             catalog: [browser], onlyLocation: item.url)
        guard let current = report.items.first(where: { $0.url == item.url }),
              current.snapshot == item.snapshot, item.snapshot?.matches(item.url) == true else {
            return AppLanguage.text("محتوى الكاش أو ملفه الشخصي اتغير أو مقدرناش نتحقق منه بالكامل؛ افحصه تاني.", "Cache contents or its profile changed or could not be fully verified. Scan again.")
        }
        return runningReason()
    }
}

enum BrowserCacheScanner {
    static func scan(context: ScanContext = ScanContext(), environment: BrowserEnvironment = .live,
                     catalog: [BrowserDefinition] = BrowserDefinition.catalog,
                     limits: BrowserCacheLimits = .init(), onlyLocation: URL? = nil) -> BrowserCacheReport {
        context.describeScope(AppLanguage.text("مجلدات الكاش المعروفة للمتصفحات المدعومة وملفاتها الشخصية.", "Known cache folders for supported browsers and their profiles."), paths: onlyLocation.map { [$0] } ?? [])
        let walk = Walk(environment: environment, context: context, limits: limits, onlyLocation: onlyLocation)
        let running = environment.runningBundleIDs()
        var report = BrowserCacheReport()
        for browser in catalog {
            guard !context.isCancelled else { break }
            context.setPhase(AppLanguage.text("براجع ", "Reviewing ") + browser.name)
            report.browsers.append(walk.inspect(browser, running: running.contains(browser.bundleID)))
        }
        report.workLimitReached = walk.overBudget
        return report
    }

    /// Reads names and sizes only. No cache or profile file is opened except the two profile indexes.
    private final class Walk {
        let environment: BrowserEnvironment
        let context: ScanContext
        let limits: BrowserCacheLimits
        let onlyLocation: URL?
        private var visited = 0
        let discovery: BrowserFileIO.Budget
        var overBudget: Bool { visited >= limits.visitedEntries || discovery.limitReached }
        private var caches: String { "Library/Caches" }
        private var support: String { "Library/Application Support" }

        init(environment: BrowserEnvironment, context: ScanContext, limits: BrowserCacheLimits, onlyLocation: URL?) {
            self.environment = environment
            self.context = context
            var bounded = limits
            bounded.profilesPerBrowser = min(64, max(0, limits.profilesPerBrowser))
            bounded.unknownFoldersListed = min(20, max(0, limits.unknownFoldersListed))
            bounded.visitedEntries = min(3_000_000, max(0, limits.visitedEntries))
            bounded.trackedHardLinks = min(200_000, max(0, limits.trackedHardLinks))
            bounded.profileIndexBytes = min(8 * 1024 * 1024, max(0, limits.profileIndexBytes))
            self.limits = bounded
            self.discovery = BrowserFileIO.Budget(limits.discoveryEntries)
            self.onlyLocation = onlyLocation
        }

        func inspect(_ browser: BrowserDefinition, running: Bool) -> BrowserCoverage {
            let installed = environment.isInstalled(browser.bundleID)
            var profiles: [BrowserProfile] = []
            var unknown: [String] = []
            var notes: [String] = []
            var dataFound = false
            switch browser.layout {
            case .unsupported:
                return BrowserCoverage(browser: browser, installed: installed, wasRunning: running,
                                       status: installed ? .unsupported : .notFound, profiles: [], unknownFolders: [],
                                       notes: installed ? [AppLanguage.text("مساراته مش مدعومة، فكاشه مش معروف ومش معناه إنه نضيف.", "Locations are unsupported. Cache is unknown and not considered clean.")] : [])
            case .chromium(let root):
                dataFound = inspectChromium(browser, root: root, profiles: &profiles, unknown: &unknown, notes: &notes)
            case .firefox:
                dataFound = inspectFirefox(browser, profiles: &profiles, unknown: &unknown, notes: &notes)
            case .safari:
                dataFound = inspectSafari(browser, profiles: &profiles, notes: &notes)
            }
            let locations = profiles.flatMap(\.locations)
            // Finding nothing where we look says nothing about where else this version may keep its cache.
            if !profiles.isEmpty, locations.allSatisfy({ $0.state == .missing }) {
                notes.append(AppLanguage.text("مفيش كاش في المسارات المدعومة، وممكن النسخة دي بتخزنه في مكان تاني.", "No cache found in supported locations. This browser version may store it elsewhere."))
            }
            let troubled = locations.contains { location in
                switch location.state {
                case .ready, .empty, .missing: false
                default: true
                }
            }
            let status: BrowserCoverage.Status
            if !dataFound && !installed && notes.isEmpty { status = .notFound }
            else if !notes.isEmpty || troubled || !unknown.isEmpty || !dataFound || profiles.isEmpty { status = .partial }
            else { status = .covered }
            return BrowserCoverage(browser: browser, installed: installed, wasRunning: running, status: status,
                                   profiles: profiles, unknownFolders: unknown, notes: notes)
        }

        // MARK: Chromium

        private func inspectChromium(_ browser: BrowserDefinition, root: String, profiles: inout [BrowserProfile],
                                     unknown: inout [String], notes: inout [String]) -> Bool {
            let rootPath = support + "/" + root
            let cacheRoot = caches + "/" + root
            let rootKind = pathKind(rootPath)
            let cacheKind = pathKind(cacheRoot)
            noteAccess(rootKind, browser: browser, label: AppLanguage.text("بيانات", "Data"), notes: &notes)
            noteAccess(cacheKind, browser: browser, label: AppLanguage.text("كاش", "Cache"), notes: &notes)
            guard rootKind == .directory else {
                // Without the profile folders, a cache folder cannot be attributed to anyone.
                if cacheKind == .directory {
                    unknown = unknownFolders(in: cacheRoot, known: [], notes: &notes)
                }
                return cacheKind == .directory
            }
            let rootURL = url(rootPath)
            var selected = BrowserFileIO.Names(limit: limits.profilesPerBrowser)
            var profileCount = 0
            var discoveryNotes: [String] = []
            var linked = BrowserFileIO.Names(limit: limits.profilesPerBrowser)
            var linkedCount = 0
            let discoveryFailure = enumerate(rootURL, notes: &notes) { child in
                if child.isSymbolicLink { linkedCount += 1; linked.insert(child.name); return }
                guard child.isDirectory else { return }
                let preferences = kind(child.url.appendingPathComponent("Preferences"))
                guard preferences == .file else {
                    if preferences == .unreadable || preferences == .symbolicLink {
                        appendNote(AppLanguage.text("بيانات ملف شخصي مش متاحة أو فيها رابط رمزي: ", "Profile data unavailable or contains a symbolic link: ") + child.name, to: &discoveryNotes)
                    }
                    return
                }
                profileCount += 1
                selected.insert(child.name)
            }
            for note in discoveryNotes { appendNote(note, to: &notes) }
            if linkedCount > linked.values.count {
                appendNote(AppLanguage.text("فيه روابط بيانات إضافية خارج حد التحقق؛ نسبتها لملفات شخصية مش معروفة.", "Additional data links exceed the verification limit. Their profile associations are unknown."), to: &notes)
            }
            // A limit keeps verified discovered names, but unstable/unreadable enumeration cannot establish attribution.
            let folders = discoveryFailure == nil || discoveryFailure == .limit ? selected.values : []
            if profileCount > limits.profilesPerBrowser {
                appendNote(AppLanguage.text("بنعرض \(folders.count) ملف شخصي من اللي قدرنا نراجعه؛ فيه ملفات زيادة خارج العرض.", "Showing \(folders.count) reviewed profiles. Additional profiles are outside this view."), to: &notes)
            }
            let names = chromiumDisplayNames(rootURL, folders: folders + linked.values, notes: &notes)
            for name in linked.values where names[name] != nil {
                appendNote(AppLanguage.text("الملف الشخصي \(name) رابط رمزي، فمش بنتابعه.", "Profile \(name) is a symbolic link and is not followed."), to: &notes)
            }
            for folder in folders {
                guard !context.isCancelled else { break }
                var locations: [BrowserCacheLocation] = []
                for name in BrowserCacheRules.chromiumCaches {
                    locations.append(location(browser, profile: folder, name: name, relative: cacheRoot + "/" + folder + "/" + name))
                }
                for name in BrowserCacheRules.chromiumSupportCaches {
                    locations.append(location(browser, profile: folder, name: name, relative: rootPath + "/" + folder + "/" + name))
                }
                profiles.append(BrowserProfile(browserID: browser.id, folder: folder, displayName: names[folder] ?? folder,
                                               keptPersonalData: keptNames(rootURL.appendingPathComponent(folder), notes: &notes), locations: locations))
            }
            if cacheKind == .directory { unknown = unknownFolders(in: cacheRoot, known: Set(folders), notes: &notes) }
            return true
        }

        private func chromiumDisplayNames(_ root: URL, folders: [String], notes: inout [String]) -> [String: String] {
            guard let data = boundedIndex(root.appendingPathComponent("Local State"), notes: &notes) else { return [:] }
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                notes.append(AppLanguage.text("ملف أسماء الملفات الشخصية تالف، فبنعرض أسماء الفولدرات.", "Profile-name index is corrupt. Folder names are shown instead."))
                return [:]
            }
            let cache = (object["profile"] as? [String: Any])?["info_cache"] as? [String: Any] ?? [:]
            var names: [String: String] = [:]
            for folder in folders {
                guard !context.isCancelled else { break }
                if let name = (cache[folder] as? [String: Any])?["name"] as? String, !name.isEmpty {
                    names[folder] = String(name.prefix(512))
                    if name.count > 512 { appendNote(AppLanguage.text("اسم ملف شخصي طويل جدًا؛ الاسم المعروض مختصر.", "Profile name is too long. Display name is truncated."), to: &notes) }
                }
            }
            return names
        }

        // MARK: Firefox

        private func inspectFirefox(_ browser: BrowserDefinition, profiles: inout [BrowserProfile],
                                    unknown: inout [String], notes: inout [String]) -> Bool {
            let rootPath = support + "/Firefox"
            let cacheRoot = caches + "/Firefox/Profiles"
            let rootKind = pathKind(rootPath)
            let cacheKind = pathKind(cacheRoot)
            noteAccess(rootKind, browser: browser, label: AppLanguage.text("بيانات", "Data"), notes: &notes)
            noteAccess(cacheKind, browser: browser, label: AppLanguage.text("كاش", "Cache"), notes: &notes)
            guard rootKind == .directory else {
                if cacheKind == .directory { unknown = unknownFolders(in: cacheRoot, known: [], notes: &notes) }
                return cacheKind == .directory
            }
            let rootURL = url(rootPath)
            guard let data = boundedIndex(rootURL.appendingPathComponent("profiles.ini"), notes: &notes) else {
                notes.append(AppLanguage.text("ملف profiles.ini مش متاح، فمش بنخمّن الملفات الشخصية.", "profiles.ini unavailable. Profiles are not guessed."))
                if cacheKind == .directory { unknown = unknownFolders(in: cacheRoot, known: [], notes: &notes) }
                return true
            }
            guard let text = String(data: data, encoding: .utf8) else {
                notes.append(AppLanguage.text("ملف profiles.ini تالف، فمش بنخمّن الملفات الشخصية.", "profiles.ini corrupt. Profiles are not guessed."))
                if cacheKind == .directory { unknown = unknownFolders(in: cacheRoot, known: [], notes: &notes) }
                return true
            }
            var known = Set<String>()
            for entry in parseFirefoxProfiles(text, notes: &notes) {
                guard !context.isCancelled else { break }
                let profileRoot = rootPath + "/Profiles/" + entry.folder
                guard pathKind(profileRoot) == .directory else {
                    notes.append(AppLanguage.text("الملف الشخصي \(entry.folder) مذكور بس فولدره مش متاح.", "Profile \(entry.folder) is listed but its folder is unavailable."))
                    continue
                }
                known.insert(entry.folder)
                let locations = BrowserCacheRules.firefoxCaches.map {
                    location(browser, profile: entry.folder, name: $0, relative: cacheRoot + "/" + entry.folder + "/" + $0)
                }
                profiles.append(BrowserProfile(browserID: browser.id, folder: entry.folder, displayName: entry.name,
                                               keptPersonalData: keptNames(url(profileRoot), notes: &notes), locations: locations))
            }
            if cacheKind == .directory { unknown = unknownFolders(in: cacheRoot, known: known, notes: &notes) }
            return true
        }

        /// Only relative paths directly under Profiles/ are accepted, so a crafted file cannot aim elsewhere.
        private func parseFirefoxProfiles(_ text: String, notes: inout [String]) -> [(folder: String, name: String)] {
            var parseNotes: [String] = []
            defer { for note in parseNotes { appendNote(note, to: &notes) } }
            var out: [(folder: String, name: String)] = []
            var current: [String: String]?
            var seen = Set<String>()
            func commit() -> Bool {
                guard let section = current, let path = section["Path"] else { return true }
                guard path.utf8.count <= 1024, !path.utf8.contains(0) else {
                    appendNote(AppLanguage.text("مسار ملف شخصي غير صالح أو أطول من الحد، فمش بنتابعه.", "Profile path is invalid or too long. It is not followed."), to: &parseNotes)
                    return true
                }
                let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
                guard section["IsRelative"] == "1", parts.count == 2, parts[0] == "Profiles",
                      !parts[1].isEmpty, parts[1] != ".", parts[1] != ".." else {
                    appendNote(AppLanguage.text("ملف شخصي خارج المسار المعتاد ومش مدعوم: ", "External profile path is unsupported: ") + String(path.prefix(512)), to: &parseNotes)
                    return true
                }
                guard !seen.contains(parts[1]) else {
                    appendNote(AppLanguage.text("ملف شخصي مكرر في الفهرس؛ بنعرضه مرة واحدة: ", "Duplicate profile entry shown once: ") + parts[1], to: &parseNotes)
                    return true
                }
                guard out.count < limits.profilesPerBrowser else {
                    appendNote(AppLanguage.text("وصلنا لحد الملفات الشخصية؛ الملفات الباقية ماتراجعتش.", "Profile limit reached. Remaining profiles were not reviewed."), to: &parseNotes)
                    return false
                }
                seen.insert(parts[1])
                out.append((parts[1], String((section["Name"] ?? parts[1]).prefix(512))))
                return true
            }
            // enumerateLines avoids materializing a line/section array for a crafted large index.
            var stopped = false
            text.enumerateLines { raw, stop in
                guard self.discovery.consume(context: self.context) else {
                    stopped = true; stop = true; return
                }
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("[") {
                    if !commit() { stopped = true; stop = true; return }
                    current = line.lowercased().hasPrefix("[profile") ? [:] : nil
                } else if current != nil, let split = line.firstIndex(of: "=") {
                    let key = String(line[..<split])
                    if ["Path", "Name", "IsRelative"].contains(key) {
                        current?[key] = String(line[line.index(after: split)...])
                    }
                }
            }
            if !stopped { _ = commit() }
            if discovery.limitReached { appendNote(AppLanguage.text("وصلنا لحد قراءة فهرس الملفات الشخصية؛ الباقي مش معروف.", "Profile-index reading limit reached. The remainder is unknown."), to: &parseNotes) }
            return out
        }

        // MARK: Safari

        private func inspectSafari(_ browser: BrowserDefinition, profiles: inout [BrowserProfile], notes: inout [String]) -> Bool {
            let roots = [caches + "/com.apple.Safari", "Library/Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari"]
            var locations: [BrowserCacheLocation] = []
            var found = false
            for root in roots {
                let rootKind = pathKind(root)
                noteAccess(rootKind, browser: browser, label: AppLanguage.text("كاش", "Cache"), notes: &notes)
                guard rootKind == .directory else { continue }
                found = true
                for name in BrowserCacheRules.safariCaches {
                    locations.append(location(browser, profile: "shared", name: name, relative: root + "/" + name))
                }
            }
            guard found else { return false }
            notes.append(AppLanguage.text("متصفح Safari مش بيفصل الكاش لكل ملف شخصي في المسارات دي، فالعرض مجمّع.", "Safari does not separate profiles' caches in these locations. Cache is shown together."))
            profiles.append(BrowserProfile(browserID: browser.id, folder: "shared", displayName: AppLanguage.text("كل ملفات Safari", "All Safari profiles"),
                                           keptPersonalData: [], locations: locations))
            return true
        }

        // MARK: Locations

        private func location(_ browser: BrowserDefinition, profile: String, name: String, relative: String) -> BrowserCacheLocation {
            let target = url(relative)
            func result(_ state: BrowserCacheLocation.State, size: Int64 = 0, item: CleanItem? = nil) -> BrowserCacheLocation {
                BrowserCacheLocation(browserID: browser.id, profileID: profile, name: name, url: target, state: state, size: size, item: item)
            }
            if let onlyLocation, target != onlyLocation { return result(.notMeasured) }
            guard !context.isCancelled, !overBudget else { return result(.notMeasured) }
            switch pathKind(relative) {
            case .missing: return result(.missing)
            case .symbolicLink: return result(.symbolicLink)
            case .unreadable: return result(.unreadable)
            case .file, .other: return result(.unexpected)
            case .directory: break
            }
            if context.exclusions.excludes(target) { return result(.excluded) }
            // Taken before measuring, so any later replacement fails identity at the move.
            guard let snapshot = try? FileSnapshot.read(target) else { return result(.unreadable) }
            context.setPhase(AppLanguage.text("بحسب ", "Measuring ") + browser.name + " — " + AppLanguage.isolated(name))
            let measure = measure(target)
            if context.isCancelled || measure.stopped { return result(.notMeasured, size: measure.size) }
            if measure.protectedName { return result(.unexpected, size: measure.size) }
            if context.exclusions.blocksAction(target) { return result(.excluded, size: measure.size) }
            if !measure.complete { return result(.partial, size: measure.size) }
            guard snapshot.matches(target) else { return result(.changed, size: measure.size) }
            if measure.size == 0 { return result(.empty) }
            if let reason = environment.actionReason(target) { return result(.refused(reason), size: measure.size) }
            let detail = browser.name + " — " + profile + " — " + name
            return result(.ready, size: measure.size, item: CleanItem(url: target, size: measure.size, modified: FS.modified(target),
                                                                      detail: detail, recommended: false, snapshot: snapshot,
                                                                      browserCacheProof: .init(browserID: browser.id, home: environment.home)))
        }

        private struct Measure { var size: Int64 = 0; var complete = true; var protectedName = false; var stopped = false }

        private func measure(_ root: URL) -> Measure {
            var out = Measure()
            var paths: [UnsafeMutablePointer<CChar>?] = [strdup(root.path), nil]
            defer { free(paths[0]) }
            guard let stream = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR, nil) else {
                context.record(root, error: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO))
                out.complete = false
                return out
            }
            defer { fts_close(stream) }
            let filter = SpaceExclusionFilter(policy: context.exclusions, root: root)
            var device: dev_t?
            var links = Set<UInt64>()
            while let entry = fts_read(stream) {
                if context.isCancelled || overBudget { out.stopped = true; break }
                let info = Int32(entry.pointee.fts_info)
                if info == FTS_DP { continue }
                let path = String(cString: entry.pointee.fts_path)
                if entry.pointee.fts_level > 0, filter.excludes(path) {
                    if info == FTS_D { fts_set(stream, entry, FTS_SKIP) }
                    continue
                }
                visited += 1
                context.visit()
                if entry.pointee.fts_level > 0, BrowserCacheRules.isProtected(String(cString: fts_name(entry))) {
                    out.protectedName = true
                }
                switch info {
                case FTS_DNR, FTS_ERR, FTS_NS:
                    let code = entry.pointee.fts_errno
                    // A file that vanished mid-walk is a normal cache event; a read failure is not.
                    context.record(URL(fileURLWithPath: path), error: POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO), optional: code == ENOENT)
                    if code != ENOENT { out.complete = false }
                case FTS_D:
                    let dev = entry.pointee.fts_statp.pointee.st_dev
                    if let device, device != dev { fts_set(stream, entry, FTS_SKIP); out.complete = false }
                    else { device = dev }
                case FTS_F:
                    let stat = entry.pointee.fts_statp.pointee
                    if stat.st_nlink > 1 {
                        let inode = UInt64(stat.st_ino)
                        if links.contains(inode) { continue }
                        // Do not count an untracked identity as unique after the table fills.
                        guard links.count < limits.trackedHardLinks else { out.complete = false; continue }
                        links.insert(inode)
                    }
                    out.size &+= Int64(stat.st_blocks) &* 512
                default:
                    break
                }
            }
            return out
        }

        private func fts_name(_ entry: UnsafeMutablePointer<FTSENT>) -> UnsafePointer<CChar> {
            UnsafeRawPointer(entry).advanced(by: MemoryLayout<FTSENT>.offset(of: \FTSENT.fts_name)!).assumingMemoryBound(to: CChar.self)
        }

        // MARK: Paths

        private enum Kind: Equatable { case missing, directory, file, symbolicLink, unreadable, other }

        private func url(_ relative: String) -> URL { environment.home.appendingPathComponent(relative) }

        private func kind(_ url: URL) -> Kind {
            var value = stat()
            guard lstat(url.path, &value) == 0 else { return errno == ENOENT || errno == ENOTDIR ? .missing : .unreadable }
            switch value.st_mode & S_IFMT {
            case S_IFDIR:
                // Being listed and being reachable are different; TCC only refuses when the folder is opened.
                guard let stream = opendir(url.path) else { return errno == ENOENT ? .missing : .unreadable }
                closedir(stream)
                return .directory
            case S_IFREG: return .file
            case S_IFLNK: return .symbolicLink
            default: return .other
            }
        }

        /// Checks every level below home, so a linked parent can never lead a location elsewhere.
        private func pathKind(_ relative: String) -> Kind {
            var current = environment.home
            for part in relative.split(separator: "/").map(String.init) {
                current.appendPathComponent(part)
                let found = kind(current)
                if found != .directory { return found }
            }
            return .directory
        }

        private func noteAccess(_ kind: Kind, browser: BrowserDefinition, label: String, notes: inout [String]) {
            let note: String
            switch kind {
            case .unreadable: note = AppLanguage.text("مقدرناش نقرا مسار ال\(label)؛ غالبًا محتاج إذن Full Disk Access، فالنتيجة مش معروفة.", "Could not read the \(label) path. Full Disk Access may be needed. Its contents remain unknown.")
            case .symbolicLink: note = AppLanguage.text("مسار ال\(label) رابط رمزي، فمش بنتابعه.", "The \(label) path is a symbolic link and is not followed.")
            case .file, .other: note = AppLanguage.text("مسار ال\(label) مش فولدر زي المتوقع.", "The \(label) path is not the expected folder.")
            case .missing, .directory: return
            }
            // Safari has two roots with the same message, and the view keys notes by their text.
            if !notes.contains(note) { notes.append(note) }
        }

        private func appendNote(_ text: String, to notes: inout [String]) {
            guard !notes.contains(text) else { return }
            if notes.count < 31 { notes.append(text) }
            else if !notes.contains(AppLanguage.text("فيه ملاحظات إضافية خارج حد العرض.", "Additional notes exceed the display limit.")) { notes.append(AppLanguage.text("فيه ملاحظات إضافية خارج حد العرض.", "Additional notes exceed the display limit.")) }
        }

        @discardableResult
        private func enumerate(_ root: URL, notes: inout [String], visit: (BrowserFileIO.Entry) -> Void) -> BrowserFileIO.Failure? {
            let observed = BrowserFileIO.enumerate(root, home: environment.home, budget: discovery, context: context, visit: visit)
            let failure = observed == .missing ? BrowserFileIO.Failure.changed : observed
            if let failure { report(failure, at: root, notes: &notes) }
            return failure
        }

        private func keptNames(_ profile: URL, notes: inout [String]) -> [String] {
            var names = BrowserFileIO.Names(limit: BrowserCacheRules.protectedNames.count)
            var count = 0
            let failure = enumerate(profile, notes: &notes) { child in
                if BrowserCacheRules.isProtected(child.name) { count += 1; names.insert(child.name) }
            }
            if count > names.values.count { appendNote(AppLanguage.text("قائمة أسماء البيانات المحفوظة مختصرة، وكل البيانات دي تفضل خارج النقل.", "The preserved-data name list is shortened. All such data stays excluded from moves."), to: &notes) }
            return failure == nil || failure == .limit ? names.values : []
        }

        private func unknownFolders(in relative: String, known: Set<String>, notes: inout [String]) -> [String] {
            var selected = BrowserFileIO.Names(limit: limits.unknownFoldersListed)
            var count = 0
            let failure = enumerate(url(relative), notes: &notes) { child in
                if child.isDirectory && !known.contains(child.name) { count += 1; selected.insert(child.name) }
            }
            if count > selected.values.count { appendNote(AppLanguage.text("فيه فولدرات إضافية غير منسوبة خارج حد العرض؛ العدد الكلي مش معروض.", "Additional unattributed folders exceed the display limit. The total count is not shown."), to: &notes) }
            return failure == nil || failure == .limit ? selected.values : []
        }

        private func report(_ failure: BrowserFileIO.Failure, at file: URL, notes: inout [String]) {
            let text: String
            switch failure {
            case .missing: return // Optional index/root absence is normal.
            case .cancelled: return
            case .excluded: text = AppLanguage.text("مسار بيانات مستثنى، فمش بنقراه: ", "Excluded data path, not read: ")
            case .limit: text = AppLanguage.text("وصلنا لحد قراءة البيانات؛ الباقي مش معروف: ", "Data-reading limit reached. The remainder is unknown: ")
            case .changed: text = AppLanguage.text("بيانات اتغيرت أثناء القراءة، فالقراءة دي مش معتمدة: ", "Data changed during reading. This reading is invalid: ")
            case .unsafePath: text = AppLanguage.text("مسار بيانات غير آمن أو فيه رابط رمزي، فمش بنتابعه: ", "Unsafe data path or symbolic link, not followed: ")
            case .invalidType: text = AppLanguage.text("الفهرس مش ملف عادي، فمش بنقراه: ", "Index is not a regular file and is not read: ")
            case .io(let code):
                text = AppLanguage.text("مقدرناش نقرا بيانات المسار: ", "Could not read path data: ")
                context.record(file, error: POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO))
            }
            appendNote(text + file.lastPathComponent, to: &notes)
            if failure == .changed || failure == .limit {
                context.record(file, error: CocoaError(.fileReadUnknown))
            }
        }

        private func boundedIndex(_ file: URL, notes: inout [String]) -> Data? {
            guard !context.isCancelled else { return nil }
            guard !discovery.limitReached else { report(.limit, at: file, notes: &notes); return nil }
            switch BrowserFileIO.readIndex(file, home: environment.home, maxBytes: limits.profileIndexBytes, context: context) {
            case .success(let data): return data
            case .failure(let failure): report(failure, at: file, notes: &notes); return nil
            }
        }
    }
}
