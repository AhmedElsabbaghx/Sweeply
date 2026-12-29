// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import CryptoKit

// MARK: - System junk

enum JunkScanner {
    // Only rebuildable data. Device backups, archives and mail attachments are the user's, so they are never offered here.
    static func rules(library lib: URL) -> [(String, String, String, URL, Bool)] {
        [
            (AppLanguage.text("كاش التطبيقات", "App cache"), AppLanguage.text("نسخ مؤقتة؛ راجع تأثير إزالتها قبل الاختيار", "Temporary copies. Review the effect of removal before selecting."), "shippingbox", lib.appendingPathComponent("Caches"), true),
            (AppLanguage.text("سجلات التطبيقات", "App logs"), AppLanguage.text("سجلات بتساعد في تتبع الأخطاء", "Logs used for troubleshooting"), "doc.text.magnifyingglass", lib.appendingPathComponent("Logs"), true),
            (AppLanguage.text("ملفات بناء إكس كود", "Xcode build files"), AppLanguage.text("ملفات مؤقتة هتحتاج تتبني تاني", "Temporary files that will need rebuilding"), "hammer", lib.appendingPathComponent("Developer/Xcode/DerivedData"), true),
            (AppLanguage.text("كاش المحاكيات", "Simulator cache"), AppLanguage.text("ملفات مؤقتة للمحاكيات", "Temporary simulator files"), "ipad.and.iphone", lib.appendingPathComponent("Developer/CoreSimulator/Caches"), true),
        ]
    }

    static func scan(home: URL = FS.home, context: ScanContext = ScanContext(), environment: JunkEnvironment = .live) -> [CleanGroup] {
        let lib = home.appendingPathComponent("Library")
        let rules = rules(library: lib)
        let support = lib.appendingPathComponent("Application Support")
        context.describeScope(AppLanguage.text("كاش وسجلات التطبيقات وأدوات المطورين والذكاء الاصطناعي، وملفات التثبيت والتنزيلات الناقصة، وبواقي التطبيقات المحذوفة.", "App, developer and AI tool caches and logs, installers and unfinished downloads, and leftovers of removed apps."),
                              paths: rules.map { $0.3 } + [support] + DeveloperCaches.paths.map { home.appendingPathComponent($0) }
                                  + [home.appendingPathComponent(".cache"), home.appendingPathComponent("Downloads")])
        let collector = JunkCollector(context: context, use: environment.use())
        var groups: [CleanGroup] = []
        func add(_ title: String, _ subtitle: String, _ symbol: String, _ items: () -> [CleanItem]) {
            guard !context.isCancelled else { return }
            context.setPhase(title)
            let found = items()
            if !found.isEmpty { groups.append(CleanGroup(title: title, subtitle: subtitle, symbol: symbol, items: found)) }
        }
        for (title, subtitle, symbol, directory, recommend) in rules {
            let isCache = directory == lib.appendingPathComponent("Caches")
            add(title, subtitle, symbol) {
                FS.children(directory, context: context, optional: true).compactMap { url in
                    let name = url.lastPathComponent
                    // Logs keep being written wherever they are; only caches need their app to be closed.
                    return collector.item(url, recommended: recommend && !name.hasPrefix("com.apple."), owner: isCache ? name : nil)
                }
            }
            guard isCache else { continue }
            add(AppLanguage.text("كاش جوه بيانات التطبيقات", "Caches inside app data"),
                AppLanguage.text("نسخ مؤقتة بتحفظها التطبيقات جنب بياناتها", "Temporary copies apps keep beside their data"), "square.stack.3d.up") {
                AppDataCaches.items(support: support, collector: collector)
            }
        }
        if environment.readsContainers() {
            add(AppLanguage.text("كاش تطبيقات App Store", "Sandboxed app cache"), AppLanguage.text("نسخ مؤقتة جوه مساحة كل تطبيق", "Temporary copies inside each app's own space"), "shippingbox.and.arrow.backward") {
                ContainerCaches.items(library: lib, collector: collector)
            }
        }
        add(AppLanguage.text("ملفات أجهزة Xcode", "Xcode device files"),
            AppLanguage.text("بينسخها من الآيفون والآيباد وبيرجعها عند الحاجة", "Copied from your iPhone or iPad, and copied again when needed"), "iphone") {
            XcodeJunk.deviceSupport(library: lib, collector: collector)
        }
        add(AppLanguage.text("كاش أدوات المطورين", "Developer tool cache"), AppLanguage.text("قد يحتاج إعادة تنزيل أو بناء", "May require downloading or rebuilding"), "terminal") {
            DeveloperCaches.items(home: home, collector: collector)
        }
        add(AppLanguage.text("كاش أدوات تانية", "Other tool caches"), AppLanguage.text("ملفات بتحفظها أدوات سطر الأوامر في مجلد الكاش", "Files that command-line tools keep in the cache folder"), "wrench.and.screwdriver") {
            DeveloperCaches.others(home: home, collector: collector)
        }
        add(AppLanguage.text("مؤقتات أدوات الذكاء الاصطناعي", "AI tool temporary files"), AppLanguage.text("كاش وسجلات بس؛ المحادثات والإعدادات مش بتظهر هنا", "Caches and logs only. Chats and settings are never listed"), "sparkles") {
            AIToolJunk.items(home: home, collector: collector)
        }
        add(AppLanguage.text("موديلات ذكاء اصطناعي", "AI models"), AppLanguage.text("حجمها كبير؛ انت اللي تعرف محتاج إيه منها", "Large downloads. Only you know which ones you still need"), "brain") {
            LocalModels.items(home: home, collector: collector)
        }
        add(AppLanguage.text("ملفات التثبيت والتنزيلات", "Installers and downloads"), AppLanguage.text("ملفات تثبيت وتنزيلات وقفت قبل ما تكمل", "Installers, and downloads that stopped before finishing"), "arrow.down.app") {
            DownloadLeftovers.items(home: home, now: environment.now(), collector: collector)
        }
        add(AppLanguage.text("بواقي تطبيقات محذوفة", "Leftovers of removed apps"), AppLanguage.text("ملفات قديمة لتطبيقات مش موجودة على الجهاز", "Old files of apps that are no longer on this Mac"), "app.dashed") {
            RemovedAppLeftovers.items(library: lib, environment: environment, collector: collector)
        }
        add(AppLanguage.text("إعدادات تالفة", "Damaged settings"), AppLanguage.text("ملفات إعدادات مبقتش تتقري", "Settings files that can no longer be read"), "doc.badge.gearshape") {
            DamagedPreferences.items(library: lib, collector: collector)
        }
        return groups.map { group in var group = group; group.items.sort { $0.size > $1.size }; return group }
    }
}

// MARK: - Large & old files

enum LargeOldScanner {
    static var defaultRoots: [URL] {
        ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures"].map { FS.home.appendingPathComponent($0) }
    }

    static func scan(roots: [URL] = defaultRoots, minBytes: Int64, olderThanDays: Int?, context: ScanContext = ScanContext()) -> [CleanItem] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isPackageKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
                                      .contentModificationDateKey, .contentAccessDateKey]
        context.describeScope(AppLanguage.text("الملفات اللي تنطبق عليها شروط الحجم والعمر وقت الفحص.", "Files matching selected size and age filters when scanned."), paths: normalizedRoots(roots))
        let cutoff = olderThanDays.map { Date().addingTimeInterval(-Double($0) * 86_400) }
        var out: [CleanItem] = []
        var seen = Set<String>()
        for root in normalizedRoots(roots) {
            guard !context.isCancelled else { break }
            guard !context.exclusions.excludes(root) else { continue }
            context.setPhase(AppLanguage.text("بفحص ", "Scanning ") + root.lastPathComponent)
            do {
                let values = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values.isDirectory == true, values.isSymbolicLink != true else {
                    context.record(root, error: CocoaError(.fileReadUnsupportedScheme)); continue
                }
            } catch { context.record(root, error: error); continue }
            let issuesBefore = context.snapshot.issueCount
            guard let e = FS.fm.enumerator(at: root, includingPropertiesForKeys: keys,
                                           options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                           errorHandler: { url, error in
                                               context.record(url, error: error)
                                               return !context.isCancelled
                                           }) else {
                if context.snapshot.issueCount == issuesBefore { context.record(root, error: CocoaError(.fileReadUnknown)) }
                continue
            }
            while !context.isCancelled, let url = e.nextObject() as? URL {
                if context.exclusions.excludes(url) { e.skipDescendants(); continue }
                context.visit()
                let v: URLResourceValues
                do { v = try url.resourceValues(forKeys: Set(keys)) }
                catch { context.record(url, error: error); continue }
                let size = Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
                guard v.isRegularFile == true, v.isPackage != true, size >= minBytes,
                      seen.insert(url.standardizedFileURL.resolvingSymlinksInPath().path).inserted else { continue }
                if let cutoff {
                    let lastUsed = [v.contentAccessDate, v.contentModificationDate].compactMap { $0 }.max()
                    if let lastUsed, lastUsed > cutoff { continue }
                }
                out.append(CleanItem(url: url, size: size, modified: v.contentModificationDate,
                                     detail: url.deletingLastPathComponent().path.replacingOccurrences(of: FS.home.path, with: "~"),
                                     recommended: false))
            }
        }
        return out.sorted { $0.size > $1.size }
    }
}

// MARK: - Duplicates

enum DuplicateFinder {
    static func configuration(roots: [URL]) -> String {
        String(decoding: (try? JSONEncoder().encode(roots.map { $0.standardizedFileURL.path }.sorted())) ?? Data(), as: UTF8.self)
    }
    static var defaultRoots: [URL] {
        ["Desktop", "Documents", "Downloads"].map { FS.home.appendingPathComponent($0) }
    }

    /// Groups identical files: same size → same first 64 KB → same full SHA-256.
    /// In each group the oldest copy is kept unselected.
    static func scan(roots: [URL], minBytes: Int64 = 100_000, context: ScanContext = ScanContext()) -> [CleanGroup] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isPackageKey, .fileSizeKey, .isSymbolicLinkKey]
        var seen = Set<String>()
        context.describeScope(AppLanguage.text("مقارنة محتوى الملفات المؤهلة في المجلدات المختارة.", "Comparing eligible file contents within selected folders."), paths: normalizedRoots(roots))
        var bySize: [Int64: [URL]] = [:]
        var seenIdentities = Set<String>()
        for root in normalizedRoots(roots) {
            guard !context.isCancelled else { break }
            guard !context.exclusions.excludes(root) else { continue }
            context.setPhase(AppLanguage.text("بفحص ", "Scanning ") + root.lastPathComponent)
            do {
                let values = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values.isDirectory == true, values.isSymbolicLink != true else {
                    context.record(root, error: CocoaError(.fileReadUnsupportedScheme)); continue
                }
            } catch { context.record(root, error: error); continue }
            let issuesBefore = context.snapshot.issueCount
            guard let e = FS.fm.enumerator(at: root, includingPropertiesForKeys: keys,
                                           options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                           errorHandler: { url, error in
                                               context.record(url, error: error)
                                               return !context.isCancelled
                                           }) else {
                if context.snapshot.issueCount == issuesBefore { context.record(root, error: CocoaError(.fileReadUnknown)) }
                continue
            }
            while !context.isCancelled, let url = e.nextObject() as? URL {
                if context.exclusions.excludes(url) { e.skipDescendants(); continue }
                context.visit()
                let v: URLResourceValues
                do { v = try url.resourceValues(forKeys: Set(keys)) }
                catch { context.record(url, error: error); continue }
                guard v.isRegularFile == true, v.isPackage != true,
                      let size = v.fileSize, Int64(size) >= minBytes,
                      v.isSymbolicLink != true,
                      seen.insert(url.standardizedFileURL.resolvingSymlinksInPath().path).inserted else { continue }
                guard let identity = try? FileSnapshot.read(url),
                      seenIdentities.insert(identity.identityKey).inserted else { continue }
                bySize[Int64(size), default: []].append(url)
            }
        }

        var groups: [CleanGroup] = []
        for (size, urls) in bySize where urls.count > 1 {
            guard !context.isCancelled else { break }
            context.setPhase(AppLanguage.text("بقارن محتوى الملفات", "Comparing file contents"))
            let byHead = groupedByHash(urls, limit: 65_536, context: context)
            for candidates in byHead.values where candidates.count > 1 {
                guard !context.isCancelled else { break }
                let byFull = groupedByHash(candidates, limit: nil, context: context)
                for (digest, same) in byFull where same.count > 1 {
                    guard !context.isCancelled else { break }
                    let sorted = same.sorted { created($0) < created($1) }
                    let items = sorted.enumerated().map { index, url in
                        CleanItem(url: url, size: size, modified: FS.modified(url),
                                  detail: index == 0 ? AppLanguage.text("الأصل (الأقدم) — هيفضل", "Original (oldest) — preserved") : url.deletingLastPathComponent().path.replacingOccurrences(of: FS.home.path, with: "~"),
                                  recommended: index != 0, duplicateProof: DuplicateProof(digest: digest, peers: sorted))
                    }
                    groups.append(CleanGroup(title: sorted[0].lastPathComponent, subtitle: AppLanguage.text(AppLanguage.counted(same.count, one: "نسخة واحدة", two: "نسختين متطابقتين", few: "نسخ متطابقة", many: "نسخة متطابقة"), "\(same.count) identical copies"),
                                             symbol: "doc.on.doc", items: items))
                }
            }
        }
        return groups.sorted { $0.total > $1.total }
    }

    private static func groupedByHash(_ urls: [URL], limit: Int?, context: ScanContext) -> [String: [URL]] {
        var groups: [String: [URL]] = [:]
        for url in urls {
            guard !context.isCancelled else { break }
            if let digest = hash(url, limit: limit, context: context) { groups[digest, default: []].append(url) }
        }
        return groups
    }

    private static func created(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantFuture
    }

    static func hash(_ url: URL, limit: Int?, context: ScanContext? = nil) -> String? {
        // Fail closed on read errors or a file changing while it is read.
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .fileResourceIdentifierKey]
        func metadata() -> URLResourceValues? {
            try? URL(fileURLWithPath: url.path).resourceValues(forKeys: keys)
        }
        guard context?.isCancelled != true else { return nil }
        guard let before = metadata(), let size = before.fileSize,
              let handle = try? FileHandle(forReadingFrom: url) else {
            context?.record(url, error: CocoaError(.fileReadUnknown)); return nil
        }
        defer { try? handle.close() }
        do {
            let digest = try digest(limit: limit, context: context) { try handle.read(upToCount: $0) }
            guard let after = metadata(), before.fileSize == after.fileSize,
                  before.contentModificationDate == after.contentModificationDate,
                  let beforeID = before.fileResourceIdentifier as? NSObject,
                  let afterID = after.fileResourceIdentifier as? NSObject, beforeID.isEqual(afterID),
                  digest.count == min(size, limit ?? size) else {
                context?.record(url, error: CocoaError(.fileReadUnknown)); return nil
            }
            return digest.hash
        } catch {
            if !(error is CancellationError) { context?.record(url, error: error) }
            return nil
        }
    }

    static func digest(limit: Int?, context: ScanContext? = nil, read: (Int) throws -> Data?) throws -> (hash: String, count: Int) {
        var hasher = SHA256()
        var count = 0
        var remaining = limit ?? Int.max
        while remaining > 0 {
            if context?.isCancelled == true { throw CancellationError() }
            // FileHandle may return autoreleased Foundation buffers. Drain each chunk
            // instead of retaining every read until a long background scan finishes.
            let bytes = try autoreleasepool { () throws -> Int in
                guard let data = try read(min(1 << 20, remaining)), !data.isEmpty else { return 0 }
                hasher.update(data: data)
                return data.count
            }
            guard bytes > 0 else { break }
            count += bytes
            remaining -= bytes
        }
        return (hasher.finalize().map { String(format: "%02x", $0) }.joined(), count)
    }
}

// Explicit roots can include hidden folders or packages skipped by their parent root.
// Only identical roots are collapsed; discovered file paths are deduplicated separately.
private func normalizedRoots(_ roots: [URL]) -> [URL] {
    var seen = Set<String>()
    return roots.map(\.standardizedFileURL).filter { seen.insert($0.path).inserted }
}
