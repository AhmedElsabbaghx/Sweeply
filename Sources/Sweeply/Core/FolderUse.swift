// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Darwin
import os

/// Tells whether a running program is using a folder, so a cache is never pulled from under it.
/// Two kinds of evidence: the program's own name on the folder, and files or programs open inside it.
struct FolderUse: Sendable {
    struct Program: Sendable, Hashable {
        let name: String
        /// Lowercased bundle identifier, app name, bundle file name and executable name.
        let aliases: Set<String>
        /// "google" in com.google.Chrome: some vendors share one cache folder.
        let vendor: String?

        init(name: String, bundleID: String? = nil, bundleName: String? = nil, executable: String? = nil) {
            self.name = name
            aliases = Set([name, bundleID, bundleName, executable].compactMap { $0?.lowercased() }.filter { !$0.isEmpty })
            let parts = bundleID?.lowercased().split(separator: ".").map(String.init) ?? []
            vendor = parts.count >= 3 && parts[0].count <= 3 ? parts[1] : nil
        }

        func owns(_ folder: String) -> Bool {
            let folder = folder.lowercased()
            return aliases.contains(folder) || vendor == folder
                || aliases.contains { $0.contains(".") && (folder.hasPrefix($0 + ".") || $0.hasPrefix(folder + ".") && folder.contains(".")) }
        }
    }

    var programs: [Program] = []
    /// Paths open right now, with the name of the process holding them.
    var openPaths: [String: String] = [:]

    /// The program using this folder, or nil when nothing points to one.
    func program(using url: URL, owner: String?) -> String? {
        if let owner, let match = programs.first(where: { $0.owns(owner) }) { return match.name }
        guard !openPaths.isEmpty else { return nil }
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        return openPaths.first { $0.key == path || $0.key.hasPrefix(path + "/") }?.value
    }

    /// One look at the running programs covers a whole batch, so it is kept for a moment.
    static func current(maxAge: TimeInterval = 3) -> FolderUse {
        let now = ProcessInfo.processInfo.systemUptime
        if let saved = last.withLock({ $0 }), now - saved.at < maxAge { return saved.value }
        let value = FolderUse(programs: runningPrograms(), openPaths: openPaths(under: FS.home.path))
        last.withLock { $0 = (value, ProcessInfo.processInfo.systemUptime) }
        return value
    }

    private static let last = OSAllocatedUnfairLock<(value: FolderUse, at: TimeInterval)?>(uncheckedState: nil)

    private static func runningPrograms() -> [Program] {
        let own = ProcessInfo.processInfo.processIdentifier
        return NSWorkspace.shared.runningApplications.filter { $0.processIdentifier != own }.map { app in
            Program(name: app.localizedName ?? app.bundleURL?.deletingPathExtension().lastPathComponent ?? "",
                    bundleID: app.bundleIdentifier,
                    bundleName: app.bundleURL?.deletingPathExtension().lastPathComponent,
                    executable: app.executableURL?.lastPathComponent)
        }
    }

    /// Open files, working folders, executables and launch arguments of this account's processes, under one folder.
    static func openPaths(under root: String) -> [String: String] {
        let prefix = root + "/"
        var result: [String: String] = [:]
        let own = getpid()
        for pid in processIDs() where pid > 0 && pid != own {
            var found: [String] = []
            var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 { found.append(String(cString: buffer)) }
            let executable = found.first
            var folders = proc_vnodepathinfo()
            let folderSize = Int32(MemoryLayout<proc_vnodepathinfo>.size)
            if proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &folders, folderSize) == folderSize {
                found.append(string(&folders.pvi_cdir.vip_path))
            }
            found += openFiles(pid) + arguments(pid, containing: prefix)
            let inside = found.filter { $0.hasPrefix(prefix) }
            guard !inside.isEmpty else { continue }
            let name = executable.map { ($0 as NSString).lastPathComponent } ?? "\(pid)"
            for path in inside where result[path] == nil { result[path] = name }
        }
        return result
    }

    private static func processIDs() -> [pid_t] {
        let bytes = proc_listallpids(nil, 0)
        guard bytes > 0 else { return [] }
        var ids = [pid_t](repeating: 0, count: Int(bytes) + 64)
        let count = proc_listallpids(&ids, Int32(ids.count * MemoryLayout<pid_t>.stride))
        return count > 0 ? Array(ids.prefix(Int(count))) : []
    }

    private static func openFiles(_ pid: pid_t) -> [String] {
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + 16)
        let used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(descriptors.count * stride))
        guard used > 0 else { return [] }
        var info = vnode_fdinfowithpath()
        let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
        return descriptors.prefix(Int(used) / stride).compactMap { descriptor in
            guard descriptor.proc_fdtype == UInt32(PROX_FDTYPE_VNODE),
                  proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { return nil }
            return string(&info.pvip.vip_path)
        }
    }

    /// Scripts are read once and closed, so a tool running from a cache may show only in its command line.
    private static func arguments(_ pid: pid_t, containing prefix: String) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        // Layout: argument count, executable path, padding, then the arguments. The environment that follows is not read.
        var parts: [String] = []
        for part in bytes[MemoryLayout<Int32>.size..<size].split(separator: 0, omittingEmptySubsequences: true).prefix(count + 1) {
            let text = String(decoding: part, as: UTF8.self)
            // "--flag=/path" names a path as well.
            if let start = text.range(of: prefix)?.lowerBound { parts.append(String(text[start...])) }
        }
        return parts
    }

    private static func string<T>(_ tuple: inout T) -> String {
        withUnsafePointer(to: &tuple) {
            $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { String(cString: $0) }
        }
    }
}

/// What macOS lets Sweeply read. Checking never asks the user for anything.
enum DiskAccess {
    /// Only an app with Full Disk Access can open this file, and macOS answers without a prompt.
    static var full: Bool {
        let file = open(FS.library.appendingPathComponent("Application Support/com.apple.TCC/TCC.db").path, O_RDONLY)
        guard file >= 0 else { return false }
        close(file)
        return true
    }
}
