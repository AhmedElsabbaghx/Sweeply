// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

/// Read-only metadata I/O. All paths are opened relative to an anchored home descriptor,
/// refusing symlinks at every lower component. No helper follows a user-controlled index link.
enum BrowserFileIO {
    enum Failure: Error, Equatable {
        case missing, excluded, cancelled, limit, changed, unsafePath, invalidType, io(Int32)
    }

    struct Hooks {
        var openedIndex: (() -> Void)? = nil
        var readChunk: ((Int) -> Void)? = nil
        var directoryEntry: ((String) -> Void)? = nil
    }

    struct Entry {
        let url: URL
        let name: String
        let metadata: stat
        var mode: mode_t { metadata.st_mode }
        var isDirectory: Bool { mode & UInt16(S_IFMT) == UInt16(S_IFDIR) }
        var isSymbolicLink: Bool { mode & UInt16(S_IFMT) == UInt16(S_IFLNK) }
    }

    /// Shared across directory discovery and index parsing, independently of cache traversal.
    final class Budget {
        let limit: Int
        private(set) var visited = 0
        private(set) var limitReached = false
        init(_ limit: Int) { self.limit = min(20_000, max(0, limit)) }
        func consume(context: ScanContext) -> Bool {
            guard !context.isCancelled else { return false }
            guard visited < limit else { limitReached = true; return false }
            visited += 1
            context.visit()
            return true
        }
    }

    /// Retain the lexical first K names while enumerating, rather than allocating/sorting a whole folder.
    struct Names {
        let limit: Int
        private(set) var values: [String] = []
        init(limit: Int) { self.limit = max(0, limit) }
        mutating func insert(_ name: String) {
            guard limit > 0, values.count < limit || name < values.last! else { return }
            values.append(name)
            values.sort()
            if values.count > limit { values.removeLast() }
        }
    }

    private struct Identity: Equatable {
        let device: dev_t, inode: ino_t, mode: mode_t, size: off_t
        let modifiedSeconds: Int, modifiedNanos: Int, changedSeconds: Int, changedNanos: Int
        init(_ value: stat) {
            device = value.st_dev; inode = value.st_ino; mode = value.st_mode; size = value.st_size
            modifiedSeconds = value.st_mtimespec.tv_sec; modifiedNanos = value.st_mtimespec.tv_nsec
            changedSeconds = value.st_ctimespec.tv_sec; changedNanos = value.st_ctimespec.tv_nsec
        }
    }

    private static func parts(_ url: URL, home: URL) throws -> [String] {
        guard url.isFileURL, home.isFileURL else { throw Failure.unsafePath }
        let root = home.standardizedFileURL.pathComponents
        let path = url.standardizedFileURL.pathComponents
        guard path.count >= root.count, Array(path.prefix(root.count)) == root else { throw Failure.unsafePath }
        let parts = Array(path.dropFirst(root.count))
        guard !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." || $0.utf8.contains(0) }) else { throw Failure.unsafePath }
        return parts
    }

    private static func failure(_ code: Int32) -> Failure {
        if code == ENOENT { return .missing }
        if code == ELOOP || code == ENOTDIR { return .unsafePath }
        return .io(code)
    }

    private static func directory(_ url: URL, home: URL, context: ScanContext) throws -> Int32 {
        let components = try parts(url, home: home)
        guard !context.isCancelled else { throw Failure.cancelled }
        guard !context.exclusions.excludes(url) else { throw Failure.excluded }
        var fd = open(home.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw failure(errno) }
        for part in components {
            if context.isCancelled { close(fd); throw Failure.cancelled }
            let next = openat(fd, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            let code = errno
            close(fd)
            guard next >= 0 else { throw failure(code) }
            fd = next
        }
        return fd
    }

    private static func index(_ url: URL, home: URL, context: ScanContext, searchOnlyParent: Bool) throws -> Int32 {
        guard !(try parts(url, home: home)).isEmpty else { throw Failure.invalidType }
        guard !context.exclusions.excludes(url) else { throw Failure.excluded }
        let parentURL = url.deletingLastPathComponent()
        let parent: Int32
        if searchOnlyParent {
            guard parentURL.standardizedFileURL.path == home.standardizedFileURL.path,
                  !context.exclusions.excludes(parentURL) else { throw Failure.unsafePath }
            parent = try AdminTrash.openDirectory(parentURL)
        } else {
            parent = try directory(parentURL, home: home, context: context)
        }
        defer { close(parent) }
        // NONBLOCK prevents a substituted FIFO from blocking before fstat can reject it.
        let fd = openat(parent, url.lastPathComponent, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw failure(errno) }
        return fd
    }

    static func readIndex(_ url: URL, home: URL, maxBytes: Int, context: ScanContext,
                          hooks: Hooks = .init(), searchOnlyParent: Bool = false) -> Result<Data, Failure> {
        do {
            let cap = min(8 * 1024 * 1024, max(0, maxBytes))
            let fd = try index(url, home: home, context: context, searchOnlyParent: searchOnlyParent)
            defer { close(fd) }
            var before = stat()
            guard fstat(fd, &before) == 0 else { throw failure(errno) }
            guard before.st_mode & S_IFMT == S_IFREG else { throw Failure.invalidType }
            guard before.st_size >= 0, before.st_size <= cap else { throw Failure.limit }
            hooks.openedIndex?()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            while true {
                guard !context.isCancelled else { throw Failure.cancelled }
                let amount = min(buffer.count, cap - data.count + 1) // one byte detects post-stat growth
                let readCount = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, amount) }
                if readCount < 0 {
                    if errno == EINTR { continue }
                    throw failure(errno)
                }
                if readCount == 0 { break }
                data.append(contentsOf: buffer.prefix(readCount))
                hooks.readChunk?(data.count)
                guard data.count <= cap else { throw Failure.limit }
            }
            guard !context.isCancelled else { throw Failure.cancelled }
            var after = stat()
            guard fstat(fd, &after) == 0 else { throw failure(errno) }
            guard Identity(before) == Identity(after), after.st_size == data.count else { throw Failure.changed }
            // Reopen the complete parent chain as well: an old descriptor alone cannot detect path replacement.
            let current = try index(url, home: home, context: context, searchOnlyParent: searchOnlyParent)
            defer { close(current) }
            var named = stat()
            guard fstat(current, &named) == 0 else { throw failure(errno) }
            guard Identity(named) == Identity(before) else { throw Failure.changed }
            return .success(data)
        } catch let failure as Failure { return .failure(failure) }
        catch { return .failure(.io(EIO)) }
    }

    /// No retained array of all children. The visitor must keep only its bounded selection.
    static func enumerate(_ url: URL, home: URL, budget: Budget, context: ScanContext,
                          hooks: Hooks = .init(), visit: (Entry) -> Void) -> Failure? {
        do {
            guard !context.isCancelled else { throw Failure.cancelled }
            guard !budget.limitReached else { throw Failure.limit }
            let fd = try directory(url, home: home, context: context)
            guard let stream = fdopendir(fd) else { let code = errno; close(fd); throw failure(code) }
            defer { closedir(stream) }
            var before = stat()
            guard fstat(fd, &before) == 0 else { throw failure(errno) }
            while true {
                guard !context.isCancelled else { throw Failure.cancelled }
                errno = 0
                guard let entry = readdir(stream) else {
                    if errno != 0 { throw failure(errno) }
                    break
                }
                let name = withUnsafePointer(to: &entry.pointee.d_name) {
                    $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
                }
                if name == "." || name == ".." { continue }
                guard budget.consume(context: context) else { throw context.isCancelled ? Failure.cancelled : .limit }
                hooks.directoryEntry?(name)
                guard !context.isCancelled else { throw Failure.cancelled }
                let child = url.appendingPathComponent(name)
                if context.exclusions.excludes(child) { continue }
                var value = stat()
                guard fstatat(fd, name, &value, AT_SYMLINK_NOFOLLOW) == 0 else { throw failure(errno) }
                visit(Entry(url: child, name: name, metadata: value))
            }
            var after = stat()
            guard fstat(fd, &after) == 0 else { throw failure(errno) }
            guard Identity(before) == Identity(after) else { throw Failure.changed }
            let current = try directory(url, home: home, context: context)
            defer { close(current) }
            var named = stat()
            guard fstat(current, &named) == 0 else { throw failure(errno) }
            guard Identity(before) == Identity(named) else { throw Failure.changed }
            return nil
        } catch let failure as Failure { return failure }
        catch { return .io(EIO) }
    }
}
