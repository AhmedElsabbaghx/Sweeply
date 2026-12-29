// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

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
        var blocksOwnership = true
    }
    let apps: [InstalledApplication]
    let gapCount: Int
    let blockingGapCount: Int
    let gaps: [Gap] // Bounded samples; count retains complete coverage information.
    var complete: Bool { gapCount == 0 }
    /// Deep vendor folders can't be read fully on real Macs. Leftovers are never preselected and move to a restorable
    /// Trash, so only gaps where an installed app could really sit stop them from being offered.
    var ownershipKnown: Bool { blockingGapCount == 0 }

    var coverageSummary: String {
        let labels: [Gap.Kind: String] = [
            .excluded: AppLanguage.text("مسار مستثنى", "Excluded path"), .unreadable: AppLanguage.text("تعذرت قراءته", "Unreadable"), .invalidMetadata: AppLanguage.text("هوية تطبيق ناقصة أو غير صالحة", "Incomplete or invalid app identity"),
            .unsupportedAlias: AppLanguage.text("اختصار غير مدعوم", "Unsupported alias"), .depthLimit: AppLanguage.text("تجاوز عمق البحث", "Search depth exceeded"), .entryLimit: AppLanguage.text("تجاوز حد العناصر", "Item limit exceeded"),
            .changed: AppLanguage.text("مسار اتغير أثناء الفحص", "Path changed during scan"), .cancelled: AppLanguage.text("فحص ملغي", "Scan cancelled")
        ]
        return gaps.filter(\.blocksOwnership).prefix(3).map { (labels[$0.kind] ?? AppLanguage.text("تغطية ناقصة", "Incomplete coverage")) + ": " + $0.url.lastPathComponent }.joined(separator: AppLanguage.text("؛ ", "; "))
            + (blockingGapCount > 3 ? AppLanguage.text("؛ وأسباب أخرى", "; and other reasons") : "")
    }

    static var defaultRoots: [URL] { [URL(fileURLWithPath: "/Applications"), FS.home.appendingPathComponent("Applications")] }

    /// Bounded metadata-only inventory, including Apple apps and canonical app-alias targets.
    /// Unknown owners always leave an explicit gap, independently of ScanContext's issue deduplication.
    static func read(roots: [URL], context: ScanContext, maxDepth: Int = 6, maxEntries: Int = 100_000) -> Self {
        var result: [String: InstalledApplication] = [:]
        var gaps: [Gap] = []
        var gapCount = 0
        var blockingGapCount = 0
        var visited = 0
        var seenDirectories = Set<String>()
        var walkedDirectories = Set<String>()
        var directoryAliases: [(url: URL, identity: FileSnapshot, target: URL, targetIdentity: FileSnapshot)] = []
        var pending = roots.map { (url: $0.standardizedFileURL, depth: 0, optional: true) }
        var cursor = 0
        var entryLimitReached = false
        func gap(_ url: URL, _ kind: Gap.Kind, error: Error? = nil, issueURL: URL? = nil) {
            gapCount += 1
            let blocks = !isDeepVendorGap(url, kind)
            if blocks { blockingGapCount += 1 }
            let sample = Gap(url: url, kind: kind, blocksOwnership: blocks)
            if gaps.count < 12 { gaps.append(sample) }
            // Samples must still explain a block after many deep gaps.
            else if blocks, let deep = gaps.firstIndex(where: { !$0.blocksOwnership }) { gaps[deep] = sample }
            // Hitting the depth cap deep in a vendor folder isn't a read failure worth listing.
            if blocks || kind != .depthLimit { context.record(issueURL ?? url, error: error ?? CocoaError(.fileReadUnknown)) }
        }
        func insideRoots(_ target: URL) -> Bool {
            roots.contains { target.path.hasPrefix($0.resolvingSymlinksInPath().standardizedFileURL.path + "/") }
        }
        // Root/Vendor/Folder/item and below: apps installed there are helpers, never removal candidates.
        func isDeepVendorGap(_ url: URL, _ kind: Gap.Kind) -> Bool {
            guard [.unreadable, .invalidMetadata, .unsupportedAlias, .depthLimit].contains(kind) else { return false }
            let parts = url.standardizedFileURL.pathComponents
            return roots.contains { root in
                let base = root.standardizedFileURL.pathComponents
                return parts.count >= base.count + 3 && Array(parts.prefix(base.count)) == base
            }
        }
        func claimName(_ url: URL, identity: FileSnapshot) {
            let key = url.standardizedFileURL.path
            guard result[key] == nil else { return }
            result[key] = .init(url: url, name: url.deletingPathExtension().lastPathComponent, bundleID: "", version: "",
                                snapshot: identity, infoSnapshot: identity, canRemove: false)
        }
        func inspect(_ url: URL, removable: Bool) {
            do {
                guard var app = try metadata(url) else { gap(url, .invalidMetadata); return }
                app.canRemove = removable
                let key = app.url.standardizedFileURL.path
                // A direct occurrence can upgrade metadata discovered earlier via an alias.
                if result[key]?.canRemove != true { result[key] = app }
            } catch {
                // These have no removable identity, but they still claim their data below.
                if var app = wrappedMetadata(url) ?? identifierlessMetadata(url) {
                    app.canRemove = false
                    let key = app.url.standardizedFileURL.path
                    if result[key] == nil { result[key] = app }
                    return
                }
                // Even when the approved deep-gap rule permits other leftovers, this
                // bundle's visible name is still a known possible owner of name-matched data.
                if let identity = try? FileSnapshot.read(url), identity.isDirectory, !identity.isSymbolicLink {
                    claimName(url, identity: identity)
                }
                // Name the file that failed: a damaged bundle exists even when Contents/Info.plist does not.
                gap(url, .invalidMetadata, error: error, issueURL: url.appendingPathComponent("Contents/Info.plist"))
            }
        }
        func inspectAlias(_ url: URL, identity: FileSnapshot) {
            // Never traverse directory aliases. App aliases contribute ownership only.
            let target = url.resolvingSymlinksInPath().standardizedFileURL
            guard FileManager.default.fileExists(atPath: target.path) else {
                // A broken link leaves no identity to read: its names stay claimed, and the app itself isn't here.
                let raw = (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) ?? url.path
                let destination = URL(fileURLWithPath: raw, relativeTo: url.deletingLastPathComponent()).standardizedFileURL
                if url.pathExtension.lowercased() == "app" || destination.pathExtension.lowercased() == "app" {
                    claimName(url, identity: identity)
                    claimName(destination, identity: identity)
                } else if !insideRoots(destination) { gap(url, .unsupportedAlias) }
                return
            }
            guard url.pathExtension.lowercased() == "app" || target.pathExtension.lowercased() == "app" else {
                // A link to a file cannot hide an app. A directory merely being inside
                // the roots does not prove it was walked: app bundles and depth caps stop traversal.
                let targetSnapshot = try? FileSnapshot.read(target)
                if targetSnapshot?.isRegularFile != true {
                    if let targetSnapshot, targetSnapshot.isDirectory, insideRoots(target) {
                        directoryAliases.append((url, identity, target, targetSnapshot))
                    } else {
                        gap(url, .unsupportedAlias)
                    }
                }
                return
            }
            guard !context.exclusions.excludes(target) else { gap(url, .excluded); return }
            guard identity.matches(url) else { gap(url, .changed); return }
            guard target.path != url.standardizedFileURL.path else { gap(url, .unsupportedAlias); return }
            inspect(target, removable: false)
            if !identity.matches(url) || url.resolvingSymlinksInPath().standardizedFileURL.path != target.path { gap(url, .changed) }
        }
        func walk(_ directory: URL, depth: Int, optional: Bool = false) {
            guard !context.isCancelled else { return }
            guard !context.exclusions.excludes(directory) else { gap(directory, .excluded); return }
            context.setPhase(AppLanguage.text("براجع ملكية بيانات التطبيقات", "Reviewing app-data ownership"))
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
                        else if url.pathExtension.lowercased() == "app", child.isDirectory { inspect(url, removable: depth <= 1) }
                        else if child.isDirectory { pending.append((url, depth + 1, false)) }
                    } catch { gap(url, .unreadable, error: error) }
                }
                if !identity.matches(directory) { gap(directory, .changed) }
                else { walkedDirectories.insert(directory.standardizedFileURL.path) }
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
        for alias in directoryAliases {
            guard !context.isCancelled else { break }
            if !alias.identity.matches(alias.url) || !alias.targetIdentity.matches(alias.target)
                || alias.url.resolvingSymlinksInPath().standardizedFileURL != alias.target {
                gap(alias.url, .changed)
            } else if !walkedDirectories.contains(alias.target.path) {
                // Classify at the observed alias, so an uncovered shallow entry cannot
                // borrow the advisory status of a deep or bundled target.
                gap(alias.url, .unsupportedAlias)
            }
        }
        if context.isCancelled { gap(roots.first ?? URL(fileURLWithPath: "/"), .cancelled) }
        return .init(apps: result.values.sorted { $0.url.path < $1.url.path }, gapCount: gapCount, blockingGapCount: blockingGapCount, gaps: gaps)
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

    /// iOS apps on a Mac keep their identity in Wrapper/*.app/Info.plist behind a WrappedBundle link.
    static func wrappedMetadata(_ url: URL) -> InstalledApplication? {
        let wrapper = url.appendingPathComponent("Wrapper").standardizedFileURL.path + "/"
        let bundle = url.appendingPathComponent("WrappedBundle").resolvingSymlinksInPath().standardizedFileURL
        let infoURL = bundle.appendingPathComponent("Info.plist")
        guard bundle.path.hasPrefix(wrapper), let snapshot = try? FileSnapshot.read(url),
              let (dict, infoSnapshot) = regularPropertyList(infoURL),
              let id = dict["CFBundleIdentifier"] as? String, validIdentifier(id) else { return nil }
        return .init(url: url, name: url.deletingPathExtension().lastPathComponent, bundleID: id,
                     version: dict["CFBundleShortVersionString"] as? String ?? "", snapshot: snapshot, infoSnapshot: infoSnapshot)
    }

    /// Script applets may declare no identifier. They can only claim data by name, which an empty ID leaves to match().
    static func identifierlessMetadata(_ url: URL) -> InstalledApplication? {
        let infoURL = url.appendingPathComponent("Contents/Info.plist")
        guard let snapshot = try? FileSnapshot.read(url), !snapshot.isSymbolicLink,
              let (dict, infoSnapshot) = regularPropertyList(infoURL), dict["CFBundleIdentifier"] == nil else { return nil }
        return .init(url: url, name: url.deletingPathExtension().lastPathComponent, bundleID: "",
                     version: dict["CFBundleShortVersionString"] as? String ?? "", snapshot: snapshot, infoSnapshot: infoSnapshot)
    }

    private static func regularPropertyList(_ url: URL) -> ([String: Any], FileSnapshot)? {
        guard let snapshot = try? FileSnapshot.read(url), snapshot.isRegularFile, !snapshot.isSymbolicLink, snapshot.size <= 1_048_576,
              let data = try? Data(contentsOf: url),
              let dict = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
              snapshot.matches(url) else { return nil }
        return (dict, snapshot)
    }

    static func validIdentifier(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        return value.count <= 255 && parts.count >= 2 && parts.allSatisfy { !$0.isEmpty }
            && value.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-").contains($0) }
    }
}

struct UninstallProof: Codable, Hashable, Sendable {
    enum Match: String, Codable { case appBundle, bundleIdentifier, displayName, service }
    let ownerURL: URL
    let ownerBundleID: String
    let ownerSnapshot: FileSnapshot
    let infoSnapshot: FileSnapshot
    let applicationRoots: [URL]
    let library: URL
    var place: String
    var match: Match
    var services: [UninstallService]? = nil
    var serviceRoots: [UninstallServiceRoot]? = nil
    var serviceCoverageComplete: Bool? = nil

    func refusal(for item: CleanItem) -> String? {
        guard ownerSnapshot.matches(ownerURL), infoSnapshot.matches(ownerURL.appendingPathComponent("Contents/Info.plist")),
              let owner = try? ApplicationInventory.metadata(ownerURL), owner.bundleID == ownerBundleID else {
            return AppLanguage.text("التطبيق أو بيانات هويته اتغيرت بعد المراجعة؛ افحصه تاني.", "The app or its identity metadata changed after review. Scan again.")
        }
        if owner.bundleID.lowercased().hasPrefix("com.apple.") || AppRemovalPlan.isAppleSigned(ownerURL) {
            return AppLanguage.text("تطبيق أو مكون من Apple؛ محمي من الإزالة.", "Apple app or component. Removal is blocked.")
        }
        if match == .displayName { return AppLanguage.text("تطابق اسم الملف وحده مش دليل كافي للملكية؛ العنصر للمعلومة فقط.", "A filename match alone does not prove ownership. This item is informational only.") }
        if services != nil, let reason = UninstallServices.fresh(self) { return reason }
        if services != nil, match == .bundleIdentifier,
           let reason = UninstallPersonalData.refusal(item.url) { return reason }
        if match == .service {
            guard let service = services?.first, service.canStop, service.plist == item.url,
                  service.snapshot == item.snapshot else { return AppLanguage.text("الخدمة مش مطابقة لخطة الإزالة.", "Service does not match the removal plan.") }
            if service.requiresAdministrator { return SystemServiceCapability.exclusiveOwnerReason(self, service: service) }
            return nil
        }
        if match == .appBundle {
            return item.url.standardizedFileURL.path == ownerURL.standardizedFileURL.path ? nil : AppLanguage.text("مسار التطبيق مش مطابق لخطة الإزالة.", "App path does not match the removal plan.")
        }
        guard let rule = AppUninstaller.leftoverPlaces.first(where: { $0.dir == place }),
              item.url.deletingLastPathComponent().standardizedFileURL.path == library.appendingPathComponent(place).standardizedFileURL.path,
              AppUninstaller.match(item.url.lastPathComponent, app: owner, place: rule) == match else {
            return AppLanguage.text("ملكية العنصر مش مطابقة لخطة إزالة التطبيق.", "Item ownership does not match the app-removal plan.")
        }
        let context = ScanContext(exclusions: .current)
        let inventory = ApplicationInventory.read(roots: applicationRoots, context: context)
        guard inventory.ownershipKnown, inventory.apps.contains(where: { $0.url.standardizedFileURL.path == ownerURL.standardizedFileURL.path && $0.bundleID == ownerBundleID }) else { return AppLanguage.text("مقدرناش نراجع كل التطبيقات في نطاق الملكية؛ النقل اتوقف لحماية البيانات. ", "Could not review every app in the ownership scope. Moving is blocked to protect data. ") + inventory.coverageSummary }
        return AppUninstaller.conflict(owner: owner, filename: item.url.lastPathComponent, place: rule, inventory: inventory)
            ? AppLanguage.text("فيه تطبيق تاني ممكن يستخدم نفس البيانات؛ النقل اتوقف لحمايتها.", "Another app may use the same data. Moving is blocked to preserve it.") : nil
    }
}
