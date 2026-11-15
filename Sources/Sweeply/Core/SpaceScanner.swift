import Foundation
import Darwin

struct SpaceEntry: Identifiable, Sendable {
    let id: String
    let url: URL
    let isDirectory: Bool
    let size: Int64
    let item: CleanItem
    let complete: Bool
    /// Shown from an earlier result. Reused items have no actionable identity and remain display-only.
    let isReused: Bool

    init(url: URL, isDirectory: Bool, size: Int64, item: CleanItem, complete: Bool, isReused: Bool = false) {
        id = url.standardizedFileURL.path
        self.url = url
        self.isDirectory = isDirectory
        self.size = size
        self.item = item
        self.complete = complete
        self.isReused = isReused
    }
}

/// Explicit ceilings, so an enormous folder degrades into a marked partial result rather than unbounded work.
struct SpaceLimits: Sendable {
    /// Direct children kept with names; the rest are only counted and summed.
    var keptEntries = 20_000
    /// Filesystem entries visited by one scan.
    var visited = 5_000_000
    var concurrentFolders = 4
    /// Grandchildren remembered per folder and in total, for instant display when drilling in.
    var previewsPerFolder = 2_000
    var previewsTotal = 40_000
    /// Hard-link identities remembered per measured folder.
    var hardLinks = 200_000
}

struct SpacePreviewItem: Sendable, Equatable {
    let name: String
    let size: Int64
    let isDirectory: Bool
    let complete: Bool
}

/// One folder's measured children. Sizes are measured space, never a promise of reclaimable space.
struct SpaceListing: Sendable {
    var directory: URL
    var entries: [SpaceEntry] = []
    var omittedCount = 0
    var omittedSize: Int64 = 0
    /// Omitted items whose measurement was partial; their sizes make omittedSize a lower bound.
    var omittedIncomplete = 0
    var workLimitReached = false
    var skippedVolumes = 0
    var previews: [String: [SpacePreviewItem]] = [:]
    /// Paths that may be offered for review. Evaluated on the worker, since each check touches the disk.
    var trashableIDs: Set<String> = []
}

/// Same answers as ExclusionPolicy.excludes for entries reached without following links,
/// without resolving every path. Each entry's canonical path is the canonical root plus its suffix.
struct SpaceExclusionFilter: Sendable {
    private let paths: [String]
    private let lexicalRoot: String
    private let canonicalRoot: String

    init(policy: ExclusionPolicy, root: URL) {
        paths = policy.paths
        lexicalRoot = root.standardizedFileURL.path
        canonicalRoot = root.resolvingSymlinksInPath().standardizedFileURL.path
    }

    func excludes(_ path: String) -> Bool {
        guard !paths.isEmpty else { return false }
        guard Self.covers(lexicalRoot, path) else { return true }
        let suffix = path.dropFirst(lexicalRoot.count)
        let canonical = canonicalRoot == "/" ? "/" + suffix.drop(while: { $0 == "/" }) : canonicalRoot + suffix
        return paths.contains { Self.covers($0, path) || Self.covers($0, canonical) }
    }

    private static func covers(_ parent: String, _ child: String) -> Bool {
        parent == child || (parent == "/" ? child.hasPrefix("/") : child.hasPrefix(parent + "/"))
    }
}

enum SpaceScanner {
    static func scan(_ directory: URL, context: ScanContext) -> [SpaceEntry] {
        scanListing(directory, context: context).entries
    }

    static func scanListing(_ directory: URL, context: ScanContext, limits: SpaceLimits = .init()) -> SpaceListing {
        var listing = SpaceListing(directory: directory)
        context.describeScope(AppLanguage.text("قياس حجم محتويات المجلد المختار.", "Measuring the chosen folder's contents."), paths: [directory])
        guard !context.isCancelled, !context.exclusions.excludes(directory) else { return listing }
        context.setPhase(AppLanguage.text("بقرأ محتوى ", "Reading contents of ") + directory.lastPathComponent)
        let root = directory.standardizedFileURL.path
        guard let stream = opendir(root) else {
            context.record(directory, error: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO))
            return listing
        }
        defer { closedir(stream) }

        let filter = SpaceExclusionFilter(policy: context.exclusions, root: directory)
        let shared = SharedState(limits: limits)
        let group = DispatchGroup()
        let slots = DispatchSemaphore(value: max(limits.concurrentFolders, 1))
        let queue = DispatchQueue.global(qos: .userInitiated)

        while !context.isCancelled, !shared.overBudget {
            errno = 0
            guard let raw = readdir(stream) else {
                if errno != 0 { context.record(directory, error: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)) }
                break
            }
            let name = withUnsafePointer(to: &raw.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(raw.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            guard name != ".", name != ".." else { continue }
            shared.visit(context)
            if shared.overBudget { break }
            let path = root == "/" ? "/" + name : root + "/" + name
            guard !filter.excludes(path) else { continue }
            autoreleasepool {
                var info = stat()
                guard lstat(path, &info) == 0 else {
                    context.record(URL(fileURLWithPath: path), error: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO))
                    return
                }
                switch info.st_mode & S_IFMT {
                case S_IFDIR:
                    slots.wait()
                    group.enter()
                    let device = info.st_dev
                    queue.async {
                        defer { slots.signal(); group.leave() }
                        guard !context.isCancelled else { return }
                        autoreleasepool {
                            measureFolder(path, device: device, filter: filter, context: context, shared: shared)
                        }
                    }
                case S_IFLNK:
                    break
                default:
                    let url = URL(fileURLWithPath: path)
                    let identity = try? FileSnapshot.read(url)
                    let measurement = shared.countedFileSize(info)
                    let size = measurement.size
                    let complete = measurement.complete && (identity.map { !$0.isSymbolicLink && $0.matches(url) } ?? false)
                    if !complete { context.record(url, error: CocoaError(.fileReadUnknown)) }
                    shared.finish(.init(url: url, isDirectory: false, size: size,
                        item: CleanItem(url: url, size: size, recommended: false, snapshot: identity, captureIdentity: false), complete: complete),
                        previews: nil, context: context)
                }
            }
        }
        group.wait()

        if shared.overBudget {
            context.record(directory, error: NSError(domain: "Sweeply.SpaceScanner", code: 1, userInfo: [
                NSLocalizedDescriptionKey: AppLanguage.text("وصلنا لحد الفحص قبل قياس كل العناصر؛ النتيجة جزئية.", "Scan limit reached before all items were measured. Results are partial.")]))
        }
        shared.fill(&listing)
        if !context.isCancelled { context.setPhase(AppLanguage.text("بجهّز النتيجة", "Preparing results")) }
        for entry in listing.entries where entry.complete {
            guard !context.isCancelled else { break }
            if SafetyGuard.canTrash(entry.url) { listing.trashableIDs.insert(entry.id) }
        }
        return listing
    }

    /// Walks one direct child. Issues are tracked locally: the context deduplicates them,
    /// so comparing its count could call a repeated failure complete.
    private static func measureFolder(_ path: String, device: dev_t, filter: SpaceExclusionFilter,
                                      context: ScanContext, shared: SharedState) {
        let url = URL(fileURLWithPath: path)
        context.setPhase(AppLanguage.text("بحسب حجم ", "Measuring ") + url.lastPathComponent)
        // Identity is captured before measuring, never manufactured at button-click time.
        let identity = try? FileSnapshot.read(url)
        guard let duplicated = strdup(path) else {
            context.record(url, error: POSIXError(.ENOMEM)); return
        }
        defer { free(duplicated) }
        var arguments: [UnsafeMutablePointer<CChar>?] = [duplicated, nil]
        guard let walker = fts_open(&arguments, FTS_PHYSICAL | FTS_NOCHDIR, nil) else {
            context.record(url, error: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO))
            return
        }
        defer { fts_close(walker) }

        var total: Int64 = 0
        var complete = identity?.isDirectory == true
        if !complete { context.record(url, error: CocoaError(.fileReadUnknown)) }
        var links = Set<LinkIdentity>()
        var previews: [SpacePreviewItem]? = []
        var currentName: String?, currentIsDirectory = false, currentSize: Int64 = 0, currentComplete = true
        func closeCurrent() {
            if let name = currentName, previews != nil {
                previews?.append(.init(name: name, size: currentSize, isDirectory: currentIsDirectory, complete: currentComplete))
                if (previews?.count ?? 0) > shared.limits.previewsPerFolder { previews = nil }
            }
            currentName = nil; currentSize = 0; currentComplete = true
        }
        func noteProblem(_ entry: UnsafeMutablePointer<FTSENT>) {
            context.record(URL(fileURLWithPath: String(cString: entry.pointee.fts_path)),
                           error: POSIXError(POSIXErrorCode(rawValue: entry.pointee.fts_errno) ?? .EIO))
            complete = false
            currentComplete = false
        }

        var sinceCheck = 0
        var stopped = false
        while true {
            errno = 0
            guard let entry = fts_read(walker) else {
                // A nil return with errno set means the walk failed before reaching the end.
                if errno != 0 {
                    context.record(url, error: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO))
                    complete = false
                    currentComplete = false
                }
                break
            }
            sinceCheck += 1
            if sinceCheck >= 256 {
                sinceCheck = 0
                if context.isCancelled { return }
                if shared.overBudget { stopped = true; break }
            }
            shared.visit(context)
            let info = Int32(entry.pointee.fts_info)
            if info == FTS_DP || info == FTS_SL || info == FTS_SLNONE { continue }
            let level = entry.pointee.fts_level
            if level > 0 {
                let entryPath = String(cString: entry.pointee.fts_path)
                if filter.excludes(entryPath) {
                    if info == FTS_D { fts_set(walker, entry, FTS_SKIP) }
                    continue
                }
                if level == 1 {
                    closeCurrent()
                    currentName = (entryPath as NSString).lastPathComponent
                    currentIsDirectory = info == FTS_D || info == FTS_DNR
                    if currentIsDirectory, previews != nil {
                        // Classify preview packages on the worker, never by rereading stale paths on the UI thread.
                        currentIsDirectory = (try? URL(fileURLWithPath: entryPath).resourceValues(forKeys: [.isPackageKey]))?.isPackage != true
                    }
                }
            }
            switch info {
            case FTS_D:
                if entry.pointee.fts_statp.pointee.st_dev != device {
                    // Another volume is not part of this folder's size, and firmlinks would count data twice.
                    fts_set(walker, entry, FTS_SKIP)
                    shared.noteSkippedVolume()
                    complete = false
                    currentComplete = false
                }
            case FTS_DNR, FTS_ERR, FTS_NS:
                noteProblem(entry)
            case FTS_F:
                let stats = entry.pointee.fts_statp.pointee
                if stats.st_nlink > 1 {
                    let identity = LinkIdentity(device: stats.st_dev, inode: stats.st_ino)
                    if links.contains(identity) { continue }
                    guard links.count < shared.limits.hardLinks else {
                        // Unknown identities are omitted, preserving a lower-bound partial measurement.
                        if complete { context.record(url, error: CocoaError(.fileReadUnknown)) }
                        complete = false; currentComplete = false
                        continue
                    }
                    links.insert(identity)
                }
                let size = Int64(stats.st_blocks) &* 512
                total &+= size
                currentSize &+= size
            default:
                break
            }
        }
        if context.isCancelled { return }
        if stopped { complete = false }
        if identity?.matches(url) != true {
            complete = false
            context.record(url, error: CocoaError(.fileReadUnknown))
        }
        closeCurrent()

        let isPackage = (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
        shared.finish(.init(url: url, isDirectory: !isPackage, size: total,
            item: CleanItem(url: url, size: total, recommended: false, snapshot: identity, captureIdentity: false), complete: complete),
            previews: isPackage ? nil : previews, context: context)
    }

    private struct LinkIdentity: Hashable {
        let device: dev_t
        let inode: ino_t
    }

    private final class SharedState: @unchecked Sendable {
        let limits: SpaceLimits
        private let lock = NSLock()
        private var kept: [SpaceEntry] = []
        private var keptPreviews: [String: [SpacePreviewItem]] = [:]
        private var previewCount = 0
        private var omittedCount = 0, omittedSize: Int64 = 0, omittedIncomplete = 0
        private var visited = 0
        private var finishedCount = 0
        private var exceeded = false
        private var skippedVolumes = 0
        private var rootLinks = Set<LinkIdentity>()

        init(limits: SpaceLimits) { self.limits = limits }

        var overBudget: Bool { lock.lock(); defer { lock.unlock() }; return exceeded }

        func visit(_ context: ScanContext) {
            context.visit()
            lock.lock()
            visited += 1
            if visited > limits.visited { exceeded = true }
            lock.unlock()
        }

        func noteSkippedVolume() { lock.lock(); skippedVolumes += 1; lock.unlock() }

        func countedFileSize(_ info: stat) -> (size: Int64, complete: Bool) {
            guard info.st_mode & S_IFMT == S_IFREG else { return (0, true) }
            let size = Int64(info.st_blocks) &* 512
            guard info.st_nlink > 1 else { return (size, true) }
            lock.lock(); defer { lock.unlock() }
            let identity = LinkIdentity(device: info.st_dev, inode: info.st_ino)
            if rootLinks.contains(identity) { return (0, true) }
            guard rootLinks.count < limits.hardLinks else { return (0, false) }
            rootLinks.insert(identity)
            return (size, true)
        }

        func finish(_ entry: SpaceEntry, previews: [SpacePreviewItem]?, context: ScanContext) {
            lock.lock(); defer { lock.unlock() }
            kept.append(entry)
            if let previews, !previews.isEmpty, previewCount + previews.count <= limits.previewsTotal {
                keptPreviews[entry.id] = previews
                previewCount += previews.count
            }
            finishedCount += 1
            if finishedCount % 16 == 0 { context.setPhase(AppLanguage.text("خلصنا قياس \(finishedCount) عنصر مباشر", "Measured \(finishedCount) immediate items")) }
            if kept.count >= max(limits.keptEntries * 2, 2) { trim() }
        }

        /// Partial items are kept first, so a read problem is not hidden among omitted ones.
        private func trim() {
            guard kept.count > limits.keptEntries else { return }
            kept.sort { ($0.complete ? 1 : 0, $1.size, $0.id) < ($1.complete ? 1 : 0, $0.size, $1.id) }
            for entry in kept[limits.keptEntries...] {
                omittedCount += 1
                omittedSize &+= entry.size
                if !entry.complete { omittedIncomplete += 1 }
                if let removed = keptPreviews.removeValue(forKey: entry.id) { previewCount -= removed.count }
            }
            kept.removeLast(kept.count - limits.keptEntries)
        }

        func fill(_ listing: inout SpaceListing) {
            lock.lock(); defer { lock.unlock() }
            trim()
            listing.entries = kept.sorted { ($0.size, $1.id) > ($1.size, $0.id) }
            listing.previews = keptPreviews
            listing.omittedCount = omittedCount
            listing.omittedSize = omittedSize
            listing.omittedIncomplete = omittedIncomplete
            listing.workLimitReached = exceeded
            listing.skippedVolumes = skippedVolumes
        }
    }
}

/// Decision: results already measured are reused for instant display only, and every visit still rescans.
/// Reused entries are marked and never offered for review, so they cannot reach execution.
struct SpaceResultCache {
    struct Reused {
        let entries: [SpaceEntry]
        let age: TimeInterval
    }

    private struct Stored {
        var items: [SpacePreviewItem]
        let date: Date
    }

    var maxFolders = 64
    var maxItems = 80_000
    var lifetime: TimeInterval = 600
    private var folders: [String: Stored] = [:]
    private var recency: [String] = []
    private var policy: ExclusionPolicy?

    mutating func store(_ listing: SpaceListing, policy: ExclusionPolicy, now: Date = Date()) {
        if self.policy != policy { removeAll(); self.policy = policy }
        // Measured direct results outrank older previews of the same folder.
        for (path, items) in listing.previews { insert(path, items, now) }
        insert(listing.directory.standardizedFileURL.path, listing.entries.map {
            .init(name: $0.url.lastPathComponent, size: $0.size, isDirectory: $0.isDirectory, complete: $0.complete)
        }, now)
    }

    mutating func lookup(_ directory: URL, policy: ExclusionPolicy, now: Date = Date()) -> Reused? {
        guard self.policy == policy else { removeAll(); return nil }
        let path = directory.standardizedFileURL.path
        guard let stored = folders[path] else { return nil }
        let age = now.timeIntervalSince(stored.date)
        guard age >= 0, age <= lifetime else { remove(path); return nil }
        touch(path)
        let entries: [SpaceEntry] = stored.items.map { item in
            let url = directory.appendingPathComponent(item.name)
            return SpaceEntry(url: url, isDirectory: item.isDirectory, size: item.size,
                              item: CleanItem(url: url, size: item.size, recommended: false, snapshot: nil, captureIdentity: false), complete: item.complete, isReused: true)
        }
        return Reused(entries: entries.sorted { ($0.size, $1.id) > ($1.size, $0.id) }, age: age)
    }

    mutating func removeAll() {
        folders = [:]
        recency = []
    }

    var folderCount: Int { folders.count }

    private mutating func insert(_ path: String, _ items: [SpacePreviewItem], _ now: Date) {
        guard items.count <= maxItems else { remove(path); return }
        folders[path] = .init(items: items, date: now)
        touch(path)
        var total = folders.values.reduce(0) { $0 + $1.items.count }
        while recency.count > 1, recency.count > maxFolders || total > maxItems {
            let oldest = recency[0]
            total -= folders[oldest]?.items.count ?? 0
            remove(oldest)
        }
    }

    private mutating func touch(_ path: String) {
        recency.removeAll { $0 == path }
        recency.append(path)
    }

    private mutating func remove(_ path: String) {
        folders[path] = nil
        recency.removeAll { $0 == path }
    }
}
