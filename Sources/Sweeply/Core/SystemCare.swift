// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation

/// One protection macOS already has, and whether it is on. Reading never changes a setting.
struct ProtectionCheck: Identifiable, Sendable, Equatable {
    enum Kind: String, CaseIterable, Sendable {
        case fileVault, firewall, gatekeeper, integrity, malwareData, updates, screenLock, automaticLogin, remoteAccess
    }
    enum State: Sendable, Equatable { case good, attention, unknown }

    let kind: Kind
    let state: State
    /// A version, date or name shown with the result.
    var value: String?
    var id: String { kind.rawValue }

    var title: String {
        switch kind {
        case .fileVault: AppLanguage.text("تشفير القرص", "Disk encryption")
        case .firewall: AppLanguage.text("جدار الحماية", "Firewall")
        case .gatekeeper: AppLanguage.text("فحص التطبيقات قبل فتحها", "App checks before opening")
        case .integrity: AppLanguage.text("حماية ملفات النظام", "System file protection")
        case .malwareData: AppLanguage.text("حماية Apple من البرامج الضارة", "Apple malware protection")
        case .updates: AppLanguage.text("تحديثات الأمان التلقائية", "Automatic security updates")
        case .screenLock: AppLanguage.text("قفل الشاشة", "Screen lock")
        case .automaticLogin: AppLanguage.text("الدخول من غير باسورد", "Automatic login")
        case .remoteAccess: AppLanguage.text("الدخول من جهاز تاني", "Remote access")
        }
    }

    var detail: String {
        if state == .unknown { return AppLanguage.text("مقدرناش نقرا الحالة. افتح الإعدادات وراجعها.", "Could not read the status. Check it in Settings.") }
        let good = state == .good
        switch kind {
        case .fileVault:
            return good ? AppLanguage.text("شغال: محدش يقدر يقرا ملفاتك من غير الباسورد.", "On. Nobody can read your files without the password.")
                : AppLanguage.text("مقفول: لو الجهاز ضاع، ملفاتك تتقري.", "Off. If this Mac is lost, its files can be read.")
        case .firewall:
            return good ? AppLanguage.text("شغال: بيمنع الاتصالات الداخلة اللي مطلبتهاش.", "On. It blocks incoming connections you did not ask for.")
                : AppLanguage.text("مقفول: شغّله لو بتستخدم شبكات عامة.", "Off. Turn it on if you use public networks.")
        case .gatekeeper:
            return good ? AppLanguage.text("شغال: بيتأكد من مصدر أي تطبيق جديد.", "On. It verifies where each new app comes from.")
                : AppLanguage.text("مقفول: أي تطبيق يقدر يفتح من غير فحص.", "Off. Any app can open without a check.")
        case .integrity:
            return good ? AppLanguage.text("شغالة: مفيش برنامج يقدر يغيّر ملفات النظام.", "On. No program can change system files.")
                : AppLanguage.text("مقفولة أو متعدلة. بتتفتح من وضع الاسترداد.", "Off or customized. It is turned on from macOS Recovery.")
        case .malwareData:
            let when = value ?? ""
            return good ? AppLanguage.text("آخر تحديث للتعريفات: \(when)", "Definitions last updated: \(when)")
                : AppLanguage.text("التعريفات قديمة. آخر تحديث: \(when)", "Definitions are old. Last updated: \(when)")
        case .updates:
            return good ? AppLanguage.text("شغالة: تحديثات الأمان بتنزل لوحدها.", "On. Security updates install by themselves.")
                : AppLanguage.text("مش شغالة بالكامل. فعّلها من تحديث البرامج.", "Not fully on. Turn it on in Software Update.")
        case .screenLock:
            return good ? AppLanguage.text("الماك بيطلب الباسورد بعد قفل الشاشة.", "The password is required after the screen locks.")
                : AppLanguage.text("الماك مش بيطلب الباسورد بعد قفل الشاشة.", "No password is required after the screen locks.")
        case .automaticLogin:
            return good ? AppLanguage.text("مقفول: لازم باسورد عند تشغيل الماك.", "Off. A password is required when the Mac starts.")
                : AppLanguage.text("شغال: أي حد يشغّل الماك هيدخل على ملفاتك.", "On. Anyone who starts this Mac gets into your files.")
        case .remoteAccess:
            return good ? AppLanguage.text("مقفول: مفيش جهاز تاني يقدر يدخل على الماك.", "Off. No other device can sign in to this Mac.")
                : AppLanguage.text("مفتوح: \(value ?? ""). اقفله لو مش بتستخدمه.", "On: \(value ?? ""). Turn it off if you do not use it.")
        }
    }

    var symbol: String {
        switch kind {
        case .fileVault: "lock.laptopcomputer"
        case .firewall: "flame"
        case .gatekeeper: "checkmark.app"
        case .integrity: "cpu"
        case .malwareData: "ladybug"
        case .updates: "arrow.triangle.2.circlepath"
        case .screenLock: "lock.display"
        case .automaticLogin: "person.badge.key"
        case .remoteAccess: "network"
        }
    }

    /// The System Settings page that owns this protection. System file protection has none.
    var settings: URL? {
        let page: String
        switch kind {
        case .fileVault: page = "com.apple.settings.PrivacySecurity.extension?FileVault"
        case .firewall: page = "com.apple.Network-Settings.extension?Firewall"
        case .gatekeeper: page = "com.apple.settings.PrivacySecurity.extension?Security"
        case .integrity: return nil
        case .malwareData, .updates: page = "com.apple.Software-Update-Settings.extension"
        case .screenLock: page = "com.apple.Lock-Screen-Settings.extension"
        case .automaticLogin: page = "com.apple.Users-Groups-Settings.extension"
        case .remoteAccess: page = "com.apple.Sharing-Settings.extension"
        }
        return URL(string: "x-apple.systempreferences:" + page)
    }
}

/// Runs Apple's own command-line tools. Each call is bounded, so a stuck tool cannot hold the screen.
enum SystemCommand {
    struct Result: Sendable, Equatable { let status: Int32; let output: String }
    typealias Runner = @Sendable (String, [String]) -> Result?

    static let run: Runner = { path, arguments in
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        // sysadminctl answers on standard error.
        process.standardError = pipe
        do { try process.run() } catch { return nil }
        let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 10, execute: timer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        guard process.terminationReason == .exit else { return nil }
        return Result(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }
}

enum ProtectionReader {
    /// Apple refreshes its malware definitions every few weeks.
    static let staleDays = 90.0

    static func read(run: SystemCommand.Runner = SystemCommand.run,
                     plist: (String) -> [String: Any]? = { NSDictionary(contentsOfFile: $0) as? [String: Any] },
                     modified: (String) -> Date? = { FS.modified(URL(fileURLWithPath: $0)) }, now: Date = Date()) -> [ProtectionCheck] {
        func state(_ path: String, _ arguments: [String], good: [String], bad: [String]) -> ProtectionCheck.State {
            guard let output = run(path, arguments)?.output.lowercased() else { return .unknown }
            // The problem wins, so "enabled (custom configuration)" is never read as fine.
            if bad.contains(where: output.contains) { return .attention }
            return good.contains(where: output.contains) ? .good : .unknown
        }
        func flag(_ value: Any?) -> Bool? { (value as? NSNumber)?.boolValue }

        let updates = plist("/Library/Preferences/com.apple.SoftwareUpdate.plist")
        // A missing key means the user never changed macOS's own default, which is on.
        let automatic = updates.map { values in
            ["AutomaticCheckEnabled", "CriticalUpdateInstall", "ConfigDataInstall"].allSatisfy { flag(values[$0]) ?? true }
        }
        let login = plist("/Library/Preferences/com.apple.loginwindow.plist")
        let definitions = ["/Library/Apple/System/Library/CoreServices/XProtect.bundle/Contents/Info.plist",
                           "/var/protected/xprotect/XProtect.bundle/Contents/Info.plist"].compactMap(modified).max()
        let services = run("/bin/launchctl", ["print-disabled", "system"]).flatMap { $0.status == 0 ? LoginItemsService.parseDisabled($0.output) : nil }
        let open = [("com.openssh.sshd", "SSH"), ("com.apple.screensharing", "Screen Sharing"), ("com.apple.RemoteDesktop.agent", "Remote Management")]
            .filter { services?[$0.0] == false }.map(\.1)

        return [
            .init(kind: .fileVault, state: state("/usr/bin/fdesetup", ["status"], good: ["filevault is on"], bad: ["filevault is off"])),
            .init(kind: .firewall, state: state("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"], good: ["state = 1", "state = 2"], bad: ["state = 0"])),
            .init(kind: .gatekeeper, state: state("/usr/sbin/spctl", ["--status"], good: ["assessments enabled"], bad: ["assessments disabled"])),
            .init(kind: .integrity, state: state("/usr/bin/csrutil", ["status"], good: ["status: enabled"], bad: ["status: disabled", "custom configuration"])),
            .init(kind: .malwareData, state: definitions.map { now.timeIntervalSince($0) <= staleDays * 86_400 ? .good : .attention } ?? .unknown,
                  value: definitions?.formatted(.dateTime.day().month().year().locale(AppLanguage.locale))),
            .init(kind: .updates, state: automatic.map { $0 ? .good : .attention } ?? .unknown),
            .init(kind: .screenLock, state: state("/usr/sbin/sysadminctl", ["-screenLock", "status"], good: ["immediate", "seconds"], bad: ["screenlock is off"])),
            .init(kind: .automaticLogin, state: login.map { ($0["autoLoginUser"] as? String)?.isEmpty == false ? .attention : .good } ?? .unknown),
            .init(kind: .remoteAccess, state: services == nil ? .unknown : open.isEmpty ? .good : .attention, value: open.joined(separator: ", ")),
        ]
    }
}

/// Upkeep that fixes one named problem. Nothing here runs on a schedule or by itself.
enum UpkeepTask: String, CaseIterable, Identifiable, Sendable {
    case dns, spotlight, quickLook, finder, dock, menuBar

    enum Outcome: Sendable, Equatable { case done, cancelled, failed(String) }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dns: AppLanguage.text("مسح ذاكرة عناوين المواقع", "Clear the DNS cache")
        case .spotlight: AppLanguage.text("إعادة بناء فهرس البحث", "Rebuild the Spotlight index")
        case .quickLook: AppLanguage.text("مسح كاش المعاينة السريعة", "Clear the Quick Look cache")
        case .finder: AppLanguage.text("إعادة تشغيل Finder", "Restart Finder")
        case .dock: AppLanguage.text("إعادة تشغيل Dock", "Restart the Dock")
        case .menuBar: AppLanguage.text("إعادة تشغيل شريط القوائم", "Restart the menu bar")
        }
    }

    /// The problem it helps with, so nobody runs it for no reason.
    var purpose: String {
        switch self {
        case .dns: AppLanguage.text("لو موقع مش بيفتح والنت شغال عادي.", "When a site will not open although the internet works.")
        case .spotlight: AppLanguage.text("لو البحث مش بيلاقي ملفات موجودة. بياخد وقت، والبحث بيبقى ناقص لحد ما يخلص.", "When search misses files that exist. It takes a while, and search is incomplete until it ends.")
        case .quickLook: AppLanguage.text("لو معاينة الملفات فاضية أو قديمة.", "When file previews are blank or out of date.")
        case .finder: AppLanguage.text("لو Finder معلّق أو سطح المكتب مش بيستجيب.", "When Finder is stuck or the desktop does not respond.")
        case .dock: AppLanguage.text("لو Dock أو التنقل بين الشاشات معلّق.", "When the Dock or Mission Control is stuck.")
        case .menuBar: AppLanguage.text("لو أيقونات شريط القوائم اختفت أو علّقت.", "When menu bar icons are missing or stuck.")
        }
    }

    /// Asked before running, only where something the user is doing could be interrupted.
    var warning: String? {
        switch self {
        case .spotlight: AppLanguage.text("الماك هيفهرس الملفات من الأول. ده بيشغّل المعالج لفترة، فاعمله وقت ما تكون فاضي.", "Your Mac indexes every file again. This keeps the processor busy for a while, so choose a quiet time.")
        case .finder: AppLanguage.text("نوافذ Finder هتقفل وتفتح تاني، وأي نسخ أو نقل شغال فيه هيقف.", "Finder windows close and reopen, and any copy or move in progress stops.")
        case .dns, .quickLook, .dock, .menuBar: nil
        }
    }

    var symbol: String {
        switch self {
        case .dns: "globe"
        case .spotlight: "magnifyingglass"
        case .quickLook: "eye"
        case .finder: "folder"
        case .dock: "dock.rectangle"
        case .menuBar: "menubar.rectangle"
        }
    }

    var needsAdministrator: Bool { self == .dns || self == .spotlight }

    /// Fixed commands with fixed arguments. Nothing the user or a file supplies reaches them.
    var commands: [[String]] {
        switch self {
        case .dns: [["/usr/bin/dscacheutil", "-flushcache"], ["/usr/bin/killall", "-HUP", "mDNSResponder"]]
        case .spotlight: [["/usr/bin/mdutil", "-E", "/"]]
        case .quickLook: [["/usr/bin/qlmanage", "-r", "cache"], ["/usr/bin/qlmanage", "-r"]]
        case .finder: [["/usr/bin/killall", "Finder"]]
        case .dock: [["/usr/bin/killall", "Dock"]]
        case .menuBar: [["/usr/bin/killall", "SystemUIServer", "ControlCenter"]]
        }
    }

    var script: String { commands.map { $0.map(AdminTrash.shellQuote).joined(separator: " ") }.joined(separator: " && ") }

    @MainActor
    func run(runner: @escaping SystemCommand.Runner = SystemCommand.run, authorize: ((String) -> Outcome)? = nil) async -> Outcome {
        if needsAdministrator { return (authorize ?? Self.authenticate)(script) }
        let commands = commands
        return await Task.detached(priority: .userInitiated) {
            for command in commands {
                guard let result = runner(command[0], Array(command.dropFirst())) else { return .failed(AppLanguage.text("الأمر ما اشتغلش.", "The command could not run.")) }
                guard result.status == 0 else { return .failed(result.output.trimmingCharacters(in: .whitespacesAndNewlines)) }
            }
            return .done
        }.value
    }

    /// macOS shows its own password window. Sweeply never sees the password.
    @MainActor
    private static func authenticate(_ script: String) -> Outcome {
        let prompt = AppLanguage.text("محتاجين موافقتك علشان ننفّذ أمر الصيانة ده.", "Sweeply needs your permission to run this maintenance command.")
        let source = "do shell script \(AdminTrash.appleQuote(script)) with prompt \(AdminTrash.appleQuote(prompt)) with administrator privileges"
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return .failed(AppLanguage.text("تعذر تجهيز أمر النظام.", "Could not prepare the system command.")) }
        script.executeAndReturnError(&error)
        guard let error else { return .done }
        if (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue == -128 { return .cancelled }
        return .failed(error[NSAppleScript.errorMessage] as? String ?? AppLanguage.text("الأمر ما اشتغلش.", "The command could not run."))
    }
}
