import Foundation

struct InstalledApplication: Sendable {
    let url: URL
    let name: String
    let bundleID: String
    let version: String
    let snapshot: FileSnapshot
    let infoSnapshot: FileSnapshot
    var canRemove = true // Alias-only and deeply nested apps contribute ownership, not removal candidates.
}

struct ApplicationInventory: Sendable {
    struct Gap: Sendable {
        enum Kind: String, Sendable { case excluded, unreadable, invalidMetadata, unsupportedAlias, depthLimit, entryLimit, changed, cancelled }
        let url: URL
        let kind: Kind
    }
    let apps: [InstalledApplication]
    let gapCount: Int
    let gaps: [Gap] // Bounded samples; count retains complete coverage information.
    var complete: Bool { gapCount == 0 }

    var coverageSummary: String {
        let labels: [Gap.Kind: String] = [
            .excluded: "مسار مستثنى", .unreadable: "تعذرت قراءته", .invalidMetadata: "هوية تطبيق ناقصة أو غير صالحة",
            .unsupportedAlias: "اختصار غير مدعوم", .depthLimit: "تجاوز عمق البحث", .entryLimit: "تجاوز حد العناصر",
            .changed: "مسار اتغير أثناء الفحص", .cancelled: "فحص ملغي"
        ]
        return gaps.prefix(3).map { (labels[$0.kind] ?? "تغطية ناقصة") + ": " + $0.url.lastPathComponent }.joined(separator: "؛ ")
            + (gapCount > 3 ? "؛ وأسباب أخرى" : "")
    }

    static var defaultRoots: [URL] { [URL(fileURLWithPath: "/Applications"), FS.home.appendingPathComponent("Applications")] }

    /// Bounded metadata-only inventory, including Apple apps and canonical app-alias targets.
    /// Unknown owners always leave an explicit gap, independently of ScanContext's issue deduplication.
    static func read(roots: [URL], context: ScanContext, maxDepth: Int = 6, maxEntries: Int = 20_000) -> Self {
        var result: [String: InstalledApplication] = [:]
        var gaps: [Gap] = []
        var gapCount = 0
        var visited = 0
        var seenDirectories = Set<String>()
        var pending = roots.map { (url: $0.standardizedFileURL, depth: 0, optional: true) }
        var cursor = 0
        var entryLimitReached = false
        func gap(_ url: URL, _ kind: Gap.Kind, error: Error? = nil, issueURL: URL? = nil) {
            gapCount += 1
            if gaps.count < 12 { gaps.append(.init(url: url, kind: kind)) }
            context.record(issueURL ?? url, error: error ?? CocoaError(.fileReadUnknown))
        }
        func inspect(_ url: URL, removable: Bool) {
            do {
                guard var app = try metadata(url) else { gap(url, .invalidMetadata); return }
                app.canRemove = removable
                let key = app.url.standardizedFileURL.path
                // A direct occurrence can upgrade metadata discovered earlier via an alias.
                if result[key]?.canRemove != true { result[key] = app }
            } catch {
                // Name the file that failed: wrapped iOS apps exist but have no Contents/Info.plist.
                gap(url, .invalidMetadata, error: error, issueURL: url.appendingPathComponent("Contents/Info.plist"))
            }
        }
        func inspectAlias(_ url: URL, identity: FileSnapshot) {
            // Never traverse directory aliases. App aliases contribute ownership only.
            let target = url.resolvingSymlinksInPath().standardizedFileURL
            guard url.pathExtension.lowercased() == "app" || target.pathExtension.lowercased() == "app" else { gap(url, .unsupportedAlias); return }
            guard !context.exclusions.excludes(target) else { gap(url, .excluded); return }
            guard identity.matches(url) else { gap(url, .changed); return }
            guard target.path != url.standardizedFileURL.path else { gap(url, .unsupportedAlias); return }
            inspect(target, removable: false)
            if !identity.matches(url) || url.resolvingSymlinksInPath().standardizedFileURL.path != target.path { gap(url, .changed) }
        }
        func walk(_ directory: URL, depth: Int, optional: Bool = false) {
            guard !context.isCancelled else { return }
            guard !context.exclusions.excludes(directory) else { gap(directory, .excluded); return }
            context.setPhase("براجع ملكية بيانات التطبيقات")
            do {
                let identity = try FileSnapshot.read(directory)
                guard identity.isDirectory, !identity.isSymbolicLink,
                      directory.resolvingSymlinksInPath().path == directory.standardizedFileURL.path else {
                    gap(directory, .unsupportedAlias); return
                }
                guard seenDirectories.insert(identity.identityKey).inserted else { return }
                let children = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                guard depth <= maxDepth else {
                    if !children.isEmpty { gap(directory, .depthLimit) }
                    return
                }
                for url in children {
                    guard !context.isCancelled else { break }
                    guard visited < maxEntries else { gap(directory, .entryLimit); entryLimitReached = true; break }
                    visited += 1; context.visit()
                    if context.exclusions.excludes(url) { gap(url, .excluded); continue }
                    do {
                        let child = try FileSnapshot.read(url)
                        if child.isSymbolicLink { inspectAlias(url, identity: child) }
                        else if url.pathExtension.lowercased() == "app" { inspect(url, removable: depth <= 1) }
                        else if child.isDirectory { pending.append((url, depth + 1, false)) }
                    } catch { gap(url, .unreadable, error: error) }
                }
                if !identity.matches(directory) { gap(directory, .changed) }
            } catch {
                let ns = error as NSError
                // Missing optional roots are normal; disappearing children are still gaps.
                if optional && ns.domain == NSPOSIXErrorDomain && ns.code == Int(POSIXErrorCode.ENOENT.rawValue) { return }
                gap(directory, .unreadable, error: error)
            }
        }
        // Breadth first: a large vendor resource tree must not hide unrelated root-level apps.
        while cursor < pending.count && !context.isCancelled && !entryLimitReached {
            let next = pending[cursor]; cursor += 1
            walk(next.url, depth: next.depth, optional: next.optional)
        }
        if context.isCancelled { gap(roots.first ?? URL(fileURLWithPath: "/"), .cancelled) }
        return .init(apps: result.values.sorted { $0.url.path < $1.url.path }, gapCount: gapCount, gaps: gaps)
    }

    static func metadata(_ url: URL) throws -> InstalledApplication? {
        let snapshot = try FileSnapshot.read(url)
        guard snapshot.isDirectory, !snapshot.isSymbolicLink else { return nil }
        let infoURL = url.appendingPathComponent("Contents/Info.plist")
        let infoSnapshot = try FileSnapshot.read(infoURL)
        guard infoSnapshot.isRegularFile, !infoSnapshot.isSymbolicLink, infoSnapshot.size <= 1_048_576,
              infoURL.resolvingSymlinksInPath().path == infoURL.standardizedFileURL.path else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let value = try PropertyListSerialization.propertyList(from: Data(contentsOf: infoURL), options: [], format: nil)
        guard let dict = value as? [String: Any], let id = dict["CFBundleIdentifier"] as? String,
              validIdentifier(id), snapshot.matches(url), infoSnapshot.matches(infoURL) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return .init(url: url, name: url.deletingPathExtension().lastPathComponent, bundleID: id,
                     version: dict["CFBundleShortVersionString"] as? String ?? "", snapshot: snapshot, infoSnapshot: infoSnapshot)
    }

    static func validIdentifier(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        return value.count <= 255 && parts.count >= 2 && parts.allSatisfy { !$0.isEmpty }
            && value.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-").contains($0) }
    }
}

struct UninstallProof: Codable, Hashable, Sendable {
    enum Match: String, Codable { case appBundle, bundleIdentifier, displayName }
    let ownerURL: URL
    let ownerBundleID: String
    let ownerSnapshot: FileSnapshot
    let infoSnapshot: FileSnapshot
    let applicationRoots: [URL]
    let library: URL
    let place: String
    let match: Match

    func refusal(for item: CleanItem) -> String? {
        guard ownerSnapshot.matches(ownerURL), infoSnapshot.matches(ownerURL.appendingPathComponent("Contents/Info.plist")),
              let owner = try? ApplicationInventory.metadata(ownerURL), owner.bundleID == ownerBundleID else {
            return "التطبيق أو بيانات هويته اتغيرت بعد المراجعة؛ افحصه تاني."
        }
        if match == .appBundle {
            return item.url.standardizedFileURL.path == ownerURL.standardizedFileURL.path ? nil : "مسار التطبيق مش مطابق لخطة الإزالة."
        }
        guard let rule = AppUninstaller.leftoverPlaces.first(where: { $0.dir == place }),
              item.url.deletingLastPathComponent().standardizedFileURL.path == library.appendingPathComponent(place).standardizedFileURL.path,
              AppUninstaller.match(item.url.lastPathComponent, app: owner, place: rule) == match else {
            return "ملكية العنصر مش مطابقة لخطة إزالة التطبيق."
        }
        let context = ScanContext(exclusions: .current)
        let inventory = ApplicationInventory.read(roots: applicationRoots, context: context)
        guard inventory.complete, inventory.apps.contains(where: { $0.url.standardizedFileURL.path == ownerURL.standardizedFileURL.path && $0.bundleID == ownerBundleID }) else { return "مقدرناش نراجع كل التطبيقات في نطاق الملكية؛ النقل اتوقف لحماية البيانات. " + inventory.coverageSummary }
        return AppUninstaller.conflict(owner: owner, filename: item.url.lastPathComponent, place: rule, inventory: inventory)
            ? "فيه تطبيق تاني ممكن يستخدم نفس البيانات؛ النقل اتوقف لحمايتها." : nil
    }
}
