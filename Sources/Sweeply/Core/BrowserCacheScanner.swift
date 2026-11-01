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
    var trackedHardLinks = 200_000
    var profileIndexBytes = 8 * 1024 * 1024
    var unknownFoldersListed = 20
}

struct BrowserCacheLocation: Identifiable, Sendable {
    enum State: Sendable, Equatable {
        case ready, empty, partial, missing, unreadable, excluded, symbolicLink, unexpected, changed, refused(String), notMeasured

        var title: String {
            switch self {
            case .ready: "جاهز للمراجعة"
            case .empty: "فاضي"
            case .partial: "قياس جزئي"
            case .missing: "مش موجود"
            case .unreadable: "مقدرناش نقراه"
            case .excluded: "مستثنى"
            case .symbolicLink: "رابط رمزي"
            case .unexpected: "محتوى غير متوقع"
            case .changed: "اتغيّر أثناء الفحص"
            case .refused(let reason): reason
            case .notMeasured: "ماتقاسش"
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
            return "تعريف المتصفح مش مدعوم؛ افحصه تاني."
        }
        func runningReason() -> String? {
            runningBundleIDs().contains(browser.bundleID) ? browser.name + " شغال دلوقتي؛ اقفله وافحص الكاش تاني." : nil
        }
        if let reason = runningReason() { return reason }
        let environment = BrowserEnvironment(home: home, isInstalled: { _ in false },
            runningBundleIDs: { [] }, actionReason: { _ in nil })
        let report = BrowserCacheScanner.scan(context: ScanContext(exclusions: .current), environment: environment,
                                             catalog: [browser], onlyLocation: item.url)
        guard let current = report.items.first(where: { $0.url == item.url }),
              current.snapshot == item.snapshot, item.snapshot?.matches(item.url) == true else {
            return "محتوى الكاش أو ملفه الشخصي اتغير أو مقدرناش نتحقق منه بالكامل؛ افحصه تاني."
        }
        return runningReason()
    }
}

enum BrowserCacheScanner {
    static func scan(context: ScanContext = ScanContext(), environment: BrowserEnvironment = .live,
                     catalog: [BrowserDefinition] = BrowserDefinition.catalog,
                     limits: BrowserCacheLimits = .init(), onlyLocation: URL? = nil) -> BrowserCacheReport {
        let walk = Walk(environment: environment, context: context, limits: limits, onlyLocation: onlyLocation)
        let running = environment.runningBundleIDs()
        var report = BrowserCacheReport()
        for browser in catalog {
            guard !context.isCancelled else { break }
            context.setPhase("براجع " + browser.name)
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
        var overBudget: Bool { visited >= limits.visitedEntries }
        private var caches: String { "Library/Caches" }
        private var support: String { "Library/Application Support" }

        init(environment: BrowserEnvironment, context: ScanContext, limits: BrowserCacheLimits, onlyLocation: URL?) {
            self.environment = environment
            self.context = context
            self.limits = limits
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
                                       notes: installed ? ["مساراته مش مدعومة، فكاشه مش معروف ومش معناه إنه نضيف."] : [])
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
                notes.append("مفيش كاش في المسارات المدعومة، وممكن النسخة دي بتخزنه في مكان تاني.")
            }
            let troubled = locations.contains { location in
                switch location.state {
                case .ready, .empty, .missing: false
                default: true
                }
            }
            let status: BrowserCoverage.Status
            if !dataFound && !installed && notes.isEmpty { status = .notFound }
            else if !notes.isEmpty || troubled || !unknown.isEmpty || !dataFound { status = .partial }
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
            noteAccess(rootKind, browser: browser, label: "بيانات", notes: &notes)
            noteAccess(cacheKind, browser: browser, label: "كاش", notes: &notes)
            guard rootKind == .directory else {
                // Without the profile folders, a cache folder cannot be attributed to anyone.
                if cacheKind == .directory {
                    unknown = unknownFolders(in: cacheRoot, known: [])
                }
                return cacheKind == .directory
            }
            let rootURL = url(rootPath)
            let names = chromiumDisplayNames(rootURL, notes: &notes)
            var folders: [String] = []
            for child in FS.children(rootURL, context: context).sorted(by: { $0.path < $1.path }) {
                let name = child.lastPathComponent
                guard kind(child) == .directory, kind(child.appendingPathComponent("Preferences")) == .file else {
                    if kind(child) == .symbolicLink, names[name] != nil {
                        notes.append("الملف الشخصي \(name) رابط رمزي، فمش بنتابعه.")
                    }
                    continue
                }
                folders.append(name)
            }
            if folders.count > limits.profilesPerBrowser {
                notes.append("بنعرض أول \(limits.profilesPerBrowser) ملف شخصي من \(folders.count).")
                folders = Array(folders.prefix(limits.profilesPerBrowser))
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
                                               keptPersonalData: keptNames(rootURL.appendingPathComponent(folder)), locations: locations))
            }
            if cacheKind == .directory { unknown = unknownFolders(in: cacheRoot, known: Set(folders)) }
            return true
        }

        private func chromiumDisplayNames(_ root: URL, notes: inout [String]) -> [String: String] {
            guard let data = boundedIndex(root.appendingPathComponent("Local State"), notes: &notes) else { return [:] }
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                notes.append("ملف أسماء الملفات الشخصية تالف، فبنعرض أسماء الفولدرات.")
                return [:]
            }
            let cache = (object["profile"] as? [String: Any])?["info_cache"] as? [String: Any] ?? [:]
            var names: [String: String] = [:]
            for (folder, value) in cache {
                if let name = (value as? [String: Any])?["name"] as? String, !name.isEmpty { names[folder] = name }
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
            noteAccess(rootKind, browser: browser, label: "بيانات", notes: &notes)
            noteAccess(cacheKind, browser: browser, label: "كاش", notes: &notes)
            guard rootKind == .directory else {
                if cacheKind == .directory { unknown = unknownFolders(in: cacheRoot, known: []) }
                return cacheKind == .directory
            }
            let rootURL = url(rootPath)
            guard let data = boundedIndex(rootURL.appendingPathComponent("profiles.ini"), notes: &notes) else {
                notes.append("ملف profiles.ini مش متاح، فمش بنخمّن الملفات الشخصية.")
                if cacheKind == .directory { unknown = unknownFolders(in: cacheRoot, known: []) }
                return true
            }
            guard let text = String(data: data, encoding: .utf8) else {
                notes.append("ملف profiles.ini تالف، فمش بنخمّن الملفات الشخصية.")
                if cacheKind == .directory { unknown = unknownFolders(in: cacheRoot, known: []) }
                return true
            }
            var known = Set<String>()
            for entry in parseFirefoxProfiles(text, notes: &notes).prefix(limits.profilesPerBrowser) {
                guard !context.isCancelled else { break }
                let profileRoot = rootPath + "/Profiles/" + entry.folder
                guard pathKind(profileRoot) == .directory else {
                    notes.append("الملف الشخصي \(entry.folder) مذكور بس فولدره مش متاح.")
                    continue
                }
                known.insert(entry.folder)
                let locations = BrowserCacheRules.firefoxCaches.map {
                    location(browser, profile: entry.folder, name: $0, relative: cacheRoot + "/" + entry.folder + "/" + $0)
                }
                profiles.append(BrowserProfile(browserID: browser.id, folder: entry.folder, displayName: entry.name,
                                               keptPersonalData: keptNames(url(profileRoot)), locations: locations))
            }
            if cacheKind == .directory { unknown = unknownFolders(in: cacheRoot, known: known) }
            return true
        }

        /// Only relative paths directly under Profiles/ are accepted, so a crafted file cannot aim elsewhere.
        private func parseFirefoxProfiles(_ text: String, notes: inout [String]) -> [(folder: String, name: String)] {
            var out: [(folder: String, name: String)] = []
            var sections: [[String: String]] = []
            var current: [String: String]?
            for raw in text.split(whereSeparator: \.isNewline) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("[") {
                    if let current { sections.append(current) }
                    current = line.lowercased().hasPrefix("[profile") ? [:] : nil
                } else if current != nil, let split = line.firstIndex(of: "=") {
                    current?[String(line[..<split])] = String(line[line.index(after: split)...])
                }
            }
            if let current { sections.append(current) }
            var seen = Set<String>()
            for section in sections {
                guard let path = section["Path"] else { continue }
                let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
                guard section["IsRelative"] == "1", parts.count == 2, parts[0] == "Profiles",
                      !parts[1].isEmpty, parts[1] != ".", parts[1] != ".." else {
                    notes.append("ملف شخصي خارج المسار المعتاد ومش مدعوم: \(path)")
                    continue
                }
                guard seen.insert(parts[1]).inserted else {
                    notes.append("ملف شخصي مكرر في الفهرس؛ بنعرضه مرة واحدة: " + parts[1])
                    continue
                }
                out.append((parts[1], section["Name"] ?? parts[1]))
            }
            return out
        }

        // MARK: Safari

        private func inspectSafari(_ browser: BrowserDefinition, profiles: inout [BrowserProfile], notes: inout [String]) -> Bool {
            let roots = [caches + "/com.apple.Safari", "Library/Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari"]
            var locations: [BrowserCacheLocation] = []
            var found = false
            for root in roots {
                let rootKind = pathKind(root)
                noteAccess(rootKind, browser: browser, label: "كاش", notes: &notes)
                guard rootKind == .directory else { continue }
                found = true
                for name in BrowserCacheRules.safariCaches {
                    locations.append(location(browser, profile: "shared", name: name, relative: root + "/" + name))
                }
            }
            guard found else { return false }
            notes.append("متصفح Safari مش بيفصل الكاش لكل ملف شخصي في المسارات دي، فالعرض مجمّع.")
            profiles.append(BrowserProfile(browserID: browser.id, folder: "shared", displayName: "كل ملفات Safari",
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
            context.setPhase("بحسب " + browser.name + " — " + name)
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
                        if links.count >= limits.trackedHardLinks { out.complete = false }
                        else if !links.insert(UInt64(stat.st_ino)).inserted { continue }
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
            case .unreadable: note = "مقدرناش نقرا مسار ال\(label)؛ غالبًا محتاج إذن Full Disk Access، فالنتيجة مش معروفة."
            case .symbolicLink: note = "مسار ال\(label) رابط رمزي، فمش بنتابعه."
            case .file, .other: note = "مسار ال\(label) مش فولدر زي المتوقع."
            case .missing, .directory: return
            }
            // Safari has two roots with the same message, and the view keys notes by their text.
            if !notes.contains(note) { notes.append(note) }
        }

        private func keptNames(_ profile: URL) -> [String] {
            FS.children(profile, context: context).map(\.lastPathComponent)
                .filter(BrowserCacheRules.isProtected).sorted()
        }

        private func unknownFolders(in relative: String, known: Set<String>) -> [String] {
            FS.children(url(relative), context: context).filter { kind($0) == .directory && !known.contains($0.lastPathComponent) }
                .map(\.lastPathComponent).sorted().prefix(limits.unknownFoldersListed).map { $0 }
        }

        /// Absent is normal. Too large, linked or unreadable is said out loud.
        private func boundedIndex(_ file: URL, notes: inout [String]) -> Data? {
            var value = stat()
            guard lstat(file.path, &value) == 0 else { return nil }
            guard value.st_mode & S_IFMT == S_IFREG, value.st_size <= limits.profileIndexBytes else {
                notes.append("تجاهلنا \(file.lastPathComponent) لأنه مش ملف عادي أو أكبر من الحد.")
                return nil
            }
            do { return try Data(contentsOf: file) }
            catch { context.record(file, error: error); return nil }
        }
    }
}
