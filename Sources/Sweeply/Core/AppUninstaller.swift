import AppKit

struct AppInfo: Identifiable, Hashable, Sendable {
    var id: String { url.path }
    let url: URL
    let name: String
    let bundleID: String
    let version: String
    var size: Int64

    var icon: NSImage { NSWorkspace.shared.icon(forFile: url.path) }
    var isRunning: Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID }
    }
}

enum AppUninstaller {
    /// Third-party apps in /Applications and ~/Applications (one folder deep). Apple apps are skipped.
    static func listApps(context: ScanContext = ScanContext()) -> [AppInfo] {
        let roots = [URL(fileURLWithPath: "/Applications"), FS.home.appendingPathComponent("Applications")]
        var apps: [AppInfo] = []
        for root in roots {
            guard !context.isCancelled else { break }
            context.setPhase("بجمع التطبيقات")
            for url in FS.children(root, context: context, optional: true) {
                guard !context.isCancelled else { break }
                context.visit()
                if url.pathExtension == "app" {
                    if let app = info(url, context: context) { apps.append(app) }
                } else {
                    guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                    for inner in FS.children(url, context: context, optional: true) where inner.pathExtension == "app" {
                        if let app = info(inner, context: context) { apps.append(app) }
                    }
                }
            }
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func info(_ url: URL, context: ScanContext) -> AppInfo? {
        guard !context.isCancelled, !context.exclusions.blocksAction(url), let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
              !id.hasPrefix("com.apple."), SafetyGuard.canTrash(url) else { return nil }
        let version = bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        return AppInfo(url: url, name: url.deletingPathExtension().lastPathComponent,
                       bundleID: id, version: version, size: FS.size(of: url, context: context))
    }

    static let leftoverPlaces: [(dir: String, label: String, matchName: Bool)] = [
        ("Application Support", "بيانات التطبيق", true),
        ("Caches", "كاش", true),
        ("Preferences", "إعدادات", false),
        ("Preferences/ByHost", "إعدادات", false),
        ("Containers", "Container", false),
        ("Group Containers", "Group Container", false),
        ("Saved Application State", "حالة النوافذ", false),
        ("Logs", "سجلات", true),
        ("HTTPStorages", "بيانات ويب", false),
        ("WebKit", "بيانات ويب", false),
        ("Cookies", "Cookies", false),
        ("LaunchAgents", "Launch Agent", false),
        ("Application Scripts", "سكريبتات", false),
    ]

    /// The app bundle plus files it left in ~/Library, matched by bundle ID (or exact app name in a few places).
    static func leftovers(for app: AppInfo, context: ScanContext = ScanContext()) -> [CleanItem] {
        guard !context.isCancelled, !context.exclusions.blocksAction(app.url) else { return [] }
        var items = [CleanItem(url: app.url, size: app.size, modified: FS.modified(app.url), detail: "التطبيق نفسه")]
        let id = app.bundleID.lowercased()
        let name = app.name.lowercased()
        guard id.count >= 5 else { return items }

        for place in leftoverPlaces {
            guard !context.isCancelled else { break }
            context.setPhase("براجع " + place.label)
            for url in FS.children(FS.library.appendingPathComponent(place.dir), context: context, optional: true) {
                guard !context.isCancelled else { break }
                context.visit()
                let n = url.lastPathComponent.lowercased()
                let matches = n == id || n.hasPrefix(id + ".") || n.hasSuffix("." + id)
                    || (place.matchName && name.count >= 3 && n == name)
                guard matches, !context.exclusions.blocksAction(url), SafetyGuard.canTrash(url) else { continue }
                items.append(CleanItem(url: url, size: FS.size(of: url, context: context), modified: FS.modified(url), detail: place.label,
                                       recommended: ["Caches", "Logs", "Saved Application State"].contains(place.dir)))
            }
        }
        return items
    }
}
