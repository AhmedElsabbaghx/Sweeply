// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin
import os

enum FS {
    static let fm = FileManager.default
    static var home: URL { AdminTrash.workerHome ?? fm.homeDirectoryForCurrentUser }
    static var library: URL { home.appendingPathComponent("Library") }

    static let sizeKeys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey,
                                            .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]

    /// On-disk size. Symbolic links (including a root link) are never followed, other volumes are not entered,
    /// and a file reachable through several hard links is counted once.
    /// Walking with fts reads each folder in bulk: on a large cache it costs under a tenth of asking URL for every file.
    /// Callers that present scan results pass a context to surface incomplete measurements.
    static func size(of url: URL, context: ScanContext? = nil) -> Int64 {
        guard context?.isCancelled != true, context?.exclusions.excludes(url) != true else { return 0 }
        let root = url.standardizedFileURL.path
        var info = stat()
        guard lstat(root, &info) == 0 else { context?.record(url, error: lastError()); return 0 }
        guard info.st_mode & S_IFMT != S_IFLNK else { return 0 }
        context?.visit()
        guard info.st_mode & S_IFMT == S_IFDIR else {
            return info.st_mode & S_IFMT == S_IFREG ? Int64(info.st_blocks) * 512 : 0
        }
        guard let start = strdup(root) else { context?.record(url, error: POSIXError(.ENOMEM)); return 0 }
        defer { free(start) }
        var arguments: [UnsafeMutablePointer<CChar>?] = [start, nil]
        guard let walker = fts_open(&arguments, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
            context?.record(url, error: lastError()); return 0
        }
        defer { fts_close(walker) }

        struct Link: Hashable { let device: dev_t; let inode: ino_t }
        let filter = context.flatMap { $0.exclusions.paths.isEmpty ? nil : SpaceExclusionFilter(policy: $0.exclusions, root: url) }
        var links = Set<Link>()
        var total: Int64 = 0
        var seen = 0
        while true {
            errno = 0
            guard let entry = fts_read(walker) else {
                // Nil with errno set means the walk stopped before the end.
                if errno != 0 { context?.record(url, error: lastError()) }
                break
            }
            let kind = Int32(entry.pointee.fts_info)
            if kind == FTS_DP { continue }
            if kind == FTS_DNR || kind == FTS_ERR || kind == FTS_NS {
                context?.record(URL(fileURLWithPath: String(cString: entry.pointee.fts_path)),
                                error: POSIXError(POSIXErrorCode(rawValue: entry.pointee.fts_errno) ?? .EIO))
            }
            if entry.pointee.fts_level == 0 { continue }
            seen += 1
            if seen == 256 {
                context?.visit(seen)
                seen = 0
                if context?.isCancelled == true { return total }
            }
            if let filter, filter.excludes(String(cString: entry.pointee.fts_path)) {
                if kind == FTS_D { fts_set(walker, entry, FTS_SKIP) }
                continue
            }
            guard kind == FTS_F else { continue }
            let stats = entry.pointee.fts_statp.pointee
            if stats.st_nlink > 1, !links.insert(Link(device: stats.st_dev, inode: stats.st_ino)).inserted { continue }
            total += Int64(stats.st_blocks) * 512
        }
        context?.visit(seen)
        return total
    }

    private static func lastError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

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
