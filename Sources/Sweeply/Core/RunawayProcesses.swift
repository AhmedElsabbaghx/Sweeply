import Foundation
import Darwin
import AppKit
import UserNotifications

// MARK: - Rules

/// When a background process counts as stuck, and how long we wait around a stop. All testable constants.
enum RunawayRules {
    /// Share of one logical core, averaged over each reading interval.
    static let cpuThreshold = 0.60
    /// At least this many consecutive high intervals (each one is two readings).
    static let minimumIntervals = 2
    /// After SIGTERM: how long we wait for the process to leave.
    static let exitWait: TimeInterval = 10
#if SWEEPLY_RUNAWAY_QA
    // QA builds only (-DSWEEPLY_RUNAWAY_QA): the same rules in seconds instead of minutes, so the UI can be tried.
    static let minimumDuration: TimeInterval = 20
    static let expectedInterval: TimeInterval = 5
    static let minimumGap: TimeInterval = 2
    static let autoStopAfter: TimeInterval = 40
    static let relaunchWait: TimeInterval = 4
#else
    /// The high use must last this long without a gap.
    static let minimumDuration: TimeInterval = 600
    /// HealthWatcher reads the process list every 5 minutes; we ride on that timer.
    static let expectedInterval: TimeInterval = 300
    /// Intervals shorter than this are too noisy to judge.
    static let minimumGap: TimeInterval = 30
    /// The optional automatic stop waits for this much continuous high use.
    static let autoStopAfter: TimeInterval = 1800
    /// How long after the exit before checking the relaunched copy.
    static let relaunchWait: TimeInterval = 20
#endif
    /// A longer gap (sleep, app paused) breaks the streak instead of being averaged in.
    static let maximumGap: TimeInterval = expectedInterval * 2
    static let calmWindow: TimeInterval = 5
    /// Processes we never stop, whatever their path says.
    static let neverStop: Set<String> = ["WindowServer", "kernel_task", "launchd", "loginwindow"]
    static let autoStopKey = "runawayAutoStopEnabled"
    static let healthWatchKey = "healthWatchEnabled"

    static var autoStopEnabled: Bool { UserDefaults.standard.bool(forKey: autoStopKey) }
}

// MARK: - Known background processes

/// A system helper that launchd starts again on its own when it is needed.
struct KnownProcess: Sendable, Equatable {
    let name: String
    /// Exact executable paths. Matching is by path, never by name alone.
    let paths: [String]
    let arabic: String
    let english: String
}

enum RunawayCatalog {
#if SWEEPLY_RUNAWAY_QA
    /// QA builds only: an owned test program, given by SWEEPLY_RUNAWAY_QA_BURNER, is allowed beside the real list.
    private static let qaBurner = ProcessInfo.processInfo.environment["SWEEPLY_RUNAWAY_QA_BURNER"]
    static let allowedRoots = ["/System/Library/", "/usr/libexec/"]
        + (qaBurner.map { [URL(fileURLWithPath: $0).deletingLastPathComponent().path + "/"] } ?? [])
    static let entries: [KnownProcess] = shipped + (qaBurner.map {
        [KnownProcess(name: URL(fileURLWithPath: $0).lastPathComponent, paths: [$0],
                      arabic: "برنامج تجربة بيستهلك المعالج، شغّلناه بنفسنا للاختبار.", english: "An owned CPU test program.")]
    } ?? [])
#else
    static let allowedRoots = ["/System/Library/", "/usr/libexec/"]
    static let entries = shipped
#endif
    private static let metadata = "/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/Metadata.framework/Versions/A/Support/"

    static let shipped: [KnownProcess] = [
        .init(name: "appstoreagent",
              paths: ["/System/Library/PrivateFrameworks/AppStoreDaemon.framework/Support/appstoreagent"],
              arabic: "بيتابع تحديثات وتنزيلات App Store في الخلفية.",
              english: "Checks App Store updates and downloads in the background."),
        .init(name: "mdworker_shared", paths: [metadata + "mdworker_shared"],
              arabic: "بيقرا محتوى الملفات علشان البحث في Spotlight.",
              english: "Reads file contents for Spotlight search."),
        .init(name: "mdworker", paths: [metadata + "mdworker"],
              arabic: "بيقرا محتوى الملفات علشان البحث في Spotlight.",
              english: "Reads file contents for Spotlight search."),
        .init(name: "corespotlightd", paths: [metadata + "corespotlightd"],
              arabic: "بيرتّب بيانات التطبيقات اللي بتظهر في بحث Spotlight.",
              english: "Indexes app data shown in Spotlight search."),
        .init(name: "photoanalysisd",
              paths: ["/System/Library/PrivateFrameworks/PhotoAnalysis.framework/Versions/A/Support/photoanalysisd"],
              arabic: "بيحلل الصور علشان الوشوش والذكريات في تطبيق Photos.",
              english: "Analyzes photos for faces and memories in Photos."),
        .init(name: "cloudd",
              paths: ["/System/Library/PrivateFrameworks/CloudKitDaemon.framework/Support/cloudd"],
              arabic: "بيزامن بيانات التطبيقات مع iCloud.",
              english: "Syncs app data with iCloud."),
        .init(name: "bird",
              paths: ["/System/Library/PrivateFrameworks/iCloudDriveCore.framework/Versions/A/Support/bird",
                      "/System/Library/PrivateFrameworks/CloudDocsDaemon.framework/Versions/A/Support/bird"],
              arabic: "بيزامن ملفات iCloud Drive.",
              english: "Syncs iCloud Drive files."),
        .init(name: "suggestd",
              paths: ["/System/Library/PrivateFrameworks/CoreSuggestions.framework/Versions/A/Support/suggestd"],
              arabic: "بيجهّز اقتراحات Siri من الإيميل والرسايل.",
              english: "Prepares Siri suggestions from mail and messages."),
        // Runs as _softwareupdate, so it is explained but never stopped from here.
        .init(name: "softwareupdated",
              paths: ["/System/Library/PrivateFrameworks/MobileSoftwareUpdate.framework/Support/softwareupdated",
                      "/System/Library/CoreServices/Software Update.app/Contents/Resources/softwareupdated"],
              arabic: "بيدوّر على تحديثات macOS وبينزّلها.",
              english: "Finds and downloads macOS updates."),
    ]

    static func entry(forPath path: String?, catalog: [KnownProcess] = entries, roots: [String] = allowedRoots) -> KnownProcess? {
        guard let path, !path.contains("/../"), roots.contains(where: { path.hasPrefix($0) }) else { return nil }
        return catalog.first { $0.paths.contains(path) }
    }

    static func entry(named name: String, catalog: [KnownProcess] = entries) -> KnownProcess? {
        catalog.first { $0.name == name }
    }
}

// MARK: - Detection

struct RunawayReading: Sendable, Equatable {
    let identity: String
    let pid: Int32
    let name: String
    let cpuSeconds: Double
}

/// One process that has stayed above the threshold.
struct RunawayTrack: Sendable, Equatable {
    let identity: String
    let pid: Int32
    let name: String
    /// systemUptime when the high use began (the start of the first high interval).
    var since: TimeInterval
    var lastUptime: TimeInterval
    var intervals: Int
    /// Share of one core over the latest interval.
    var share: Double
    var totalCPUSeconds: Double

    var duration: TimeInterval { lastUptime - since }
    var confirmed: Bool {
        intervals >= RunawayRules.minimumIntervals && duration >= RunawayRules.minimumDuration
    }
}

/// Pure state machine fed by the process list HealthWatcher already reads. It reads nothing itself.
struct RunawayDetector: Sendable {
    private var previous: [String: RunawayReading] = [:]
    private var previousUptime: TimeInterval?
    private(set) var tracks: [String: RunawayTrack] = [:]

    var confirmed: [RunawayTrack] {
        tracks.values.filter(\.confirmed).sorted { $0.share > $1.share }
    }

    mutating func update(uptime: TimeInterval, readings: [RunawayReading]) {
        let readings = readings.filter { HealthRules.showsProcessAlert($0.name) }
        defer {
            previous = Dictionary(readings.map { ($0.identity, $0) }, uniquingKeysWith: { first, _ in first })
            previousUptime = uptime
        }
        guard let before = previousUptime else { return }
        let gap = uptime - before
        guard gap.isFinite, gap >= RunawayRules.minimumGap, gap <= RunawayRules.maximumGap else {
            // Sleep or a stalled timer: start over rather than guess what happened in between.
            tracks = [:]
            return
        }
        var next: [String: RunawayTrack] = [:]
        for reading in readings {
            guard let old = previous[reading.identity], reading.cpuSeconds >= old.cpuSeconds else { continue }
            let share = (reading.cpuSeconds - old.cpuSeconds) / gap
            guard share.isFinite, share >= RunawayRules.cpuThreshold else { continue }
            if var track = tracks[reading.identity] {
                track.lastUptime = uptime
                track.intervals += 1
                track.share = share
                track.totalCPUSeconds = reading.cpuSeconds
                next[reading.identity] = track
            } else {
                next[reading.identity] = RunawayTrack(identity: reading.identity, pid: reading.pid, name: reading.name,
                                                      since: before, lastUptime: uptime, intervals: 1,
                                                      share: share, totalCPUSeconds: reading.cpuSeconds)
            }
        }
        tracks = next
    }
}

// MARK: - Classification

struct ProcessFacts: Sendable, Equatable {
    var path: String?
    var uid: uid_t?
    var isSweeply = false
    /// Shows in the Dock or menu bar, or was opened by the user as an app.
    var isUserFacingApp = false
    var currentUID: uid_t = getuid()
}

enum RunawayAction: Sendable, Equatable {
    case stoppable
    case explainOnly(reason: RunawayCopy, advice: RunawayCopy)
}

enum RunawayClassifier {
    static func classify(name: String, facts: ProcessFacts, catalog: [KnownProcess] = RunawayCatalog.entries,
                         roots: [String] = RunawayCatalog.allowedRoots) -> (KnownProcess?, RunawayAction) {
        let known = RunawayCatalog.entry(forPath: facts.path, catalog: catalog, roots: roots)
        let monitor = RunawayCopy("افتحه في Activity Monitor وشوف بيعمل إيه، أو اعمل ريستارت للجهاز.",
                                    "Look at it in Activity Monitor, or restart the Mac.")
        if facts.isSweeply {
            return (nil, .explainOnly(reason: RunawayCopy("دي عملية Sweeply نفسه.", "This is Sweeply itself."),
                                      advice: RunawayCopy("اقفل Sweeply وافتحه تاني.", "Quit and reopen Sweeply.")))
        }
        if RunawayRules.neverStop.contains(name) {
            return (known, .explainOnly(reason: RunawayCopy("عملية أساسية في النظام، وقفها يقفل الجلسة.",
                                                              "A core system process; stopping it ends your session."),
                                        advice: RunawayCopy("اعمل ريستارت للجهاز وقت ما تفضى.", "Restart the Mac when you can.")))
        }
        if facts.isUserFacingApp {
            return (nil, .explainOnly(reason: RunawayCopy("ده برنامج انت فاتحه.", "This is an app you opened."),
                                      advice: RunawayCopy("احفظ شغلك واقفله من البرنامج نفسه.", "Save your work and quit it from the app.")))
        }
        guard facts.path != nil else {
            return (nil, .explainOnly(reason: RunawayCopy("مقدرناش نعرف مكان الملف بتاعها.", "Its executable path could not be read."),
                                      advice: monitor))
        }
        guard let known else {
            if RunawayCatalog.entry(named: name, catalog: catalog) != nil {
                return (nil, .explainOnly(reason: RunawayCopy("اسمها زي عملية نظام، لكن مكانها مختلف، فمش هنوقفها.",
                                                                "It has a system process's name but runs from another place, so it is not stopped."),
                                          advice: monitor))
            }
            return (nil, .explainOnly(reason: RunawayCopy("مش من العمليات اللي نعرف إن النظام بيرجّعها لوحده.",
                                                            "Not one of the helpers macOS is known to relaunch on its own."),
                                      advice: monitor))
        }
        guard let uid = facts.uid, uid == facts.currentUID, uid != 0 else {
            return (known, .explainOnly(reason: RunawayCopy("شغالة بصلاحيات النظام، وSweeply مش بيوقف حاجة بصلاحيات أعلى منه.",
                                                              "It runs with system rights; Sweeply never stops anything above its own rights."),
                                        advice: RunawayCopy("غالبًا ريستارت للجهاز هيحلها.", "A restart usually fixes it.")))
        }
        return (known, .stoppable)
    }
}

/// What the card shows.
struct RunawayProcess: Identifiable, Sendable, Equatable {
    var id: String { identity }
    let identity: String
    let pid: Int32
    let startSeconds: UInt64
    let startMicroseconds: UInt64
    let name: String
    let path: String?
    let share: Double
    let duration: TimeInterval
    let totalCPUSeconds: Double
    let known: KnownProcess?
    let action: RunawayAction

    var description: String {
        known.map { RunawayText.t($0.arabic, $0.english) }
            ?? RunawayText.t("عملية في الخلفية، ومعندناش وصف موثوق ليها.", "A background process we have no trusted description for.")
    }

    var reason: String {
        RunawayText.t("فضلت فوق \(Int(RunawayRules.cpuThreshold * 100))٪ من نواة معالج لمدة \(RunawayText.duration(duration)) من غير ما تهدى.",
                      "Stayed above \(Int(RunawayRules.cpuThreshold * 100))% of one core for \(RunawayText.duration(duration)) without settling.")
    }
}

// MARK: - Live process facts

/// Reads one process at a time through the kernel; no subprocess.
enum ProcessInspector {
    struct Info: Sendable, Equatable {
        let uid: uid_t
        let startSeconds: UInt64
        let startMicroseconds: UInt64
        let cpuSeconds: Double
    }

    static func info(_ pid: Int32) -> Info? {
        var value = proc_taskallinfo()
        let size = Int32(MemoryLayout<proc_taskallinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &value, size) == size else { return nil }
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom > 0 else { return nil }
        let secondsPerTick = Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
        return Info(uid: value.pbsd.pbi_uid, startSeconds: value.pbsd.pbi_start_tvsec,
                    startMicroseconds: value.pbsd.pbi_start_tvusec,
                    cpuSeconds: (Double(value.ptinfo.pti_total_user) + Double(value.ptinfo.pti_total_system)) * secondsPerTick)
    }

    /// Failed reads alone do not prove exit. Only a kernel ESRCH is an absence observation.
    static func isAbsent(_ pid: Int32) -> Bool {
        guard pid > 1 else { return false }
        var value = proc_bsdinfo()
        errno = 0
        let bytes = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &value, Int32(MemoryLayout<proc_bsdinfo>.size))
        return bytes == 0 && errno == ESRCH
    }

    static func path(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    @MainActor
    static func isUserFacingApp(_ pid: Int32) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return false }
        return app.activationPolicy != .prohibited
    }

    @MainActor
    static func facts(_ pid: Int32) -> ProcessFacts {
        ProcessFacts(path: path(pid), uid: info(pid)?.uid, isSweeply: pid == getpid(), isUserFacingApp: isUserFacingApp(pid))
    }

    static func identity(pid: Int32, info: Info) -> String {
        "\(pid):\(info.startSeconds):\(info.startMicroseconds)"
    }
}

// MARK: - Stopping

enum RunawayOutcome: String, Codable, Sendable {
    case calm, gone, stillBusy, didNotExit, refused, failed, unverified, stopped, quitRequested

    var title: String {
        switch self {
        case .calm: RunawayText.t("اتقفلت ورجعت هادية", "Stopped and came back calm")
        case .gone: RunawayText.t("مش شغالة وقت آخر تحقق", "Not running at the last check")
        case .stillBusy: RunawayText.t("اتقفلت ورجعت مشغولة تاني", "Stopped but came back busy")
        case .didNotExit: RunawayText.t("ما استجابتش لطلب الإيقاف", "Did not respond to the stop request")
        case .refused: RunawayText.t("ما اتقفلتش للأمان", "Not stopped, for safety")
        case .failed: RunawayText.t("الإيقاف فشل", "The stop failed")
        case .stopped: RunawayText.t("اتقفلت", "Exited")
        case .quitRequested: RunawayText.t("طلبنا من البرنامج يقفل", "App quit requested")
        case .unverified: RunawayText.t("نتيجة الإيقاف مش مؤكدة", "Stop outcome unconfirmed")
        }
    }
}

struct RunawayStopResult: Sendable, Equatable {
    let outcome: RunawayOutcome
    let copy: RunawayCopy
    var detail: String { copy.localized() }
    /// Share of one core after a relaunch, when one was measured.
    var shareAfter: Double? = nil
}

/// Everything the stop touches, injectable so the checks can run it against fakes or an owned process.
struct ProcessSystem: Sendable {
    var info: @Sendable (Int32) -> ProcessInspector.Info? = { ProcessInspector.info($0) }
    var path: @Sendable (Int32) -> String? = { ProcessInspector.path($0) }
    var isAbsent: @Sendable (Int32) -> Bool = { ProcessInspector.isAbsent($0) }
    var signal: @Sendable (Int32, Int32) -> Int32 = { Darwin.kill($0, $1) }
    var sleep: @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    var pidsForPath: @Sendable (String) -> [Int32] = { RunawayStopper.pids(matching: $0) }
    var uptime: @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// Runs again at the action boundary, including queued auto-stop preference checks.
    var permitsStop: @Sendable (RunawayTarget) async -> Bool = { target in
        await MainActor.run { !ProcessInspector.isUserFacingApp(target.pid) }
    }
    var currentUID: uid_t = getuid()
    var ownPID: Int32 = getpid()
}

struct RunawayTarget: Sendable, Equatable {
    let pid: Int32
    let startSeconds: UInt64
    let startMicroseconds: UInt64
    let name: String
    let path: String
}

enum RunawayStopper {
    /// Re-checks identity immediately before the signal. The final kernel-check-to-kill race remains.
    /// `userFacing` must come from a fresh main-thread check made just before calling.
    static func stop(_ target: RunawayTarget, userFacing: Bool, system: ProcessSystem = ProcessSystem(),
                     catalog: [KnownProcess] = RunawayCatalog.entries,
                     roots: [String] = RunawayCatalog.allowedRoots) async -> RunawayStopResult {
        guard let info = system.info(target.pid) else {
            if system.isAbsent(target.pid) {
                return .init(outcome: .gone, copy: RunawayCopy("العملية كانت قفلت لوحدها قبل الإيقاف.", "It had already exited."))
            }
            return refuse(RunawayCopy("مقدرناش نقرأ هوية العملية؛ مش هنوقفها.", "Its identity could not be read; it will not be stopped."))
        }
        guard info.startSeconds == target.startSeconds, info.startMicroseconds == target.startMicroseconds else {
            return refuse(RunawayCopy("رقم العملية بقى لبرنامج تاني، فمش هنقفل حاجة.", "The process ID now belongs to another program."))
        }
        let path = system.path(target.pid)
        guard let path, path == target.path, RunawayCatalog.entry(forPath: path, catalog: catalog, roots: roots) != nil else {
            return refuse(RunawayCopy("مكان الملف اتغير أو مش في القائمة المسموح بيها.", "Its path changed or is not on the allowed list."))
        }
        guard !RunawayRules.neverStop.contains(target.name), target.pid != system.ownPID, target.pid > 1 else {
            return refuse(RunawayCopy("عملية محمية.", "A protected process."))
        }
        guard info.uid == system.currentUID, info.uid != 0 else {
            return refuse(RunawayCopy("مش تبع حسابك، فمش هنوقفها.", "It does not belong to your account."))
        }
        guard !userFacing else {
            return refuse(RunawayCopy("ده برنامج مفتوح قدامك.", "It is an app you have open."))
        }

        // Existing same-path siblings must never count as a replacement for this target.
        let existing = Set(system.pidsForPath(target.path).compactMap { pid in
            system.info(pid).map { ProcessInspector.identity(pid: pid, info: $0) }
        })
        guard await system.permitsStop(target) else {
            return refuse(RunawayCopy("شروط الإيقاف اتغيرت قبل التنفيذ.", "The stop conditions changed before execution."))
        }
        // Repeat after the async main-thread gate and sibling enumeration, with no suspension before kill.
        guard let final = system.info(target.pid), final.startSeconds == target.startSeconds,
              final.startMicroseconds == target.startMicroseconds,
              final.uid == system.currentUID, final.uid != 0,
              system.path(target.pid) == target.path else {
            return refuse(RunawayCopy("هوية العملية أو مالكها أو مسارها اتغير قبل التنفيذ.",
                                       "The process identity, owner or path changed before execution."))
        }
        if system.signal(target.pid, SIGTERM) != 0 {
            let code = errno
            if code == ESRCH { return .init(outcome: .gone, copy: RunawayCopy("كانت قفلت لوحدها.", "It had already exited.")) }
            return .init(outcome: .failed, copy: RunawayCopy(String(cString: strerror(code))))
        }

        // Wait for it to leave. No SIGKILL: a helper that ignores a polite request stays as it is.
        var waited: TimeInterval = 0
        while waited < RunawayRules.exitWait {
            await system.sleep(0.5)
            waited += 0.5
            guard let now = system.info(target.pid), now.startSeconds == target.startSeconds,
                  now.startMicroseconds == target.startMicroseconds else { break }
        }
        if let now = system.info(target.pid), now.startSeconds == target.startSeconds,
           now.startMicroseconds == target.startMicroseconds {
            return .init(outcome: .didNotExit, copy: RunawayCopy("طلبنا منها تقفل بهدوء ومردتش. ريستارت للجهاز هيحلها.",
                                                                       "It was asked to quit and did not. A restart will clear it."))
        }

        if system.info(target.pid) == nil && !system.isAbsent(target.pid) {
            return .init(outcome: .unverified,
                         copy: RunawayCopy("بعتنا طلب الإيقاف، لكن تعذّر التأكد إن العملية خرجت؛ النتيجة مش مؤكدة.",
                                               "The stop request was sent, but exit could not be confirmed."))
        }
        await system.sleep(RunawayRules.relaunchWait)
        // Any copy for this account that is not the stopped one (a reused PID has a new start time).
        let relaunched = system.pidsForPath(target.path).filter { pid in
            guard let info = system.info(pid), info.uid == system.currentUID, system.path(pid) == target.path,
                  !existing.contains(ProcessInspector.identity(pid: pid, info: info)) else { return false }
            return pid != target.pid || info.startSeconds != target.startSeconds || info.startMicroseconds != target.startMicroseconds
        }
        guard !relaunched.isEmpty else {
            return .init(outcome: .gone, copy: RunawayCopy("macOS هيشغّلها تاني لوحده لما يحتاجها.",
                                                                 "macOS will start it again when it is needed."))
        }
        // Measure every relaunched copy over a short window; the busiest one decides.
        let first = relaunched.compactMap { pid -> (Int32, ProcessInspector.Info)? in
            guard let info = system.info(pid), info.uid == system.currentUID, system.path(pid) == target.path,
                  !existing.contains(ProcessInspector.identity(pid: pid, info: info)) else { return nil }
            return (pid, info)
        }
        let began = system.uptime()
        await system.sleep(RunawayRules.calmWindow)
        let elapsed = system.uptime() - began
        var busiest = 0.0
        var measured = 0
        for (pid, before) in first {
            guard elapsed.isFinite, elapsed >= RunawayRules.calmWindow, elapsed <= RunawayRules.calmWindow * 2,
                  let after = system.info(pid), after.startSeconds == before.startSeconds,
                  after.startMicroseconds == before.startMicroseconds, after.uid == system.currentUID,
                  system.path(pid) == target.path, after.cpuSeconds.isFinite, before.cpuSeconds.isFinite,
                  after.cpuSeconds >= before.cpuSeconds else { continue }
            measured += 1
            busiest = max(busiest, (after.cpuSeconds - before.cpuSeconds) / elapsed)
        }
        guard measured > 0, measured == first.count else {
            return .init(outcome: .unverified,
                         copy: RunawayCopy("الأصلية قفلت، لكن قراءة النسخة الجديدة اتقطعت أو هويتها اتغيرت؛ مش هنقول إنها هديت.",
                                               "The original exited, but the replacement could not be measured consistently; calm is not confirmed."))
        }
        let percent = Int((busiest * 100).rounded())
        if busiest >= RunawayRules.cpuThreshold {
            return .init(outcome: .stillBusy, copy: RunawayCopy("رجعت بتستهلك \(percent)٪ من نواة. اعمل ريستارت للجهاز.",
                                                                      "It came back using \(percent)% of a core. Restart the Mac."),
                         shareAfter: busiest)
        }
        return .init(outcome: .calm, copy: RunawayCopy("رجعت باستهلاك \(percent)٪ من نواة.", "It came back using \(percent)% of a core."),
                     shareAfter: busiest)
    }

    private static func refuse(_ copy: RunawayCopy) -> RunawayStopResult { .init(outcome: .refused, copy: copy) }

    /// Processes whose executable is exactly this path.
    static func pids(matching path: String) -> [Int32] {
        let limit = 4096
        var pids = [Int32](repeating: 0, count: limit)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard count > 0 else { return [] }
        return pids.prefix(min(Int(count), limit)).filter { $0 > 0 && ProcessInspector.path($0) == path }
    }
}

// MARK: - History

struct ProcessActionRecord: Codable, Identifiable, Sendable, Equatable {
    let id: UUID
    let date: Date
    let name: String
    let path: String
    let pid: Int32
    let automatic: Bool
    let shareBefore: Double
    let highMinutes: Int
    let outcome: RunawayOutcome
    let detail: String
}

/// Process stops are not file moves, so they live in their own small log next to the file History.
/// One atomic JSON file per record, like the operation journal.
final class ProcessActionLog: @unchecked Sendable {
    static let shared = ProcessActionLog(directory: FS.library.appendingPathComponent("Application Support/Sweeply/ProcessHistory"))
    static let maxRecords = 200
    let directory: URL
    private let lock = NSLock()

    init(directory: URL) { self.directory = directory }

    func append(_ record: ProcessActionRecord) throws {
        lock.lock(); defer { lock.unlock() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(record).write(to: directory.appendingPathComponent(record.id.uuidString + ".json"), options: .atomic)
    }

    func list() -> [ProcessActionRecord] {
        lock.lock(); defer { lock.unlock() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(ProcessActionRecord.self, from: Data(contentsOf: $0)) }
            .sorted { $0.date > $1.date }
            .prefix(Self.maxRecords).map { $0 }
    }
}

// MARK: - Monitor

/// Fed by HealthWatcher's existing 5-minute process reading; adds no timer of its own.
@MainActor
final class RunawayMonitor: ObservableObject {
    @Published private(set) var processes: [RunawayProcess] = []
    @Published private(set) var stopping: Set<String> = []
    @Published private(set) var results: [String: RunawayStopResult] = [:]
    @Published private(set) var history: [ProcessActionRecord] = []
    private var detector = RunawayDetector()
    private var autoStopped: Set<String> = []
    private let log: ProcessActionLog
    private let system: ProcessSystem
    static let alertTimesKey = "runawayAlertTimes"

    init(log: ProcessActionLog = .shared, system: ProcessSystem = ProcessSystem()) {
        self.log = log
        self.system = system
#if SWEEPLY_RUNAWAY_QA
        // QA builds only: read every few seconds so the cards appear within a minute.
        Timer.scheduledTimer(withTimeInterval: RunawayRules.expectedInterval, repeats: true) { _ in
            Task { @MainActor [weak self] in
                let snapshot = await Task.detached { PerformanceProcesses.snapshot() }.value
                self?.ingest(snapshot)
            }
        }
#endif
    }

    func pause() {
        detector = RunawayDetector()
        processes = []
    }

    func ingest(_ snapshot: PerformanceProcessSnapshot) {
        detector.update(uptime: snapshot.uptime, readings: snapshot.counters.map {
            RunawayReading(identity: $0.identity, pid: $0.pid, name: $0.name, cpuSeconds: $0.cpuSeconds)
        })
        processes = detector.confirmed.compactMap(describe)
        alertNewOnes()
        for process in Self.autoStopCandidates(processes, enabled: RunawayRules.autoStopEnabled, already: autoStopped) {
            autoStopped.insert(process.id)
            Task { await stop(process, automatic: true) }
        }
    }

    /// Only stoppable processes past the longer wait, once each, and only with the setting on.
    nonisolated static func autoStopCandidates(_ processes: [RunawayProcess], enabled: Bool, already: Set<String>) -> [RunawayProcess] {
        guard enabled else { return [] }
        return processes.filter {
            $0.action == .stoppable && $0.duration >= RunawayRules.autoStopAfter && !already.contains($0.id)
        }
    }

    private func describe(_ track: RunawayTrack) -> RunawayProcess? {
        // The PID may have been reused since the reading; only describe the same process.
        guard let info = system.info(track.pid),
              ProcessInspector.identity(pid: track.pid, info: info) == track.identity else { return nil }
        var facts = ProcessInspector.facts(track.pid)
        facts.uid = info.uid
        let (known, action) = RunawayClassifier.classify(name: track.name, facts: facts)
        return RunawayProcess(identity: track.identity, pid: track.pid, startSeconds: info.startSeconds,
                              startMicroseconds: info.startMicroseconds, name: Self.displayName(track.name, path: facts.path), path: facts.path,
                              share: track.share, duration: track.duration, totalCPUSeconds: info.cpuSeconds,
                              known: known, action: action)
    }

    /// The kernel keeps only the first 32 characters of a name; the executable path has the whole one.
    /// Display only: classification above still uses the kernel's name.
    nonisolated static func displayName(_ name: String, path: String?) -> String {
        guard let last = path.map({ URL(fileURLWithPath: $0).lastPathComponent }), last.hasPrefix(name) else { return name }
        return last
    }

    private func alertNewOnes() {
        let defaults = UserDefaults.standard
        var times = defaults.dictionary(forKey: Self.alertTimesKey) as? [String: Double] ?? [:]
        let now = Date()
        for process in processes {
            let last = times[process.name].map(Date.init(timeIntervalSince1970:))
            guard HealthRules.shouldNotify(lastNotified: last, now: now) else { continue }
            times[process.name] = now.timeIntervalSince1970
            RunawayText.notify(title: RunawayText.t("عملية عالقة: \(process.name)", "Stuck process: \(process.name)"),
                               body: process.reason, id: "runaway-\(process.name)")
        }
        defaults.set(times, forKey: Self.alertTimesKey)
    }

    func stop(_ process: RunawayProcess, automatic: Bool = false) async {
        guard process.action == .stoppable, let path = process.path, !stopping.contains(process.id) else { return }
        stopping.insert(process.id)
        let target = RunawayTarget(pid: process.pid, startSeconds: process.startSeconds,
                                   startMicroseconds: process.startMicroseconds, name: process.name, path: path)
        // A fresh Dock/app check on the main thread, right before the signal.
        let userFacing = ProcessInspector.isUserFacingApp(process.pid)
        var system = system
        let originalGate = system.permitsStop
        system.permitsStop = { [weak self] target in
            guard await originalGate(target) else { return false }
            return await MainActor.run {
                guard let self else { return false }
                if automatic {
                    return RunawayRules.autoStopEnabled && UserDefaults.standard.bool(forKey: RunawayRules.healthWatchKey)
                        && self.processes.contains {
                        $0.id == process.id && $0.action == .stoppable && $0.duration >= RunawayRules.autoStopAfter
                    }
                }
                return true
            }
        }
        let actionSystem = system
        var result = await Task.detached { await RunawayStopper.stop(target, userFacing: userFacing, system: actionSystem) }.value
        let record = ProcessActionRecord(id: UUID(), date: Date(), name: process.name, path: path, pid: process.pid,
                                         automatic: automatic, shareBefore: process.share,
                                         highMinutes: Int(process.duration / 60), outcome: result.outcome, detail: result.detail)
        let log = log
        do { try await Task.detached { try log.append(record) }.value }
        catch {
            result = RunawayStopResult(outcome: result.outcome,
                                       copy: RunawayCopy(
                                           result.copy.arabic + "\nمقدرناش نسجل العملية في السجل.",
                                           result.copy.english + "\nThe result could not be saved to the log."
                                       ),
                                       shareAfter: result.shareAfter)
        }
        results[process.id] = result
        stopping.remove(process.id)
        if result.outcome == .calm || result.outcome == .gone { processes.removeAll { $0.id == process.id } }
        await loadHistory()
        if automatic {
            RunawayText.notify(title: RunawayText.t("نتيجة محاولة الإيقاف: \(process.name)", "Stop attempt result: \(process.name)"),
                               body: result.outcome.title + ". " + result.detail, id: "runaway-auto-\(record.id)")
        }
    }

    func loadHistory() async {
        let log = log
        history = await Task.detached { log.list() }.value
    }
}

// MARK: - Text

struct RunawayCopy: Sendable, Equatable, ExpressibleByStringLiteral {
    let arabic: String
    let english: String

    init(_ arabic: String, _ english: String) {
        self.arabic = arabic
        self.english = english
    }

    init(_ shared: String) { self.init(shared, shared) }
    init(stringLiteral value: String) { self.init(value) }

    func localized(english: Bool = RunawayText.english) -> String { english ? self.english : arabic }
}

enum RunawayText {
    /// Shared by the status card and the process-stop controls.
    static let languageKey = AppLanguage.preferenceKey
    static var english: Bool { AppLanguage.english }

    static func t(_ arabic: String, _ english: String) -> String { Self.english ? english : arabic }

    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(Int(seconds / 60), 0)
        if minutes == 0 { return t("أقل من دقيقة", "under a minute") }
        if minutes < 60 { return t("\(minutes) دقيقة", "\(minutes) min") }
        let hours = minutes / 60
        if hours < 48 { return t("\(hours) ساعة و\(minutes % 60) دقيقة", "\(hours) h \(minutes % 60) min") }
        return t("\(hours / 24) يوم", "\(hours / 24) days")
    }

    static func cpuTime(_ seconds: Double) -> String {
        let total = max(Int(seconds), 0)
        if total < 60 { return t("أقل من دقيقة", "under a minute") }
        if total < 3600 { return t("\(total / 60) دقيقة", "\(total / 60) min") }
        return t("\(total / 3600) ساعة و\((total % 3600) / 60) دقيقة", "\(total / 3600) h \((total % 3600) / 60) min")
    }

    static func notify(title: String, body: String, id: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { _ in }
    }
}
