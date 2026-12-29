// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Darwin
import Foundation
import Combine

struct ManagedProcessSnapshot: Identifiable, Sendable, Equatable {
    let pid: Int32
    let startSeconds: UInt64
    let startMicroseconds: UInt64
    let uid: uid_t
    let parentPID: Int32
    let parentName: String?
    let path: String
    let appName: String?
    let bundleID: String?
    let userFacing: Bool
    var id: String { "\(pid):\(startSeconds):\(startMicroseconds)" }
    var name: String { URL(fileURLWithPath: path).lastPathComponent }
    func matches(_ other: Self) -> Bool {
        pid == other.pid && startSeconds == other.startSeconds && startMicroseconds == other.startMicroseconds
            && uid == other.uid && path == other.path && parentPID == other.parentPID
            && userFacing == other.userFacing && bundleID == other.bundleID
    }
}

struct ProcessGuidance: Sendable, Equatable {
    enum Action: Sendable, Equatable { case protectedProcess, quitApplication, stopWorker }
    let badge: String
    let description: String
    let impact: String
    let action: Action
}

enum ManualProcessPolicy {
    static let protectedNames: Set<String> = ["WindowServer", "kernel_task", "launchd", "loginwindow", "Dock", "Finder", "SystemUIServer", "sudo", "su", "login", "sshd", "zsh", "bash", "sh", "fish", "tcsh"]
    static let systemRoots = ["/System/", "/usr/bin/", "/usr/sbin/", "/usr/libexec/", "/bin/", "/sbin/", "/Library/Apple/", "/Library/PrivilegedHelperTools/"]

    static func guidance(_ p: ManagedProcessSnapshot, currentUID: uid_t = getuid(), ownPID: Int32 = getpid()) -> ProcessGuidance {
        func blocked(_ why: String) -> ProcessGuidance {
            .init(badge: AppLanguage.text("محمية — سيبها", "Protected — preserve"), description: why,
                  impact: AppLanguage.text("الإغلاق من هنا غير متاح لحماية النظام أو البرنامج التابع له. دي مش توصية إنك توقفها بأداة تانية.", "Closing here is unavailable to protect the system or parent app. This is not a recommendation to stop it with another tool."), action: .protectedProcess)
        }
        guard p.pid > 1, p.pid != ownPID, p.bundleID != "app.sweeply.Sweeply" else { return blocked(AppLanguage.text("عملية أساسية أو التطبيق نفسه؛ استخدم زر إنهاء التطبيق المخصص.", "A core process or Sweeply itself. Use the app's dedicated Quit button.")) }
        guard currentUID != 0, p.uid == currentUID, p.uid != 0 else { return blocked(AppLanguage.text("العملية تخص النظام أو مستخدم تاني.", "This process belongs to the system or another user.")) }
        guard p.path.hasPrefix("/"), !p.path.contains("/../"), !p.path.contains("/./"), !p.path.hasSuffix("/.."),
              !protectedNames.contains(p.name), !systemRoots.contains(where: { p.path.hasPrefix($0) }) else {
            return blocked(p.name == "WindowServer" ? AppLanguage.text("دي مسؤولة عن عرض واجهة الماك؛ إيقافها ممكن يقفل الجلسة.", "This process displays the Mac interface. Stopping it may end your session.") : AppLanguage.text("عملية نظام أو جلسة دخول، مش مهمة تنظيف.", "A system or login process, unrelated to cleanup."))
        }
        if p.userFacing {
            return .init(badge: AppLanguage.text("برنامج مفتوح", "Open app"), description: p.appName.map { AppLanguage.text("دي عملية برنامج \($0).", "A process belonging to \($0).") } ?? AppLanguage.text("دي عملية برنامج مفتوح.", "A process belonging to an open app."),
                         impact: AppLanguage.text("احفظ شغلك الأول. هنطلب منه يقفل بالطريقة العادية؛ ممكن يسألك عن حفظ ملفات.", "Save your work first. A normal quit request may ask you to save files."), action: .quitApplication)
        }
        if p.path.contains(".app/") || p.path.hasPrefix("/Library/") || p.path.hasPrefix("/usr/") && !p.path.hasPrefix("/usr/local/") {
            return blocked(AppLanguage.text("مكوّن تابع لبرنامج أو خدمة. اقفله من البرنامج الأصلي بدل إيقاف المكوّن لوحده.", "An app or service component. Quit it from its parent app."))
        }
        let name = p.name.lowercased()
        let description: String
        let impact: String
        if ["ffmpeg", "ffprobe"].contains(name) {
            description = AppLanguage.text("الاسم يشير لأداة معالجة فيديو وصوت؛ ممكن تكون بتصدّر شغلك دلوقتي.", "The name suggests an audio or video processor. It may be exporting your work.")
            impact = AppLanguage.text("إغلاقها ممكن يوقف التصدير ويخلّف ملف غير مكتمل. اقفلها بس لو متأكد إن المهمة مش محتاجها.", "Quitting may interrupt an export and leave an incomplete file. Stop only if you no longer need that task.")
        } else if name == "node" || name == "nodejs" || name.hasPrefix("python") || ["ruby", "java", "php", "dotnet"].contains(name) {
            description = AppLanguage.text("محرك لتشغيل برامج أو خادم أو أدوات برمجة. الاسم لوحده مش بيحدد المهمة.", "A runtime for apps, servers, or developer tools. Its name alone does not identify its task.")
            impact = AppLanguage.text("راجع المسار والعملية الأب؛ الإغلاق ممكن يوقف خادم أو مهمة شغالة.", "Review its path and parent process. Quitting may stop a server or active task.")
        } else if name.contains("headless") || name == "chromium" || name == "playwright" {
            description = AppLanguage.text("الاسم يشير لمتصفح في الخلفية؛ ممكن يكون بيشغّل اختبارات أو بيجهز صور وفيديو.", "The name suggests a background browser. It may run tests or prepare images and video.")
            impact = AppLanguage.text("الإغلاق ممكن يقطع المهمة اللي شغّلت المتصفح. راجع البرنامج الأب الأول.", "Quitting may interrupt the task that started the browser. Review its parent app first.")
        } else {
            description = AppLanguage.text("عملية خلفية؛ معندناش دليل كافي نقول إنها غير مهمة.", "A background process without sufficient evidence to classify it as unnecessary.")
            impact = AppLanguage.text("راجع المسار والعملية الأب قبل الإغلاق؛ ممكن تكون بتنفّذ شغل محتاجه.", "Review its path and parent before quitting. It may be doing work you need.")
        }
        return .init(badge: AppLanguage.text("راجع قبل الإغلاق", "Review before closing"), description: description, impact: impact, action: .stopWorker)
    }
}

enum ManagedProcessInspector {
    @MainActor static func snapshot(_ pid: Int32) -> ManagedProcessSnapshot? {
        guard pid > 0, let before = ProcessInspector.info(pid), let path = ProcessInspector.path(pid) else { return nil }
        var bsd = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, Int32(MemoryLayout<proc_bsdinfo>.size)) == MemoryLayout<proc_bsdinfo>.size,
              bsd.pbi_start_tvsec == before.startSeconds, bsd.pbi_start_tvusec == before.startMicroseconds,
              bsd.pbi_uid == before.uid, bsd.pbi_ppid <= UInt32(Int32.max) else { return nil }
        let app = NSRunningApplication(processIdentifier: pid)
        let parent = Int32(bsd.pbi_ppid)
        let parentName = NSRunningApplication(processIdentifier: parent)?.localizedName ?? ProcessInspector.path(parent).map { URL(fileURLWithPath: $0).lastPathComponent }
        guard let after = ProcessInspector.info(pid), before.startSeconds == after.startSeconds,
              before.startMicroseconds == after.startMicroseconds, before.uid == after.uid,
              ProcessInspector.path(pid) == path else { return nil }
        return .init(pid: pid, startSeconds: before.startSeconds, startMicroseconds: before.startMicroseconds,
                     uid: before.uid, parentPID: parent, parentName: parentName, path: path,
                     appName: app?.localizedName, bundleID: app?.bundleIdentifier,
                     userFacing: app.map { $0.activationPolicy != .prohibited } ?? false)
    }
}

@MainActor struct ManualProcessSystem {
    var inspect: (Int32) -> ManagedProcessSnapshot? = { ManagedProcessInspector.snapshot($0) }
    var absent: (Int32) -> Bool = { ProcessInspector.isAbsent($0) }
    var signal: (Int32, Int32) -> Int32 = { Darwin.kill($0, $1) }
    var quitApplication: (ManagedProcessSnapshot) -> Bool = { target in
        guard let app = NSRunningApplication(processIdentifier: target.pid), app.activationPolicy != .prohibited,
              app.bundleIdentifier == target.bundleID,
              app.executableURL?.path == target.path else { return false }
        return app.terminate()
    }
    var sleep: (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    var currentUID = getuid()
    var ownPID = getpid()
}

struct ManualProcessResult: Equatable {
    let outcome: RunawayOutcome
    var detail: String
}

@MainActor enum ManualProcessStopper {
    static func stop(_ target: ManagedProcessSnapshot, system: ManualProcessSystem) async -> ManualProcessResult {
        func refused(_ message: String) -> ManualProcessResult { .init(outcome: .refused, detail: message) }
        let original = ManualProcessPolicy.guidance(target, currentUID: system.currentUID, ownPID: system.ownPID)
        guard original.action != .protectedProcess else { return refused(original.description) }
        guard let fresh = system.inspect(target.pid) else {
            if system.absent(target.pid) { return .init(outcome: .stopped, detail: AppLanguage.text("العملية كانت خرجت لوحدها قبل طلب الإغلاق.", "The process had already exited before the quit request.")) }
            return refused(AppLanguage.text("مقدرناش نقرأ هوية العملية؛ حدّث القائمة وراجع من جديد.", "Could not read process identity. Refresh and review again."))
        }
        guard target.matches(fresh) else { return refused(AppLanguage.text("هوية العملية أو مالكها أو مسارها اتغير؛ حدّث القائمة وراجع من جديد.", "Process identity, owner, or path changed. Refresh and review again.")) }
        let now = ManualProcessPolicy.guidance(fresh, currentUID: system.currentUID, ownPID: system.ownPID)
        guard now.action == original.action else { return refused(AppLanguage.text("نوع العملية اتغير قبل التنفيذ.", "Process type changed before execution.")) }
        // No suspension between the final kernel/app identity check and the single request.
        if original.action == .quitApplication {
            guard system.quitApplication(fresh) else {
                if system.absent(target.pid) { return .init(outcome: .stopped, detail: AppLanguage.text("البرنامج خرج قبل وصول طلب الإغلاق.", "The app exited before receiving the quit request.")) }
                return .init(outcome: .failed, detail: AppLanguage.text("البرنامج ما قبلش طلب الإغلاق. مفيش إغلاق بالقوة.", "The app refused the quit request. No force quit was attempted."))
            }
        } else if system.signal(target.pid, SIGTERM) != 0 {
            let code = errno
            return .init(outcome: code == ESRCH ? .stopped : .failed,
                         detail: code == ESRCH ? AppLanguage.text("العملية قفلت قبل وصول الطلب.", "The process exited before receiving the request.") : String(cString: strerror(code)))
        }
        for _ in 0..<10 {
            await system.sleep(0.5)
            if let current = system.inspect(target.pid) {
                if current.id != target.id { return .init(outcome: .stopped, detail: AppLanguage.text("العملية الأصلية خرجت. أي نسخة جديدة محتاجة مراجعة جديدة.", "The original process exited. Any replacement needs a new review.")) }
            } else if system.absent(target.pid) {
                return .init(outcome: .stopped, detail: AppLanguage.text("اتأكدنا إن العملية خرجت. مفيش إغلاق بالقوة أو حذف ملفات.", "Process exit verified. No force quit or file deletion was performed."))
            } else { return .init(outcome: .unverified, detail: AppLanguage.text("بعتنا الطلب، لكن تعذّر التأكد من الخروج. مفيش إعادة محاولة تلقائية.", "Request sent, but exit could not be verified. Automatic retry is unavailable.")) }
        }
        return .init(outcome: original.action == .quitApplication ? .quitRequested : .didNotExit,
                     detail: original.action == .quitApplication ? AppLanguage.text("طلبنا من البرنامج يقفل؛ ممكن يكون مستني ردك على حفظ ملفات. راجعه بنفسك.", "The app was asked to quit. It may be waiting for you to save files. Check the app.") : AppLanguage.text("بعتنا طلب إيقاف عادي مرة واحدة، لكن العملية لسه موجودة. مفيش تصعيد لإغلاق بالقوة.", "One normal quit request was sent, but the process remains. No force-quit escalation occurs."))
    }
}

@MainActor final class ManualProcessController: ObservableObject {
    @Published private(set) var actingID: String?
    @Published private(set) var result: ManualProcessResult?
    private let log: ProcessActionLog
    private let system: ManualProcessSystem
    init(log: ProcessActionLog = .shared, system: ManualProcessSystem? = nil) { self.log = log; self.system = system ?? .init() }
    func clearResult() { if actingID == nil { result = nil } }
    func stop(_ target: ManagedProcessSnapshot, cpu: Double) async {
        guard actingID == nil else { return }
        actingID = target.id
        var answer = await ManualProcessStopper.stop(target, system: system)
        let record = ProcessActionRecord(id: UUID(), date: Date(), name: target.userFacing ? (target.appName ?? target.name) : target.name, path: target.path,
            pid: target.pid, automatic: false, shareBefore: max(cpu, 0) / 100, highMinutes: 0,
            outcome: answer.outcome, detail: AppLanguage.text("طلب يدوي. ", "Manual request. ") + answer.detail)
        let log = log
        do { try await Task.detached { try log.append(record) }.value }
        catch { answer.detail += AppLanguage.text("\nتعذّر حفظ النتيجة في السجل: ", "\nCould not save the result to History: ") + error.localizedDescription }
        result = answer
        actingID = nil
    }
}

struct ManagedProcessRow: Identifiable, Sendable {
    let usage: ProcessUsage
    let snapshot: ManagedProcessSnapshot?
    var id: String { snapshot?.id ?? "unreadable:\(usage.id)" }
    var name: String {
        guard let p = snapshot else { return usage.name }
        return p.userFacing ? (p.appName ?? p.name) : p.name
    }
}
