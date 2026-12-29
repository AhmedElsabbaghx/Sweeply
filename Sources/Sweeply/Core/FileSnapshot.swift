// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

/// File-system identity plus freshness information, captured without following a final symlink.
struct FileSnapshot: Codable, Hashable, Sendable {
    let device: Int32
    let inode: UInt64
    let mode: UInt16
    let size: Int64
    let modifiedSeconds: Int64
    let modifiedNanoseconds: Int64
    let changedSeconds: Int64
    let changedNanoseconds: Int64

    var identityKey: String { "\(device):\(inode)" }
    var isDirectory: Bool { mode & UInt16(S_IFMT) == UInt16(S_IFDIR) }
    var isRegularFile: Bool { mode & UInt16(S_IFMT) == UInt16(S_IFREG) }
    var isSymbolicLink: Bool { mode & UInt16(S_IFMT) == UInt16(S_IFLNK) }

    static func read(_ url: URL) throws -> FileSnapshot {
        var value = stat()
        guard lstat(url.path, &value) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return FileSnapshot(device: value.st_dev, inode: value.st_ino, mode: value.st_mode,
                            size: value.st_size, modifiedSeconds: Int64(value.st_mtimespec.tv_sec),
                            modifiedNanoseconds: Int64(value.st_mtimespec.tv_nsec),
                            changedSeconds: Int64(value.st_ctimespec.tv_sec), changedNanoseconds: Int64(value.st_ctimespec.tv_nsec))
    }

    func matches(_ url: URL) -> Bool { (try? Self.read(url)) == self }

    /// macOS updates a Trash item's change time on its own seconds after the move, so restore cannot
    /// compare it. Identity, type, mode, size and modification time still reject replacements and
    /// ordinary edits. This is not a cryptographic content check or a recursive directory snapshot.
    func matchesTrashItem(_ url: URL) -> Bool {
        guard let current = try? Self.read(url) else { return false }
        return matchesTrashSnapshot(current)
    }

    func matchesTrashSnapshot(_ current: FileSnapshot) -> Bool {
        return current.device == device && current.inode == inode && current.mode == mode && current.size == size
            && current.modifiedSeconds == modifiedSeconds && current.modifiedNanoseconds == modifiedNanoseconds
    }
}

struct DuplicateProof: Codable, Hashable, Sendable {
    let digest: String
    let peers: [URL]
}

/// Independent of the UI: every execution path must validate the same reviewed item.
enum FileActionValidator {
    static func identityReason(_ item: CleanItem) -> String? {
        guard let snapshot = item.snapshot, !snapshot.isSymbolicLink else {
            return AppLanguage.text("مش قادر أتحقق من هوية العنصر. افحصه تاني.", "Could not verify item identity. Scan again.")
        }
        return snapshot.matches(item.url) ? nil : AppLanguage.text("العنصر اتغير أو اختفى بعد الفحص. افحصه تاني.", "Item changed or disappeared after scanning. Scan again.")
    }

    static func reason(_ item: CleanItem, selection: [CleanItem]) -> String? {
        if let reason = identityReason(item) { return reason }
        if let reason = item.uninstallProof?.refusal(for: item) { return reason }
        if let reason = item.browserCacheProof?.refusal(for: item) { return reason }
        if let owner = item.cacheOwner, let program = FolderUse.current().program(using: item.url, owner: owner) {
            return AppLanguage.text("برنامج \(program) شغال دلوقتي وبيستخدم الملفات دي؛ اقفله وجرّب تاني.", "\(program) is running and uses these files. Quit it and try again.")
        }
        guard let snapshot = item.snapshot else { return AppLanguage.text("تعذر التحقق من العنصر.", "Could not verify item.") }
        for child in selection where (child.duplicateProof != nil || child.uninstallProof != nil || child.browserCacheProof != nil) && child.url != item.url && covers(item.url, child.url) && !covers(child.url, item.url) {
            if let reason = Self.reason(child, selection: selection) { return reason }
        }
        guard let proof = item.duplicateProof else { return nil }
        guard snapshot.isRegularFile else { return AppLanguage.text("النسخة المكررة مبقتش ملف عادي.", "The duplicate is no longer a regular file.") }
        let survivors = proof.peers.filter { peer in
            !selection.contains { covers($0.url, peer) }
        }
        guard !survivors.isEmpty else { return AppLanguage.text("لازم تسيب نسخة واحدة على الأقل خارج العناصر المختارة.", "Keep at least one copy outside the selection.") }
        guard DuplicateFinder.hash(item.url, limit: nil) == proof.digest, snapshot.matches(item.url) else {
            return AppLanguage.text("محتوى النسخة اتغير بعد المقارنة. افحص المكررات تاني.", "Copy contents changed after comparison. Scan duplicates again.")
        }
        // A scan-time keeper may have disappeared or changed; verify content again now.
        guard survivors.contains(where: { peer in
            guard let before = try? FileSnapshot.read(peer), before.isRegularFile,
                  DuplicateFinder.hash(peer, limit: nil) == proof.digest else { return false }
            return before.matches(peer)
        }) else { return AppLanguage.text("مفيش نسخة باقية سليمة قدرنا نتحقق منها. النقل اتوقف لحماية الملف.", "No valid surviving copy could be verified. Moving was blocked to protect the file.") }
        return nil
    }

    static func covers(_ ancestor: URL, _ child: URL) -> Bool {
        let a = ancestor.standardizedFileURL.resolvingSymlinksInPath().path
        let b = child.standardizedFileURL.resolvingSymlinksInPath().path
        return a == b || b.hasPrefix(a == "/" ? "/" : a + "/")
    }

    /// Preserve a parent selection, but do not execute its children a second time.
    static func normalized(_ items: [CleanItem]) -> [CleanItem] {
        var result: [CleanItem] = []
        var retainedPaths = Set<String>()
        for item in items.sorted(by: { $0.url.path.count < $1.url.path.count }) {
            // Resolve once per selected item, not once per pair on every action-bar redraw.
            // Keep the existing lexical ordering and canonical ancestor/boundary semantics.
            let path = item.url.standardizedFileURL.resolvingSymlinksInPath().path
            var candidate = path[...]
            var covered = false
            while true {
                if retainedPaths.contains(String(candidate)) { covered = true; break }
                guard let slash = candidate.lastIndex(of: "/") else { break }
                if candidate == "/" { candidate = candidate.prefix(0) }
                else if slash == candidate.startIndex { candidate = candidate.prefix(1) }
                else { candidate = candidate[..<slash] }
            }
            guard !covered else { continue }
            result.append(item)
            retainedPaths.insert(path)
        }
        // Validate and move data before its app bundle, so the owner identity still exists.
        return result.enumerated().sorted { left, right in
            let a = left.element.uninstallProof?.match == .appBundle
            let b = right.element.uninstallProof?.match == .appBundle
            return a == b ? left.offset < right.offset : !a
        }.map(\.element)
    }
}
