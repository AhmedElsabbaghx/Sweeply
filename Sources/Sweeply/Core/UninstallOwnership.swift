import Foundation

struct InstalledApplication: Sendable {
    let url: URL
    let name: String
    let bundleID: String
    let version: String
    let snapshot: FileSnapshot
    let infoSnapshot: FileSnapshot
}

struct ApplicationInventory: Sendable {
    let apps: [InstalledApplication]
    let complete: Bool

    static var defaultRoots: [URL] { [URL(fileURLWithPath: "/Applications"), FS.home.appendingPathComponent("Applications")] }

    /// Metadata only, including Apple apps: they can still own data.
    /// Excluded locations stay unread; their presence makes ownership coverage incomplete.
    /// Does not size every app or follow directory symlinks.
    static func read(roots: [URL], context: ScanContext) -> Self {
        let before = context.snapshot.issueCount
        var result: [InstalledApplication] = []
        var seen = Set<String>()
        var excludedLocations = false
        func children(_ directory: URL) -> [URL] {
            guard !context.isCancelled else { return [] }
            if context.exclusions.excludes(directory) { excludedLocations = true; return [] }
            do {
                let identity = try FileSnapshot.read(directory)
                guard identity.isDirectory, !identity.isSymbolicLink else { throw CocoaError(.fileReadUnsupportedScheme) }
                return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            }
            catch { context.record(directory, error: error, optional: true); return [] }
        }
        func inspect(_ url: URL) {
            guard !context.isCancelled, seen.insert(url.standardizedFileURL.path).inserted else { return }
            if context.exclusions.excludes(url) { excludedLocations = true; return }
            do {
                if let app = try metadata(url) { result.append(app) } else { excludedLocations = true }
            } catch { context.record(url, error: error) }
        }
        for root in roots {
            guard !context.isCancelled else { break }
            context.setPhase("براجع ملكية بيانات التطبيقات")
            for url in children(root) {
                guard !context.isCancelled else { break }
                context.visit()
                if context.exclusions.excludes(url) { excludedLocations = true; continue }
                let identity: FileSnapshot
                do { identity = try FileSnapshot.read(url) }
                catch { context.record(url, error: error); continue }
                if identity.isSymbolicLink { excludedLocations = true; continue }
                if url.pathExtension.lowercased() == "app" { inspect(url) }
                else if identity.isDirectory {
                    for inner in children(url) where inner.pathExtension.lowercased() == "app" {
                        guard !context.isCancelled else { break }
                        context.visit(); inspect(inner)
                    }
                }
            }
        }
        return .init(apps: result, complete: !context.isCancelled && !excludedLocations && context.snapshot.issueCount == before)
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
        guard inventory.complete, inventory.apps.contains(where: { $0.url.standardizedFileURL.path == ownerURL.standardizedFileURL.path && $0.bundleID == ownerBundleID }) else { return "مقدرناش نراجع كل التطبيقات في نطاق الملكية؛ النقل اتوقف لحماية البيانات." }
        return AppUninstaller.conflict(owner: owner, filename: item.url.lastPathComponent, place: rule, inventory: inventory)
            ? "فيه تطبيق تاني ممكن يستخدم نفس البيانات؛ النقل اتوقف لحمايتها." : nil
    }
}
