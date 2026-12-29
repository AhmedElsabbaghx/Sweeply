// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Darwin

struct LaunchItem: Identifiable, Sendable {
    enum Scope: String, Sendable { case user = "المستخدم", allUsers = "كل المستخدمين", daemon = "خدمة نظام" }
    enum ProgramState: Sendable, Equatable { case exists, missing, unknown }

    var id: UUID { item.id }
    let item: CleanItem
    let label: String
    let program: String
    let scope: Scope
    let disabled: Bool
    let runAtLoad: Bool
    var keepAlive = false
    var triggers: [String] = []
    var programState: ProgramState = .unknown
    /// The app that owns this entry, when the file itself says so.
    var owner: String?
    /// launchd's own record, which wins over the file's Disabled key.
    var disabledByLaunchd: Bool?
    var signer: ProgramSigner?
    /// Why the only direct action is unavailable. Nil means it can go to review.
    var blockReason: String?

    var editable: Bool { scope == .user && blockReason == nil }
    /// Updaters leave such files behind when they replace themselves.
    var startsNothing: Bool { program == LoginItemsService.noProgram }
}

struct StartupFileProblem: Identifiable, Sendable {
    let url: URL
    let scope: LaunchItem.Scope
    let reason: String
    var id: String { url.path }
}

struct StartupReport: Sendable {
    var items: [LaunchItem] = []
    /// Files we would otherwise drop silently; they never get an action.
    var problems: [StartupFileProblem] = []
    /// False when launchd's record could not be read, so the shown state comes from the file alone.
    var launchdStateKnown = true
    var limitReached = false
}

struct LaunchctlResult: Sendable {
    let status: Int32
    let output: String
}

enum LoginItemsService {
    typealias Runner = @Sendable ([String]) -> LaunchctlResult?
    static let maxPlistBytes = 1024 * 1024
    static let maxFilesPerFolder = 2000
    static let noProgram = "—"

    static func list(context: ScanContext = ScanContext(), roots: [(URL, LaunchItem.Scope)]? = nil) -> [LaunchItem] {
        inspect(context: context, roots: roots, runner: { _ in LaunchctlResult(status: 0, output: "") }).items
    }

    /// Only reads. launchctl is asked for its record of disabled services, nothing else.
    static func inspect(context: ScanContext = ScanContext(), roots: [(URL, LaunchItem.Scope)]? = nil,
                        runner: @escaping Runner = runLaunchctl,
                        actionReason: (URL) -> String? = { SafetyGuard.reason($0) }) -> StartupReport {
        let places: [(URL, LaunchItem.Scope)] = roots ?? [
            (FS.library.appendingPathComponent("LaunchAgents"), .user),
            (URL(fileURLWithPath: "/Library/LaunchAgents"), .allUsers),
            (URL(fileURLWithPath: "/Library/LaunchDaemons"), .daemon),
        ]
        context.describeScope(AppLanguage.text("ملفات خدمات بدء التشغيل للمستخدم والجهاز.", "User and machine startup-service files."), paths: places.map { $0.0 })
        var report = StartupReport()
        let userRecord = disabledRecord(domain: "gui/\(getuid())", runner: runner)
        let systemRecord = disabledRecord(domain: "system", runner: runner)
        report.launchdStateKnown = userRecord != nil && systemRecord != nil
        for (dir, scope) in places {
            guard !context.isCancelled else { break }
            context.setPhase(AppLanguage.text("براجع خدمات ", "Reviewing services for ") + AppLanguage.localized(scope.rawValue))
            // Both per-user and shared LaunchAgents run in this login session; daemons use system.
            let record = (scope == .daemon ? systemRecord : userRecord) ?? [:]
            var files = FS.children(dir, context: context, optional: true).filter { $0.pathExtension == "plist" }
            if files.count > maxFilesPerFolder {
                report.limitReached = true
                files = Array(files.sorted { $0.path < $1.path }.prefix(maxFilesPerFolder))
            }
            for url in files {
                guard !context.isCancelled else { break }
                context.visit()
                // Identity comes first, so the move later refuses a file changed after this read.
                guard let snapshot = try? FileSnapshot.read(url) else {
                    report.problems.append(.init(url: url, scope: scope, reason: AppLanguage.text("مقدرناش نقرا الملف", "Could not read file")))
                    continue
                }
                if snapshot.isSymbolicLink {
                    report.problems.append(.init(url: url, scope: scope, reason: AppLanguage.text("رابط رمزي، فمش بنتابعه", "Symbolic link, not followed")))
                    continue
                }
                guard snapshot.isRegularFile, snapshot.size <= maxPlistBytes else {
                    report.problems.append(.init(url: url, scope: scope, reason: AppLanguage.text("مش ملف عادي أو أكبر من الحد", "Not a regular file or exceeds the limit")))
                    continue
                }
                let dict: [String: Any]
                do {
                    guard let parsed = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), options: [], format: nil) as? [String: Any] else {
                        throw CocoaError(.propertyListReadCorrupt)
                    }
                    dict = parsed
                } catch {
                    context.record(url, error: error)
                    report.problems.append(.init(url: url, scope: scope, reason: AppLanguage.text("ملف تالف أو مقدرناش نقراه", "File corrupt or unreadable")))
                    continue
                }
                report.items.append(item(url: url, scope: scope, dict: dict, snapshot: snapshot, record: record,
                                         context: context, actionReason: actionReason))
            }
        }
        return report
    }

    private static func item(url: URL, scope: LaunchItem.Scope, dict: [String: Any], snapshot: FileSnapshot,
                             record: [String: Bool], context: ScanContext, actionReason: (URL) -> String?) -> LaunchItem {
        let label = dict["Label"] as? String ?? url.deletingPathExtension().lastPathComponent
        let program = dict["Program"] as? String
            ?? (dict["ProgramArguments"] as? [String])?.first
            ?? dict["BundleProgram"] as? String
            ?? noProgram
        var triggers: [String] = []
        if dict["StartInterval"] != nil || dict["StartCalendarInterval"] != nil { triggers.append(AppLanguage.text("بمواعيد", "On schedule")) }
        if dict["WatchPaths"] != nil || dict["QueueDirectories"] != nil { triggers.append(AppLanguage.text("لما ملف يتغير", "On file changes")) }
        if dict["Sockets"] != nil || dict["MachServices"] != nil { triggers.append(AppLanguage.text("عند الطلب", "On demand")) }
        let override = record[label]
        var reason: String?
        if scope == .user {
            if label.lowercased().hasPrefix("com.apple.") { reason = AppLanguage.text("خدمة من Apple", "Apple service") }
            else { reason = actionReason(url) }
        }
        return LaunchItem(
            item: CleanItem(url: url, size: FS.size(of: url, context: context), modified: FS.modified(url), detail: label, recommended: false, snapshot: snapshot),
            label: label, program: program, scope: scope,
            disabled: override ?? (dict["Disabled"] as? Bool ?? false),
            runAtLoad: dict["RunAtLoad"] as? Bool ?? false,
            keepAlive: (dict["KeepAlive"] as? Bool) ?? (dict["KeepAlive"] is [String: Any]),
            triggers: triggers,
            programState: programState(program),
            owner: owner(program: program, dict: dict),
            disabledByLaunchd: override,
            signer: ProgramSigner.read(program),
            blockReason: reason)
    }

    private static func programState(_ program: String) -> LaunchItem.ProgramState {
        guard program.hasPrefix("/") else { return .unknown }
        var value = stat()
        if lstat(program, &value) == 0 { return .exists }
        return errno == ENOENT || errno == ENOTDIR ? .missing : .unknown
    }

    private static func owner(program: String, dict: [String: Any]) -> String? {
        if program.hasPrefix("/"), let app = program.split(separator: "/").first(where: { $0.hasSuffix(".app") }) {
            return String(app.dropLast(4))
        }
        return (dict["AssociatedBundleIdentifiers"] as? [String])?.first
            ?? dict["AssociatedBundleIdentifiers"] as? String
    }

    /// Nil means launchctl could not answer, which is different from an empty record.
    private static func disabledRecord(domain: String, runner: Runner) -> [String: Bool]? {
        guard let result = runner(["print-disabled", domain]), result.status == 0 else { return nil }
        return parseDisabled(result.output)
    }

    static func parseDisabled(_ output: String) -> [String: Bool] {
        var record: [String: Bool] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.components(separatedBy: "=>")
            guard parts.count == 2 else { continue }
            let label = parts[0].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            switch parts[1].trimmingCharacters(in: .whitespaces) {
            case "disabled", "true": record[label] = true
            case "enabled", "false": record[label] = false
            default: break
            }
        }
        return record
    }

    /// Stops a user agent before its plist goes to the Trash.
    static func bootout(_ url: URL) {
        _ = runLaunchctl(["bootout", "gui/\(getuid())", url.path])
    }

    /// Returns a message when the service is still loaded afterwards, because the Trash move itself would not stop it.
    static func stopBeforeTrash(url: URL, label: String, runner: Runner = runLaunchctl) -> String? {
        let domain = "gui/\(getuid())"
        _ = runner(["bootout", domain, url.path])
        guard let check = runner(["print", domain + "/" + label]) else {
            return AppLanguage.text("مقدرناش نتأكد إن \(label) وقف؛ ممكن يفضل شغال لحد تسجيل الخروج.", "Could not confirm \(label) stopped. It may remain active until logout.")
        }
        return check.status == 0 ? AppLanguage.text("خدمة \(label) لسه شغالة بعد أمر الإيقاف؛ ممكن تفضل شغالة لحد تسجيل الخروج.", "\(label) remains active after the stop command. It may persist until logout.") : nil
    }

    /// Bounded, so a stuck launchctl cannot hold a scan or a move forever.
    static let runLaunchctl: Runner = { arguments in
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: timer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        guard process.terminationReason == .exit else { return nil }
        return LaunchctlResult(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }

    /// Items registered through the app itself live only in that system pane.
    @discardableResult
    static func openSystemSettings() -> Bool {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") else { return false }
        return NSWorkspace.shared.open(url)
    }
}

/// Collects warnings from the Trash worker for the view to show afterwards.
final class StartupStopLog: @unchecked Sendable {
    private let lock = NSLock()
    private var messages: [String] = []
    func add(_ message: String) { lock.lock(); messages.append(message); lock.unlock() }
    func drain() -> [String] { lock.lock(); defer { messages = []; lock.unlock() }; return messages }
}
