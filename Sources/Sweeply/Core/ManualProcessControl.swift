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
            .init(badge: "محمية — سيبها", description: why,
                  impact: "الإغلاق من هنا غير متاح لحماية النظام أو البرنامج التابع له. دي مش توصية إنك توقفها بأداة تانية.", action: .protectedProcess)
        }
        guard p.pid > 1, p.pid != ownPID, p.bundleID != "app.sweeply.Sweeply" else { return blocked("عملية أساسية أو التطبيق نفسه؛ استخدم زر إنهاء التطبيق المخصص.") }
        guard currentUID != 0, p.uid == currentUID, p.uid != 0 else { return blocked("العملية تخص النظام أو مستخدم تاني.") }
        guard p.path.hasPrefix("/"), !p.path.contains("/../"), !p.path.contains("/./"), !p.path.hasSuffix("/.."),
              !protectedNames.contains(p.name), !systemRoots.contains(where: { p.path.hasPrefix($0) }) else {
            return blocked(p.name == "WindowServer" ? "دي مسؤولة عن عرض واجهة الماك؛ إيقافها ممكن يقفل الجلسة." : "عملية نظام أو جلسة دخول، مش مهمة تنظيف.")
        }
        if p.userFacing {
            return .init(badge: "برنامج مفتوح", description: p.appName.map { "دي عملية برنامج \($0)." } ?? "دي عملية برنامج مفتوح.",
                         impact: "احفظ شغلك الأول. هنطلب منه يقفل بالطريقة العادية؛ ممكن يسألك عن حفظ ملفات.", action: .quitApplication)
        }
        if p.path.contains(".app/") || p.path.hasPrefix("/Library/") || p.path.hasPrefix("/usr/") && !p.path.hasPrefix("/usr/local/") {
            return blocked("مكوّن تابع لبرنامج أو خدمة. اقفله من البرنامج الأصلي بدل إيقاف المكوّن لوحده.")
        }
        let name = p.name.lowercased()
        let description: String
        let impact: String
        if ["ffmpeg", "ffprobe"].contains(name) {
            description = "الاسم يشير لأداة معالجة فيديو وصوت؛ ممكن تكون بتصدّر شغلك دلوقتي."
            impact = "إغلاقها ممكن يوقف التصدير ويخلّف ملف غير مكتمل. اقفلها بس لو متأكد إن المهمة مش محتاجها."
        } else if name == "node" || name == "nodejs" || name.hasPrefix("python") || ["ruby", "java", "php", "dotnet"].contains(name) {
            description = "محرك لتشغيل برامج أو خادم أو أدوات برمجة. الاسم لوحده مش بيحدد المهمة."
            impact = "راجع المسار والعملية الأب؛ الإغلاق ممكن يوقف خادم أو مهمة شغالة."
        } else if name.contains("headless") || name == "chromium" || name == "playwright" {
            description = "الاسم يشير لمتصفح في الخلفية؛ ممكن يكون بيشغّل اختبارات أو بيجهز صور وفيديو."
            impact = "الإغلاق ممكن يقطع المهمة اللي شغّلت المتصفح. راجع البرنامج الأب الأول."
        } else {
            description = "عملية خلفية؛ معندناش دليل كافي نقول إنها غير مهمة."
            impact = "راجع المسار والعملية الأب قبل الإغلاق؛ ممكن تكون بتنفّذ شغل محتاجه."
        }
        return .init(badge: "راجع قبل الإغلاق", description: description, impact: impact, action: .stopWorker)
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
            if system.absent(target.pid) { return .init(outcome: .stopped, detail: "العملية كانت خرجت لوحدها قبل طلب الإغلاق.") }
            return refused("مقدرناش نقرأ هوية العملية؛ حدّث القائمة وراجع من جديد.")
        }
        guard target.matches(fresh) else { return refused("هوية العملية أو مالكها أو مسارها اتغير؛ حدّث القائمة وراجع من جديد.") }
        let now = ManualProcessPolicy.guidance(fresh, currentUID: system.currentUID, ownPID: system.ownPID)
        guard now.action == original.action else { return refused("نوع العملية اتغير قبل التنفيذ.") }
        // No suspension between the final kernel/app identity check and the single request.
        if original.action == .quitApplication {
            guard system.quitApplication(fresh) else {
                if system.absent(target.pid) { return .init(outcome: .stopped, detail: "البرنامج خرج قبل وصول طلب الإغلاق.") }
                return .init(outcome: .failed, detail: "البرنامج ما قبلش طلب الإغلاق. مفيش إغلاق بالقوة.")
            }
        } else if system.signal(target.pid, SIGTERM) != 0 {
            let code = errno
            return .init(outcome: code == ESRCH ? .stopped : .failed,
                         detail: code == ESRCH ? "العملية قفلت قبل وصول الطلب." : String(cString: strerror(code)))
        }
        for _ in 0..<10 {
            await system.sleep(0.5)
            if let current = system.inspect(target.pid) {
                if current.id != target.id { return .init(outcome: .stopped, detail: "العملية الأصلية خرجت. أي نسخة جديدة محتاجة مراجعة جديدة.") }
            } else if system.absent(target.pid) {
                return .init(outcome: .stopped, detail: "اتأكدنا إن العملية خرجت. مفيش إغلاق بالقوة أو حذف ملفات.")
            } else { return .init(outcome: .unverified, detail: "بعتنا الطلب، لكن تعذّر التأكد من الخروج. مفيش إعادة محاولة تلقائية.") }
        }
        return .init(outcome: original.action == .quitApplication ? .quitRequested : .didNotExit,
                     detail: original.action == .quitApplication ? "طلبنا من البرنامج يقفل؛ ممكن يكون مستني ردك على حفظ ملفات. راجعه بنفسك." : "بعتنا طلب إيقاف عادي مرة واحدة، لكن العملية لسه موجودة. مفيش تصعيد لإغلاق بالقوة.")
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
            outcome: answer.outcome, detail: "طلب يدوي. " + answer.detail)
        let log = log
        do { try await Task.detached { try log.append(record) }.value }
        catch { answer.detail += "\nتعذّر حفظ النتيجة في السجل: " + error.localizedDescription }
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
