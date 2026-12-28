import Foundation
import os

enum FS {
    static let fm = FileManager.default
    static var home: URL { AdminTrash.workerHome ?? fm.homeDirectoryForCurrentUser }
    static var library: URL { home.appendingPathComponent("Library") }

    static let sizeKeys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey,
                                            .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]

    /// On-disk size. Symbolic links (including a root link) are never followed.
    /// Callers that present scan results pass a context to surface incomplete measurements.
    static func size(of url: URL, context: ScanContext? = nil) -> Int64 {
        guard context?.isCancelled != true, context?.exclusions.excludes(url) != true else { return 0 }
        let values: URLResourceValues
        do { values = try url.resourceValues(forKeys: Set(sizeKeys)) }
        catch { context?.record(url, error: error); return 0 }
        guard values.isSymbolicLink != true else { return 0 }
        context?.visit()
        guard values.isDirectory == true else {
            return values.isRegularFile == true ? Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0) : 0
        }
        var total: Int64 = 0
        let issuesBefore = context?.snapshot.issueCount
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: sizeKeys, options: [], errorHandler: { failedURL, error in
            context?.record(failedURL, error: error)
            return context?.isCancelled != true
        }) else {
            if context?.snapshot.issueCount == issuesBefore { context?.record(url, error: CocoaError(.fileReadUnknown)) }
            return 0
        }
        while context?.isCancelled != true, let file = enumerator.nextObject() as? URL {
            if context?.exclusions.excludes(file) == true { enumerator.skipDescendants(); continue }
            context?.visit()
            total += allocated(file, context: context)
        }
        return total
    }

    static func allocated(_ url: URL, context: ScanContext? = nil) -> Int64 {
        do {
            let values = try url.resourceValues(forKeys: Set(sizeKeys))
            guard values.isRegularFile == true, values.isSymbolicLink != true else { return 0 }
            return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        } catch {
            context?.record(url, error: error)
            return 0
        }
    }

    /// Optional roots may legitimately be absent (e.g. Xcode was never installed).
    /// Permission and I/O failures are always reported when a context is supplied.
    static func children(_ url: URL, context: ScanContext? = nil, optional: Bool = false) -> [URL] {
        guard context?.isCancelled != true, context?.exclusions.excludes(url) != true else { return [] }
        do { return try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: []).filter { context?.exclusions.excludes($0) != true } }
        catch { context?.record(url, error: error, optional: optional); return [] }
    }

    static func modified(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}

enum DiskInfo {
    static func current() -> (total: Int64, free: Int64) {
        let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        let reading = (total: Int64(v?.volumeTotalCapacity ?? 0), free: v?.volumeAvailableCapacityForImportantUsage ?? 0)
        if reading.total > 0 { last.withLock { $0 = (reading.total, reading.free, ProcessInfo.processInfo.systemUptime) } }
        return reading
    }

    /// The query above can take tens of milliseconds, long enough to stutter an animation.
    /// The health watch already repeats it every minute, so a glance can reuse that answer.
    static func recent(maxAge: TimeInterval = 90) -> (total: Int64, free: Int64) {
        if let saved = last.withLock({ $0 }), ProcessInfo.processInfo.systemUptime - saved.at < maxAge { return (saved.total, saved.free) }
        return current()
    }

    private static let last = OSAllocatedUnfairLock<(total: Int64, free: Int64, at: TimeInterval)?>(uncheckedState: nil)
}
