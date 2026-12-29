// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

/// Opportunistic health evidence, not the user-requested scan. Bounded work and
/// cooperative pauses keep a large cache from becoming an unbounded startup job.
enum BackgroundCacheSizer {
    struct Limits: Sendable {
        /// A developer's cache passes a hundred thousand files; the walk still costs well under a second of one core.
        var entries = 1_000_000
        var seconds: TimeInterval = 120
        var batch = 2_000
        var pause: TimeInterval = 0.03
    }

    static func read(_ root: URL, limits: Limits = .init(),
                     sleep: @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) async -> Int64? {
        guard limits.entries > 0, limits.seconds > 0, limits.batch > 0,
              limits.pause >= 0, !Task.isCancelled else { return nil }
        let start = ProcessInfo.processInfo.systemUptime
        // Enumerate only a real directory; aliases anywhere in its parent chain are refused.
        let path = root.standardizedFileURL.path
        func identity() -> stat? {
            var info = stat()
            guard path == root.resolvingSymlinksInPath().path, lstat(path, &info) == 0,
                  info.st_mode & S_IFMT == S_IFDIR else { return nil }
            return info
        }
        guard let original = identity(), let first = strdup(path) else { return nil }
        defer { free(first) }
        var arguments: [UnsafeMutablePointer<CChar>?] = [first, nil]
        guard let walker = fts_open(&arguments, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return nil }
        defer { fts_close(walker) }

        var visited = 0
        var size: Int64 = 0
        func expired() -> Bool { Task.isCancelled || ProcessInfo.processInfo.systemUptime - start >= limits.seconds }
        while true {
            guard !expired() else { return nil }
            errno = 0
            guard let entry = fts_read(walker) else {
                if errno != 0 { return nil }
                break
            }
            let kind = Int32(entry.pointee.fts_info)
            if kind == FTS_DP { continue }
            if kind == FTS_DNR || kind == FTS_ERR || kind == FTS_NS {
                // macOS keeps a few folders private from every app. They are skipped on each reading,
                // so one reading still compares with the next. Any other failure makes this one unusable.
                let denied = entry.pointee.fts_errno == EPERM || entry.pointee.fts_errno == EACCES
                guard entry.pointee.fts_level > 0, denied else { return nil }
            }
            if entry.pointee.fts_level == 0 { continue }
            visited += 1
            guard visited <= limits.entries else { return nil }
            if kind == FTS_F {
                let sum = size.addingReportingOverflow(Int64(entry.pointee.fts_statp.pointee.st_blocks) * 512)
                guard !sum.overflow else { return nil }
                size = sum.partialValue
            }
            if visited % limits.batch == 0 {
                do { try await sleep(limits.pause) } catch { return nil }
            }
        }
        guard !expired(), let current = identity(), current.st_ino == original.st_ino, current.st_dev == original.st_dev else { return nil }
        return size
    }
}
