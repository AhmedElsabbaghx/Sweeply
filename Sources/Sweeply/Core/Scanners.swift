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

    static func scan(home: URL = FS.home, context: ScanContext = ScanContext()) -> [CleanGroup] {
        let lib = home.appendingPathComponent("Library")
        let rules = rules(library: lib)
        let developerPaths = [".npm/_cacache", ".cache/pip", ".gradle/caches", ".cocoapods/repos", ".cache/yarn", ".pnpm-store"]
        context.describeScope(AppLanguage.text("كاش وسجلات التطبيقات وأدوات المطورين، وملفات التثبيت في التنزيلات.", "App and developer-tool caches and logs, plus installers in Downloads."),
                              paths: rules.map { $0.3 } + developerPaths.map { home.appendingPathComponent($0) }
                                  + [home.appendingPathComponent("Downloads")])
        var groups: [CleanGroup] = []
        for (title, subtitle, symbol, directory, recommend) in rules {
            guard !context.isCancelled else { break }
            context.setPhase(title)
            var items: [CleanItem] = []
            for url in FS.children(directory, context: context, optional: true) {
                guard !context.isCancelled else { break }
                guard !context.exclusions.blocksAction(url), SafetyGuard.canTrash(url) else { continue }
                let before = context.snapshot.issueCount
                let size = FS.size(of: url, context: context)
                guard size > 0, !context.isCancelled else { continue }
                let complete = context.snapshot.issueCount == before
                items.append(CleanItem(url: url, size: size, modified: FS.modified(url),
                                       detail: complete ? nil : AppLanguage.text("الحجم المقاس جزئي — راجع صلاحيات القراءة", "Partially measured size — review read permissions"),
                                       recommended: complete && recommend && !url.lastPathComponent.hasPrefix("com.apple.")))
            }
            if !items.isEmpty { groups.append(CleanGroup(title: title, subtitle: subtitle, symbol: symbol, items: items)) }
        }
        // These caches are optional, but an access error must not look like absence.
        context.setPhase(AppLanguage.text("كاش أدوات المطورين", "Developer tool cache"))
        var devCaches: [CleanItem] = []
        for path in developerPaths {
            guard !context.isCancelled else { break }
            let url = home.appendingPathComponent(path)
            do {
                _ = try url.resourceValues(forKeys: [.isDirectoryKey])
            } catch { context.record(url, error: error, optional: true); continue }
            guard !context.exclusions.blocksAction(url), SafetyGuard.canTrash(url) else { continue }
            let before = context.snapshot.issueCount
            let size = FS.size(of: url, context: context)
            if size > 0, !context.isCancelled {
                devCaches.append(CleanItem(url: url, size: size, modified: FS.modified(url), detail: "~/" + path,
                                           recommended: context.snapshot.issueCount == before))
            }
        }
        if !devCaches.isEmpty { groups.append(CleanGroup(title: AppLanguage.text("كاش أدوات المطورين", "Developer tool cache"), subtitle: AppLanguage.text("قد يحتاج إعادة تنزيل أو بناء", "May require downloading or rebuilding"), symbol: "terminal", items: devCaches)) }
        context.setPhase(AppLanguage.text("ملفات التثبيت", "Installers"))
        var installers: [CleanItem] = []
        let extensions: Set<String> = ["dmg", "pkg", "mpkg", "xip"]
        for url in FS.children(home.appendingPathComponent("Downloads"), context: context, optional: true) {
            guard !context.isCancelled else { break }
            guard !context.exclusions.blocksAction(url), extensions.contains(url.pathExtension.lowercased()), SafetyGuard.canTrash(url) else { continue }
            let size = FS.size(of: url, context: context)
            guard size > 0, !context.isCancelled else { continue }
            installers.append(CleanItem(url: url, size: size, modified: FS.modified(url),
                                        detail: AppLanguage.text("ملف تثبيت — الاحتياج ليه مش معروف؛ اختاره يدويًا", "Installer file — need is unknown. Select manually."), recommended: false))
        }
        if !installers.isEmpty { groups.append(CleanGroup(title: AppLanguage.text("ملفات التثبيت", "Installers"), subtitle: AppLanguage.text("مش بنفترض إن الملف قديم أو إن التطبيق اتثبت", "Sweeply does not assume the file is old or its app is installed."), symbol: "arrow.down.app", items: installers)) }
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
                guard v.isRegularFile == true, v.isPackage != true,
                      seen.insert(url.standardizedFileURL.resolvingSymlinksInPath().path).inserted else { continue }
                let size = Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
                guard size >= minBytes else { continue }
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
                    groups.append(CleanGroup(title: sorted[0].lastPathComponent, subtitle: AppLanguage.text("\(same.count) نسخ متطابقة", "\(same.count) identical copies"),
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
