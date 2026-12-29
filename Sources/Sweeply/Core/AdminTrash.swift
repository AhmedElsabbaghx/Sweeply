// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Darwin

/// One invocation, one exclusive same-volume rename. No installed daemon, socket, chmod,
/// chown, recursive copy/delete or password parameter. The authenticated child exits immediately.
enum AdminTrash {
    static let argument = "--sweeply-admin-transfer"
    struct Request: Codable {
        let uid: uid_t
        let home: URL
        let item: CleanItem
        let selection: [CleanItem]
        let destination: URL
        let restoring: Bool
        let exclusions: ExclusionPolicy
        let preferences: URL
        let preferencesSnapshot: FileSnapshot?
        let parent: FileSnapshot
        let trash: FileSnapshot
        var serviceToStop: UninstallService? = nil
        var serviceRecoveryFolder: FileSnapshot? = nil
        var serviceContentDigest: String? = nil
    }
    struct Reply: Codable {
        let destination: URL?
        let error: String?
        var definitelyRefused = false
        var serviceStopped: Bool? = nil
    }
    struct UncertainTransfer: LocalizedError {
        var errorDescription: String? { "Temporary privilege release failed after a possible move; inspect both paths." }
    }
    // Set only in the isolated command-line child, before any policy access. Never in the GUI.
    static var workerHome: URL?
    static var workerExclusions: ExclusionPolicy?

    static func request(item: CleanItem, selection: [CleanItem], destination: URL? = nil) throws -> Request {
        guard getuid() != 0 else { throw JournalError(text: AppLanguage.text("التطبيق مينفعش يشتغل كمدير.", "Sweeply must not run as administrator.")) }
        let home = FS.home.standardizedFileURL
        let trash = home.appendingPathComponent(".Trash")
        let restoring = destination != nil
        let target = destination ?? trash.appendingPathComponent(item.name)
        UserDefaults.standard.synchronize()
        let preferences = home.appendingPathComponent("Library/Preferences/" + (Bundle.main.bundleIdentifier ?? "app.sweeply") + ".plist")
        return Request(uid: getuid(), home: home, item: item, selection: selection, destination: target,
                       restoring: restoring, exclusions: .current, preferences: preferences,
                       preferencesSnapshot: try? FileSnapshot.read(preferences),
                       parent: try FileSnapshot.read((restoring ? target : item.url).deletingLastPathComponent()),
                       trash: try FileSnapshot.read(trash))
    }

    /// Uses the system's authentication UI. AppleScript never receives a password field.
    /// A fresh script is created for each item; the authenticated operation has no reusable IPC.
    static func authenticate(_ request: Request) -> Reply {
        do {
            guard let executable = Bundle.main.executableURL else { throw JournalError(text: AppLanguage.text("ملف التطبيق مش متاح.", "App executable unavailable.")) }
            let encoded = try JSONEncoder().encode(request).base64EncodedString()
            guard encoded.count <= 128_000 else { throw JournalError(text: AppLanguage.text("بيانات التحقق أكبر من الحد المسموح.", "Verification payload exceeds the limit.")) }
            let command = shellQuote(executable.path) + " " + argument + " " + shellQuote(encoded)
            let source = "do shell script " + appleQuote(command) + " with administrator privileges"
            var error: NSDictionary?
            guard let script = NSAppleScript(source: source) else { throw JournalError(text: AppLanguage.text("تعذر تجهيز طلب الصلاحية.", "Could not prepare authorization request.")) }
            let output = script.executeAndReturnError(&error)
            if let error {
                let cancelled = (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue == -128
                return Reply(destination: nil, error: cancelled ? AppLanguage.text("اتلغى طلب صلاحية المدير؛ النقل متنفذش.", "Administrator request cancelled. No move was performed.") : (error[NSAppleScript.errorMessage] as? String ?? AppLanguage.text("النظام رفض طلب الصلاحية.", "macOS refused authorization.")), definitelyRefused: cancelled)
            }
            guard let data = output.stringValue?.data(using: .utf8) else { throw JournalError(text: AppLanguage.text("مفيش رد مؤكد من النظام.", "No confirmed system response.")) }
            return try JSONDecoder().decode(Reply.self, from: data)
        } catch { return Reply(destination: nil, error: error.localizedDescription) }
    }
    /// URL directory hints may serialize with a trailing slash; filesystem paths still agree.
    static func confirms(_ reply: Reply, destination: URL, snapshot: FileSnapshot?) -> Bool {
        reply.destination?.isFileURL == true && destination.isFileURL
            && reply.destination?.standardizedFileURL.path == destination.standardizedFileURL.path
            && snapshot?.matchesTrashItem(destination) == true
    }

    static func shellQuote(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    static func appleQuote(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Called before SwiftUI/AppModel creation. No GUI, fan helper or background work runs as root.
    static func runWorkerIfRequested() -> Bool {
        guard CommandLine.arguments.dropFirst().first == argument else { return false }
        let reply: Reply
        var stage = "request"
        do {
            guard geteuid() == 0, CommandLine.arguments.count == 3,
                  CommandLine.arguments[2].count <= 128_000,
                  let data = Data(base64Encoded: CommandLine.arguments[2]) else { throw JournalError(text: AppLanguage.text("طلب صلاحية غير صالح.", "Invalid authorization request.")) }
            let request = try JSONDecoder().decode(Request.self, from: data)
            guard request.uid != 0, let account = getpwuid(request.uid),
                  URL(fileURLWithPath: String(cString: account.pointee.pw_dir)).standardizedFileURL.path == request.home.path else {
                throw JournalError(text: AppLanguage.text("هوية المستخدم غير متطابقة.", "User identity mismatch."))
            }
            stage = "groups"
            let userName = String(cString: account.pointee.pw_name)
            guard initgroups(userName, Int32(bitPattern: account.pointee.pw_gid)) == 0, setegid(account.pointee.pw_gid) == 0 else { throw POSIXError(.EPERM) }
            workerHome = request.home
            workerExclusions = request.exclusions
            // All content/proof reads run with the requesting user's privileges, not root's.
            stage = "user-identity"
            guard seteuid(request.uid) == 0 else { throw POSIXError(.EPERM) }
            stage = "validation"
            if request.serviceToStop != nil {
                let service = try SystemServiceCapability.validateStop(request)
                stage = "service-stop"
                guard seteuid(0) == 0 else { throw POSIXError(.EPERM) }
                let failure = UninstallServices.stop(service, runner: UninstallServices.runCommand)
                guard seteuid(request.uid) == 0 else { throw UncertainTransfer() }
                if let failure {
                    reply = Reply(destination: nil, error: failure, definitelyRefused: false, serviceStopped: false)
                } else {
                    reply = Reply(destination: nil, error: nil, serviceStopped: true)
                }
            } else {
                do { try validate(request) }
                catch { _ = seteuid(0); throw error }
                // Open/inspect only as the original user. Elevate for rename itself, not reads.
                stage = "transfer"
                let destination = try transfer(request, privilegedUID: request.uid)
                reply = Reply(destination: destination, error: nil)
            }
        } catch { reply = Reply(destination: nil, error: stage + ": " + error.localizedDescription, definitelyRefused: !(error is UncertainTransfer)) }
        if let data = try? JSONEncoder().encode(reply) { FileHandle.standardOutput.write(data) }
        return true
    }

    static func validate(_ r: Request) throws {
        let trash = r.home.appendingPathComponent(".Trash")
        guard r.item.url.isFileURL, r.destination.isFileURL,
              r.home.path == r.home.standardizedFileURL.resolvingSymlinksInPath().path,
              r.item.url.path == r.item.url.standardizedFileURL.resolvingSymlinksInPath().path,
              r.destination.path == r.destination.standardizedFileURL.resolvingSymlinksInPath().path,
              (try? FileSnapshot.read(r.preferences)) == r.preferencesSnapshot else {
            throw JournalError(text: AppLanguage.text("المسار أو إعدادات الحماية اتغيرت أثناء طلب الصلاحية.", "Path or protection settings changed during authorization."))
        }
        if !r.restoring, let refusal = UninstallServices.executionRefusal(r.item, selection: r.selection, runner: UninstallServices.runCommand) {
            throw JournalError(text: refusal)
        }
        let source = r.item.url
        let policyTarget = r.restoring ? r.destination : source
        let restoringService = r.restoring && r.item.uninstallProof?.match == .service
        let sourceParent = source.deletingLastPathComponent()
        if let expected = r.serviceRecoveryFolder {
            guard restoringService, r.serviceContentDigest != nil else {
                throw JournalError(text: AppLanguage.text("طلب استرجاع مجلد الخدمة مش مطابق للسجل.", "Service-folder restoration request does not match the journal."))
            }
            let current = try SystemServiceCapability.recoveryFolderSnapshot(sourceParent, home: r.home, uid: r.uid)
            guard current.identityKey == expected.identityKey, current.mode == expected.mode else {
                throw JournalError(text: AppLanguage.text("مجلد الاسترجاع اتغيّر أثناء طلب الصلاحية.", "Recovery folder changed during authorization."))
            }
        }
        let scopedReason = restoringService
            ? SystemServiceCapability.restoreReason(item: r.item, destination: r.destination, contentDigest: r.serviceContentDigest)
            : SafetyGuard.actionReason(r.item)
        let targetReason = restoringService ? scopedReason : SafetyGuard.reason(policyTarget)
        let fileReason = restoringService ? FileActionValidator.identityReason(r.item)
            : FileActionValidator.reason(r.item, selection: r.selection)
        // Only the proved service file may replace the URL-only /Library refusal.
        let sourceReason: String?
        if restoringService && r.serviceRecoveryFolder != nil {
            sourceReason = SafetyGuard.criticalReason(source)
        } else {
            sourceReason = (!r.restoring && SystemServiceCapability.service(r.item) != nil)
                ? scopedReason : SafetyGuard.reason(source)
        }
        if let why = scopedReason ?? (SystemServiceCapability.service(r.item) != nil && !r.restoring ? nil : targetReason)
            ?? sourceReason ?? SafetyGuard.criticalInsideReason(source)
            ?? SafetyGuard.runningApplicationReason(policyTarget, runningBundles: NSWorkspace.shared.runningApplications.compactMap(\.bundleURL))
            ?? fileReason { throw JournalError(text: why) }
        guard !r.exclusions.blocksAction(source), !r.exclusions.blocksAction(r.destination),
              r.trash.isDirectory, r.trash.matchesIdentity(trash),
              r.parent.matchesIdentity(policyTarget.deletingLastPathComponent()),
              r.restoring ? (r.serviceRecoveryFolder != nil || sourceParent.path == trash.path)
                : r.destination.deletingLastPathComponent().path == trash.path else {
            throw JournalError(text: AppLanguage.text("السلة أو الفولدر الأصلي اتغير أو أصبح مستثنى.", "Trash or original folder changed or became excluded."))
        }
        // Do not authorize an arbitrary root move. Only reviewed root-owned applications are
        // eligible; data/duplicates/browser caches keep their normal permissions-only behavior.
        let app = r.restoring ? r.destination : source
        var info = stat()
        let scopedService = restoringService
            ? SystemServiceCapability.restoreReason(item: r.item, destination: r.destination, contentDigest: r.serviceContentDigest) == nil
            : SystemServiceCapability.service(r.item) != nil && SafetyGuard.actionReason(r.item) == nil
        guard (app.pathExtension.lowercased() == "app" && r.item.snapshot?.isDirectory == true) || scopedService else {
            throw JournalError(text: AppLanguage.text("طلب المدير خارج التطبيق أو ملف الخدمة المثبت.", "Administrator request is outside the reviewed app or verified service file."))
        }
        guard lstat(source.path, &info) == 0, info.st_uid == 0,
              info.st_flags & UInt32(SF_IMMUTABLE | SF_APPEND | UF_IMMUTABLE | UF_APPEND | SF_RESTRICTED) == 0 else {
            throw JournalError(text: AppLanguage.text("صلاحية المدير متاحة فقط لتطبيق مملوك للمدير وغير محمي بالنظام.", "Administrator authorization is only available for a root-owned app outside protected system paths."))
        }
    }

    /// Descriptor anchored directories plus RENAME_EXCL: no overwrite, no symlink traversal,
    /// no cross-volume copy/delete fallback. Destination is a direct child of this user's Trash.
    static func transfer(_ r: Request, privilegedUID: uid_t? = nil) throws -> URL {
        let trash = r.home.appendingPathComponent(".Trash")
        let sourceParent = r.item.url.deletingLastPathComponent()
        let targetParent = r.destination.deletingLastPathComponent()
        let sourceFD = try openDirectory(sourceParent)
        defer { close(sourceFD) }
        let targetFD = try openDirectory(targetParent)
        defer { close(targetFD) }
        let userFolderFD = r.restoring ? sourceFD : targetFD
        let userFolder = r.serviceRecoveryFolder ?? r.trash
        var trashStat = stat(), a = stat(), b = stat(), sourceStat = stat()
        guard fstat(userFolderFD, &trashStat) == 0, trashStat.st_uid == r.uid,
              trashStat.st_mode & S_IFMT == S_IFDIR, trashStat.st_mode == userFolder.mode,
              trashStat.st_mode & 0o077 == 0, trashStat.st_ino == userFolder.inode, trashStat.st_dev == userFolder.device,
              fstat(sourceFD, &a) == 0, fstat(targetFD, &b) == 0, a.st_dev == b.st_dev,
              r.parent.inode == (r.restoring ? b.st_ino : a.st_ino),
              r.parent.device == (r.restoring ? b.st_dev : a.st_dev),
              fstatat(sourceFD, r.item.url.lastPathComponent, &sourceStat, AT_SYMLINK_NOFOLLOW) == 0,
              FileSnapshot(value: sourceStat) == r.item.snapshot,
              sourceStat.st_flags & UInt32(SF_IMMUTABLE | SF_APPEND | UF_IMMUTABLE | UF_APPEND | SF_RESTRICTED) == 0 else {
            throw JournalError(text: AppLanguage.text("هوية العنصر أو السلة اتغيرت، أو النقل بين وحدتين؛ النقل متوقف.", "Item or Trash identity changed, or the move crosses volumes. Moving is blocked."))
        }
        for index in 0..<100 {
            // Restore destination is selected/validated by the journal; never invent another one.
            let name = r.restoring ? r.destination.lastPathComponent : "Sweeply-" + UUID().uuidString + "-" + r.destination.lastPathComponent
            if r.restoring && index > 0 { throw POSIXError(.EEXIST) }
            let destination = targetParent.appendingPathComponent(name)
            guard !r.exclusions.blocksAction(destination) else { throw JournalError(text: AppLanguage.text("وجهة النقل مستثناة.", "Move destination excluded.")) }
            guard (try? FileSnapshot.read(r.preferences)) == r.preferencesSnapshot,
                  r.item.snapshot?.matches(r.item.url) == true,
                  r.parent.matchesIdentity((r.restoring ? targetParent : sourceParent)),
                  r.trash.matchesIdentity(trash),
                  r.serviceRecoveryFolder?.matchesIdentity(sourceParent) ?? true else {
                throw JournalError(text: AppLanguage.text("المسار اتغير قبل التنفيذ.", "Path changed before execution."))
            }
            if let uid = privilegedUID {
                guard geteuid() == uid, seteuid(0) == 0 else { throw POSIXError(.EPERM) }
            }
            let renamed = renameatx_np(sourceFD, r.item.url.lastPathComponent, targetFD, name, UInt32(RENAME_EXCL))
            let code = errno
            if let uid = privilegedUID, seteuid(uid) != 0 {
                // The worker must exit without doing any further filesystem operation.
                throw UncertainTransfer()
            }
            if renamed == 0 {
                // Do not change ownership or mode. A lost/unverifiable reply stays uncertain in caller.
                return destination
            }
            if code != EEXIST { throw JournalError(text: "Exclusive rename refused (errno \(code)).") }
        }
        throw JournalError(text: AppLanguage.text("مقدرناش نختار اسم آمن في السلة.", "Could not choose an unused safe Trash name."))
    }
    // Search-only descriptors do not request enumeration/read access to the Trash.
    static func openDirectory(_ url: URL) throws -> Int32 {
        var fd = open("/", O_SEARCH | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        for part in url.path.split(separator: "/") {
            let next = openat(fd, String(part), O_SEARCH | O_NOFOLLOW | O_CLOEXEC)
            close(fd)
            guard next >= 0 else { throw JournalError(text: "Directory open refused: \(url.path), component \(part), errno \(errno).") }
            fd = next
        }
        return fd
    }
}

extension FileSnapshot {
    init(value: stat) {
        self.init(device: value.st_dev, inode: value.st_ino, mode: value.st_mode, size: value.st_size,
                  modifiedSeconds: Int64(value.st_mtimespec.tv_sec), modifiedNanoseconds: Int64(value.st_mtimespec.tv_nsec),
                  changedSeconds: Int64(value.st_ctimespec.tv_sec), changedNanoseconds: Int64(value.st_ctimespec.tv_nsec))
    }
    func matchesIdentity(_ url: URL) -> Bool {
        guard let now = try? Self.read(url) else { return false }
        return now.identityKey == identityKey && now.mode == mode && now.isDirectory
    }
}
