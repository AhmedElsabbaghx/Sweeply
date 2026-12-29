// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

struct AppInfo: Identifiable, Hashable, Sendable {
    var id: String { url.path }
    let url: URL
    let name: String
    let bundleID: String
    let version: String
    var size: Int64
    var snapshot: FileSnapshot? = nil
    var infoSnapshot: FileSnapshot? = nil
    /// From Spotlight. Nil when macOS has no record, which is not the same as never opened.
    var lastUsed: Date? = nil

    /// Not opened for six months, by macOS's own record.
    func isUnused(now: Date = Date()) -> Bool { lastUsed.map { now.timeIntervalSince($0) >= 182 * 86_400 } ?? false }

    var icon: NSImage { NSWorkspace.shared.icon(forFile: url.path) }
    var isRunning: Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID }
    }
}

enum AppUninstaller {
    struct Place {
        let dir: String
        let label: String
        let matchName: Bool
    }
    static let leftoverPlaces: [Place] = [
        .init(dir: "Application Support", label: AppLanguage.text("بيانات التطبيق", "App data"), matchName: true),
        .init(dir: "Caches", label: AppLanguage.text("كاش", "Cache"), matchName: true),
        .init(dir: "Preferences", label: AppLanguage.text("إعدادات", "Preferences"), matchName: false),
        .init(dir: "Preferences/ByHost", label: AppLanguage.text("إعدادات الجهاز", "Machine preferences"), matchName: false),
        .init(dir: "Containers", label: AppLanguage.text("حاوية التطبيق", "App container"), matchName: false),
        .init(dir: "Saved Application State", label: AppLanguage.text("حالة النوافذ", "Saved window state"), matchName: false),
        .init(dir: "Logs", label: AppLanguage.text("سجلات", "Logs"), matchName: true),
        .init(dir: "HTTPStorages", label: AppLanguage.text("بيانات ويب", "Web data"), matchName: false),
        .init(dir: "WebKit", label: AppLanguage.text("بيانات ويب", "Web data"), matchName: false),
        .init(dir: "Cookies", label: AppLanguage.text("بيانات تصفح", "Browsing data"), matchName: false),
    ]
    // Shared group containers/scripts and launch agents are deliberately not inferred from names.
    static func listApps(context: ScanContext = ScanContext(), roots: [URL] = ApplicationInventory.defaultRoots) -> [AppInfo] {
        context.describeScope(AppLanguage.text("التطبيقات في مجلدات البحث عن التطبيقات وحجم الحزم المتاحة.", "Apps within the application search folders and sizes of available bundles."), paths: roots)
        let inventory = ApplicationInventory.read(roots: roots, context: context)
        var result: [AppInfo] = []
        for app in inventory.apps {
            guard !context.isCancelled else { break }
            guard app.canRemove, !app.bundleID.lowercased().hasPrefix("com.apple."), !context.exclusions.blocksAction(app.url),
                  SafetyGuard.canTrash(app.url) else { continue }
            context.setPhase(AppLanguage.text("بحسب حجم ", "Measuring ") + app.name)
            let size = FS.size(of: app.url, context: context)
            guard !context.isCancelled, app.snapshot.matches(app.url), app.infoSnapshot.matches(app.url.appendingPathComponent("Contents/Info.plist")) else { continue }
            result.append(.init(url: app.url, name: app.name, bundleID: app.bundleID, version: app.version,
                                size: size, snapshot: app.snapshot, infoSnapshot: app.infoSnapshot, lastUsed: lastUsed(app.url)))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func lastUsed(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(nil, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    static func match(_ filename: String, app: InstalledApplication, place: Place, ignoreCase: Bool = false) -> UninstallProof.Match? {
        // Preserve case: case-sensitive volumes may contain distinct names differing only by case.
        let id = ignoreCase ? app.bundleID.lowercased() : app.bundleID
        let filename = ignoreCase ? filename.lowercased() : filename
        let name = ignoreCase ? app.name.lowercased() : app.name
        switch place.dir {
        case "Preferences":
            return filename == id + ".plist" ? .bundleIdentifier : nil
        case "Preferences/ByHost":
            let prefix = id + "."
            guard filename.hasPrefix(prefix), filename.hasSuffix(".plist") else { return nil }
            let suffix = String(filename.dropFirst(prefix.count).dropLast(6))
            return UUID(uuidString: suffix) != nil ? .bundleIdentifier : nil
        case "Saved Application State": return filename == id + ".savedState" ? .bundleIdentifier : nil
        case "Cookies": return filename == id + ".binarycookies" ? .bundleIdentifier : nil
        default:
            if filename == id { return .bundleIdentifier }
            if place.matchName, app.name.count >= 3, filename == name { return .displayName }
            return nil
        }
    }

    static func conflict(owner: InstalledApplication, filename: String, place: Place, inventory: ApplicationInventory) -> Bool {
        let others = inventory.apps.filter { $0.url.standardizedFileURL.path != owner.url.standardizedFileURL.path }
        // A display name can itself be another app's bundle ID (and vice versa).
        // Apply all supported ownership patterns to every other known app, conservatively folded.
        return others.contains { other in
            other.bundleID.caseInsensitiveCompare(owner.bundleID) == .orderedSame
                || match(filename, app: other, place: place, ignoreCase: true) != nil
        }
    }

    static func leftovers(for app: AppInfo, context: ScanContext = ScanContext(),
                          library: URL = FS.library, applicationRoots: [URL] = ApplicationInventory.defaultRoots) -> [CleanItem] {
        reviewLeftovers(for: app, context: context, library: library, applicationRoots: applicationRoots).items
    }

    enum OwnershipCoverage: Sendable { case complete, limited, leftoversWithheld }

    static func reviewLeftovers(for app: AppInfo, context: ScanContext, library: URL,
                                applicationRoots: [URL]) -> (items: [CleanItem], coverage: OwnershipCoverage?) {
        guard !context.isCancelled, !context.exclusions.blocksAction(app.url), SafetyGuard.canTrash(app.url) else { return ([], nil) }
        let owner: InstalledApplication
        do {
            guard let current = try ApplicationInventory.metadata(app.url), current.bundleID == app.bundleID,
                  app.snapshot.map({ $0 == current.snapshot }) ?? true,
                  app.infoSnapshot.map({ $0 == current.infoSnapshot }) ?? true else {
                context.record(app.url, error: CocoaError(.fileReadCorruptFile)); return ([], nil)
            }
            owner = current
        } catch { context.record(app.url, error: error); return ([], nil) }
        func proof(_ place: String, _ match: UninstallProof.Match) -> UninstallProof {
            .init(ownerURL: owner.url, ownerBundleID: owner.bundleID, ownerSnapshot: owner.snapshot,
                  infoSnapshot: owner.infoSnapshot, applicationRoots: applicationRoots, library: library, place: place, match: match)
        }
        var items = [CleanItem(url: owner.url, size: app.size, modified: FS.modified(owner.url),
            detail: AppLanguage.text("التطبيق نفسه — الحاويات المشتركة وخدمات بدء التشغيل مش ضمن الاقتراحات", "The app itself. Shared containers and startup services are excluded."), snapshot: owner.snapshot,
            uninstallProof: proof("", .appBundle))]
        let inventory = ApplicationInventory.read(roots: applicationRoots, context: context)
        guard inventory.ownershipKnown, inventory.apps.contains(where: { $0.url.standardizedFileURL.path == owner.url.standardizedFileURL.path && $0.bundleID == owner.bundleID }) else {
            items[0].detail = AppLanguage.text("التطبيق نفسه — حصر مالكي البيانات غير مكتمل، فالبواقي مش متاحة للإزالة في الفحص ده. ", "The app itself. Data-owner inventory is incomplete, so leftovers are unavailable to remove in this scan. ") + inventory.coverageSummary
            return (items, .leftoversWithheld)
        }
        for place in leftoverPlaces {
            guard !context.isCancelled else { break }
            context.setPhase(AppLanguage.text("براجع ", "Reviewing ") + place.label)
            for url in FS.children(library.appendingPathComponent(place.dir), context: context, optional: true) {
                guard !context.isCancelled else { break }
                context.visit()
                guard let kind = match(url.lastPathComponent, app: owner, place: place),
                      !conflict(owner: owner, filename: url.lastPathComponent, place: place, inventory: inventory),
                      !context.exclusions.blocksAction(url), SafetyGuard.canTrash(url),
                      let identity = try? FileSnapshot.read(url), !identity.isSymbolicLink else { continue }
                let before = context.snapshot.issueCount
                let size = FS.size(of: url, context: context)
                guard !context.isCancelled, identity.matches(url) else { continue }
                let evidence = kind == .displayName ? AppLanguage.text("تطابق اسم فقط — تأكد بنفسك من الملكية", "Name match only. Verify ownership independently.") : AppLanguage.text("تطابق معرّف التطبيق — راجع احتياجك للبيانات", "App identifier match. Review whether you need this data.")
                let partial = (context.snapshot.issueCount > before ? AppLanguage.text(" — الحجم جزئي", " — partial size") : "")
                    + (inventory.complete ? "" : AppLanguage.text(" — فيه مجلدات عميقة لتطبيقات تانية ما اتقراتش، فتأكد قبل النقل", " — deep folders for other apps were unreadable. Review before moving."))
                items.append(CleanItem(url: url, size: size, modified: FS.modified(url),
                    detail: place.label + " — " + evidence + partial, recommended: false, snapshot: identity,
                    uninstallProof: proof(place.dir, kind)))
            }
        }
        return (items, inventory.complete ? .complete : .limited)
    }
}
