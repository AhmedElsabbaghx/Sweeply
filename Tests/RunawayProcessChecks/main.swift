// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

var failures = 0, total = 0
func check(_ ok: Bool, _ name: String) {
    total += 1
    if !ok { failures += 1; print("FAIL \(name)") }
}

let appStorePath = "/System/Library/PrivateFrameworks/AppStoreDaemon.framework/Support/appstoreagent"
let me = getuid()

// MARK: Allowlist by full path
check(RunawayCatalog.entry(forPath: appStorePath)?.name == "appstoreagent", "allowlisted path is known")
check(RunawayCatalog.entry(forPath: "/Users/x/appstoreagent") == nil, "same name elsewhere is not known")
check(RunawayCatalog.entry(forPath: "/tmp/System/Library/PrivateFrameworks/AppStoreDaemon.framework/Support/appstoreagent") == nil, "look-alike prefix outside roots")
check(RunawayCatalog.entry(forPath: "/System/Library/../../tmp/appstoreagent") == nil, "dot-dot path refused")
check(RunawayCatalog.entry(forPath: nil) == nil, "missing path is not known")
check(RunawayCatalog.entry(forPath: "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder") == nil, "system path not on list")
let outsideRoot = [KnownProcess(name: "x", paths: ["/opt/x"], arabic: "", english: "")]
check(RunawayCatalog.entry(forPath: "/opt/x", catalog: outsideRoot) == nil, "catalog entry outside allowed roots never matches")
check(RunawayCatalog.entries == RunawayCatalog.shipped && RunawayCatalog.allowedRoots == ["/System/Library/", "/usr/libexec/"],
      "a normal build allows only the shipped list and the two system roots")
check(RunawayRules.minimumDuration == 600 && RunawayRules.autoStopAfter == 1800 && RunawayRules.expectedInterval == 300,
      "a normal build uses the real minutes, not the QA seconds")
for entry in RunawayCatalog.entries {
    check(entry.paths.allSatisfy { p in RunawayCatalog.allowedRoots.contains { p.hasPrefix($0) } }, "\(entry.name) lives under an allowed root")
    check(!entry.arabic.isEmpty && !entry.english.isEmpty, "\(entry.name) has both descriptions")
}
for needed in ["appstoreagent", "mdworker", "photoanalysisd", "cloudd", "bird", "softwareupdated", "suggestd", "corespotlightd"] {
    check(RunawayCatalog.entry(named: needed) != nil, "catalog covers \(needed)")
}

// MARK: Classification
func facts(_ path: String?, uid: uid_t? = me, app: Bool = false, own: Bool = false) -> ProcessFacts {
    ProcessFacts(path: path, uid: uid, isSweeply: own, isUserFacingApp: app, currentUID: me)
}
func stoppable(_ r: (KnownProcess?, RunawayAction)) -> Bool { r.1 == .stoppable }

check(stoppable(RunawayClassifier.classify(name: "appstoreagent", facts: facts(appStorePath))), "own allowlisted helper is stoppable")
check(!stoppable(RunawayClassifier.classify(name: "appstoreagent", facts: facts("/Users/x/Downloads/appstoreagent"))), "spoofed name is not stoppable")
if case let .explainOnly(reason, _) = RunawayClassifier.classify(name: "appstoreagent", facts: facts("/Users/x/appstoreagent")).1 {
    check(reason.localized().contains("مكانها مختلف") || reason.localized().contains("another place"), "spoof explains the different place")
} else { check(false, "spoof explains the different place") }
check(RunawayClassifier.classify(name: "appstoreagent", facts: facts("/Users/x/appstoreagent")).0 == nil, "spoof gets no trusted description")
check(!stoppable(RunawayClassifier.classify(name: "appstoreagent", facts: facts(appStorePath, uid: 0))), "root process explain only")
check(!stoppable(RunawayClassifier.classify(name: "appstoreagent", facts: facts(appStorePath, uid: me &+ 1))), "another user's process explain only")
check(!stoppable(RunawayClassifier.classify(name: "appstoreagent", facts: facts(appStorePath, uid: nil))), "unknown owner explain only")
check(RunawayClassifier.classify(name: "appstoreagent", facts: facts(appStorePath, uid: 0)).0?.name == "appstoreagent", "root helper still explained")
check(!stoppable(RunawayClassifier.classify(name: "appstoreagent", facts: facts(appStorePath, app: true))), "user-facing app explain only")
check(!stoppable(RunawayClassifier.classify(name: "appstoreagent", facts: facts(appStorePath, own: true))), "Sweeply itself explain only")
check(!stoppable(RunawayClassifier.classify(name: "x", facts: facts(nil))), "unknown path explain only")
for core in ["WindowServer", "kernel_task", "launchd", "loginwindow"] {
    check(!stoppable(RunawayClassifier.classify(name: core, facts: facts(appStorePath))), "\(core) never stoppable")
}
check(!stoppable(RunawayClassifier.classify(name: "softwareupdated",
      facts: facts("/System/Library/PrivateFrameworks/MobileSoftwareUpdate.framework/Support/softwareupdated", uid: 200))),
      "softwareupdated under its own account is explain only")

// MARK: Duration rule
func readings(_ cpu: Double, pid: Int32 = 10, start: UInt64 = 1) -> [RunawayReading] {
    [RunawayReading(identity: "\(pid):\(start):0", pid: pid, name: "p", cpuSeconds: cpu)]
}
var d = RunawayDetector()
d.update(uptime: 1000, readings: readings(0))
d.update(uptime: 1300, readings: readings(270))     // 0.9 of a core for 5 min
check(d.confirmed.isEmpty, "one high interval is not enough")
d.update(uptime: 1600, readings: readings(540))
check(d.confirmed.count == 1, "two high intervals over 10 minutes confirm")
check(abs((d.confirmed.first?.duration ?? 0) - 600) < 0.001, "duration counts from the first high interval")
check(abs((d.confirmed.first?.share ?? 0) - 0.9) < 0.001, "share is per one core")
d.update(uptime: 1900, readings: readings(600))     // 0.2: settles
check(d.confirmed.isEmpty, "a calm interval clears the process")

var mediaAnalysis = RunawayDetector()
for second in [0.0, 300.0, 600.0, 900.0] {
    mediaAnalysis.update(uptime: second, readings: readings(second * 0.9) + [
        RunawayReading(identity: "20:1:0", pid: 20, name: "mediaanalysisd", cpuSeconds: second * 1.83)
    ])
}
check(mediaAnalysis.confirmed.map(\.name) == ["p"], "recurring media analysis stays off the alert list without hiding other detections")

var edge = RunawayDetector()
edge.update(uptime: 0, readings: readings(0))
edge.update(uptime: 300, readings: readings(180))   // exactly 0.60
edge.update(uptime: 600, readings: readings(360))
check(edge.confirmed.count == 1, "exactly the threshold counts")
var below = RunawayDetector()
below.update(uptime: 0, readings: readings(0))
below.update(uptime: 300, readings: readings(177))  // 0.59
below.update(uptime: 600, readings: readings(354))
check(below.confirmed.isEmpty, "just under the threshold never counts")

var gap = RunawayDetector()
gap.update(uptime: 0, readings: readings(0))
gap.update(uptime: 300, readings: readings(270))
gap.update(uptime: 1300, readings: readings(1170))  // 1000 s gap: sleep
check(gap.confirmed.isEmpty && gap.tracks.isEmpty, "a long gap restarts the streak")
gap.update(uptime: 1600, readings: readings(1440))
check(gap.confirmed.isEmpty, "one interval after a gap is not enough")

var restart = RunawayDetector()
restart.update(uptime: 0, readings: readings(0))
restart.update(uptime: 300, readings: readings(270))
restart.update(uptime: 600, readings: readings(100, start: 2))  // same PID, new start time
check(restart.confirmed.isEmpty, "a restarted process starts over")

var short = RunawayDetector()
short.update(uptime: 0, readings: readings(0))
short.update(uptime: 10, readings: readings(9))
short.update(uptime: 20, readings: readings(18))
check(short.confirmed.isEmpty, "very short intervals never confirm")

var mixed = RunawayDetector()
mixed.update(uptime: 0, readings: readings(0))
mixed.update(uptime: 300, readings: readings(270))
mixed.update(uptime: 600, readings: readings(300))
mixed.update(uptime: 900, readings: readings(570))
check(mixed.confirmed.isEmpty, "high, calm, high is not continuous")

var backwards = RunawayDetector()
backwards.update(uptime: 0, readings: readings(500))
backwards.update(uptime: 300, readings: readings(100))
check(backwards.tracks.isEmpty, "a counter going backwards is ignored")

// MARK: Auto-stop is off by default and gated
let defaultsName = "sweeply.runaway.checks.\(getpid())"
UserDefaults.standard.removeObject(forKey: RunawayRules.autoStopKey)
check(RunawayRules.autoStopEnabled == false, "automatic stop is off by default")
func process(action: RunawayAction = .stoppable, minutes: Double, id: String = "1:1:0") -> RunawayProcess {
    RunawayProcess(identity: id, pid: 1, startSeconds: 1, startMicroseconds: 0, name: "appstoreagent", path: appStorePath,
                   share: 0.9, duration: minutes * 60, totalCPUSeconds: 1000, known: nil, action: action)
}
let long = process(minutes: 31)
check(RunawayMonitor.autoStopCandidates([long], enabled: false, already: []).isEmpty, "disabled means no automatic stop")
check(RunawayMonitor.autoStopCandidates([process(minutes: 29)], enabled: true, already: []).isEmpty, "under 30 minutes waits")
check(RunawayMonitor.autoStopCandidates([long], enabled: true, already: []).count == 1, "enabled and stuck past 30 minutes")
check(RunawayMonitor.autoStopCandidates([long], enabled: true, already: [long.id]).isEmpty, "each process at most once")
check(RunawayMonitor.autoStopCandidates([process(action: .explainOnly(reason: "", advice: ""), minutes: 90)], enabled: true, already: []).isEmpty,
      "explain-only never stops automatically")
_ = defaultsName

// MARK: Stopper with fakes
final class Fake: @unchecked Sendable {
    let lock = NSLock()
    var infos: [Int32: ProcessInspector.Info] = [:]
    var paths: [Int32: String] = [:]
    var signals: [(Int32, Int32)] = []
    var exitsOnTerm = true
    var relaunch: (pid: Int32, info: ProcessInspector.Info, busyPerSecond: Double)?
    var relaunched = false
    var clock: Double = 0

    func system() -> ProcessSystem {
        var s = ProcessSystem()
        s.permitsStop = { _ in true }
        s.uptime = { self.lock.lock(); defer { self.lock.unlock() }; return self.clock }
        s.currentUID = me
        s.ownPID = 999_999
        s.info = { pid in self.lock.lock(); defer { self.lock.unlock() }
            if let r = self.relaunch, self.relaunched, pid == r.pid {
                return .init(uid: r.info.uid, startSeconds: r.info.startSeconds, startMicroseconds: r.info.startMicroseconds,
                             cpuSeconds: r.info.cpuSeconds + r.busyPerSecond * self.clock)
            }
            return self.infos[pid] }
        s.isAbsent = { pid in self.lock.lock(); defer { self.lock.unlock() }
            return self.infos[pid] == nil && !(self.relaunched && self.relaunch?.pid == pid) }
        s.path = { pid in self.lock.lock(); defer { self.lock.unlock() }; return self.paths[pid] }
        s.signal = { pid, sig in self.lock.lock(); defer { self.lock.unlock() }
            self.signals.append((pid, sig))
            if self.exitsOnTerm { self.infos[pid] = nil }
            if let r = self.relaunch { self.relaunched = true; self.paths[r.pid] = self.paths[pid] ?? appStorePath }
            return 0 }
        s.sleep = { seconds in self.lock.lock(); self.clock += seconds; self.lock.unlock() }
        s.pidsForPath = { path in self.lock.lock(); defer { self.lock.unlock() }
            var out = self.paths.filter { $0.value == path && self.infos[$0.key] != nil }.map(\.key)
            if let r = self.relaunch, self.relaunched { out.append(r.pid) }
            return out }
        return s
    }
}
let target = RunawayTarget(pid: 42, startSeconds: 100, startMicroseconds: 5, name: "appstoreagent", path: appStorePath)
func fake() -> Fake {
    let f = Fake()
    f.infos[42] = .init(uid: me, startSeconds: 100, startMicroseconds: 5, cpuSeconds: 1000)
    f.paths[42] = appStorePath
    return f
}

let semaphore = DispatchSemaphore(value: 0)
func run(_ f: Fake, userFacing: Bool = false, _ t: RunawayTarget = target) -> RunawayStopResult {
    var out: RunawayStopResult!
    Task { out = await RunawayStopper.stop(t, userFacing: userFacing, system: f.system()); semaphore.signal() }
    semaphore.wait()
    return out
}

var f = fake()
f.infos[42] = .init(uid: me, startSeconds: 200, startMicroseconds: 5, cpuSeconds: 1)   // PID reused
var r = run(f)
check(r.outcome == .refused && f.signals.isEmpty, "reused PID is refused and never signalled")

f = fake(); f.paths[42] = "/Users/x/appstoreagent"
r = run(f)
check(r.outcome == .refused && f.signals.isEmpty, "path changed since detection is refused")

f = fake(); f.infos[42] = .init(uid: 0, startSeconds: 100, startMicroseconds: 5, cpuSeconds: 1)
r = run(f)
check(r.outcome == .refused && f.signals.isEmpty, "root process is refused")

f = fake()
r = run(f, userFacing: true)
check(r.outcome == .refused && f.signals.isEmpty, "user-facing app is refused")

f = fake()
r = run(f, RunawayTarget(pid: 42, startSeconds: 100, startMicroseconds: 5, name: "WindowServer", path: appStorePath))
check(r.outcome == .refused && f.signals.isEmpty, "core process name refused at stop time")

f = fake(); f.infos[42] = nil
r = run(f)
check(r.outcome == .gone && f.signals.isEmpty, "already exited is not signalled")

f = fake()
r = run(f)
check(f.signals.count == 1 && f.signals[0].0 == 42 && f.signals[0].1 == SIGTERM, "exactly one SIGTERM to the target")
check(r.outcome == .gone, "no relaunch reported as gone")

f = fake(); f.exitsOnTerm = false
r = run(f)
check(r.outcome == .didNotExit && f.signals.count == 1 && f.signals.allSatisfy { $0.1 == SIGTERM }, "ignored SIGTERM is never escalated")

f = fake(); f.relaunch = (pid: 77, info: .init(uid: me, startSeconds: 300, startMicroseconds: 0, cpuSeconds: 0), busyPerSecond: 0.05)
r = run(f)
check(r.outcome == .calm && (r.shareAfter ?? 1) < RunawayRules.cpuThreshold, "relaunch with low use is calm")

f = fake(); f.relaunch = (pid: 77, info: .init(uid: me, startSeconds: 300, startMicroseconds: 0, cpuSeconds: 0), busyPerSecond: 0.95)
r = run(f)
check(r.outcome == .stillBusy, "relaunch that stays busy is reported")

f = fake(); f.relaunch = (pid: 77, info: .init(uid: 0, startSeconds: 300, startMicroseconds: 0, cpuSeconds: 0), busyPerSecond: 0.95)
r = run(f)
check(r.outcome == .gone, "a relaunch under another account is not ours to judge")

// Independent review regressions: a surviving older sibling is not a relaunch.
f = fake()
f.infos[77] = .init(uid: me, startSeconds: 50, startMicroseconds: 0, cpuSeconds: 5)
f.paths[77] = appStorePath
r = run(f)
check(r.outcome == .gone && r.shareAfter == nil, "review: pre-existing sibling is not reported as a calm relaunch")

// The replacement disappears between the two CPU readings.
f = fake()
f.relaunch = (pid: 77, info: .init(uid: me, startSeconds: 300, startMicroseconds: 0, cpuSeconds: 0), busyPerSecond: 0.05)
var disappearingSystem = f.system()
let disappearingFake = f
let savedSleep = disappearingSystem.sleep
disappearingSystem.sleep = { seconds in
    await savedSleep(seconds)
    if seconds == RunawayRules.calmWindow {
        disappearingFake.lock.lock(); disappearingFake.relaunched = false; disappearingFake.lock.unlock()
    }
}
func runSystem(_ system: ProcessSystem) -> RunawayStopResult {
    var out: RunawayStopResult!
    Task { out = await RunawayStopper.stop(target, userFacing: false, system: system); semaphore.signal() }
    semaphore.wait()
    return out
}
r = runSystem(disappearingSystem)
check(r.outcome != .calm && r.shareAfter == nil, "review: missing second CPU reading cannot prove a calm relaunch")

// Changes occurring during the final asynchronous permission gate must prevent the signal.
for change in ["identity", "owner", "path", "disabled"] {
    f = fake()
    let changingFake = f
    var system = f.system()
    system.permitsStop = { _ in
        changingFake.lock.lock(); defer { changingFake.lock.unlock() }
        switch change {
        case "identity": changingFake.infos[42] = .init(uid: me, startSeconds: 101, startMicroseconds: 5, cpuSeconds: 1)
        case "owner": changingFake.infos[42] = .init(uid: 0, startSeconds: 100, startMicroseconds: 5, cpuSeconds: 1)
        case "path": changingFake.paths[42] = "/tmp/appstoreagent"
        default: return false
        }
        return true
    }
    r = runSystem(system)
    check(r.outcome == .refused && f.signals.isEmpty, "review: late \(change) change refuses without a signal")
}
// Use elapsed monotonic time rather than assuming a five-second sleep was exact.
f = fake(); f.relaunch = (pid: 77, info: .init(uid: me, startSeconds: 300, startMicroseconds: 0, cpuSeconds: 0), busyPerSecond: 0.5)
var delayed = f.system()
let delayedSleep = delayed.sleep
delayed.sleep = { seconds in await delayedSleep(seconds == RunawayRules.calmWindow ? 8 : seconds) }
r = runSystem(delayed)
check(r.outcome == .calm && abs((r.shareAfter ?? -1) - 0.5) < 0.001, "review: delayed measurement uses actual elapsed time")

f = fake(); f.relaunch = (pid: 77, info: .init(uid: me, startSeconds: 300, startMicroseconds: 0, cpuSeconds: 0), busyPerSecond: 0.5)
var suspended = f.system()
let suspendedSleep = suspended.sleep
suspended.sleep = { seconds in await suspendedSleep(seconds == RunawayRules.calmWindow ? 100 : seconds) }
r = runSystem(suspended)
check(r.outcome == .unverified && r.shareAfter == nil, "review: a suspended measurement is not reported calm")

f = fake(); f.infos[42] = nil
var unreadableBefore = f.system(); unreadableBefore.isAbsent = { _ in false }
r = runSystem(unreadableBefore)
check(r.outcome == .refused && f.signals.isEmpty, "review: unreadable identity is not evidence of exit before action")
f = fake()
var unreadableAfter = f.system(); unreadableAfter.isAbsent = { _ in false }
r = runSystem(unreadableAfter)
check(r.outcome == .unverified && f.signals.count == 1, "review: unreadable identity after SIGTERM is an uncertain outcome")

// MARK: History log
let logDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("runaway-log-\(UUID().uuidString)")
let log = ProcessActionLog(directory: logDir)
check(log.list().isEmpty, "empty log lists nothing")
let older = ProcessActionRecord(id: UUID(), date: Date(timeIntervalSince1970: 1000), name: "a", path: appStorePath, pid: 1,
                                automatic: false, shareBefore: 0.9, highMinutes: 12, outcome: .calm, detail: "d")
let newer = ProcessActionRecord(id: UUID(), date: Date(timeIntervalSince1970: 2000), name: "b", path: appStorePath, pid: 2,
                                automatic: true, shareBefore: 0.8, highMinutes: 40, outcome: .stillBusy, detail: "e")
do { try log.append(older); try log.append(newer) } catch { check(false, "log writes") }
let listed = log.list()
check(listed == [newer, older], "log round-trips newest first")
check(listed.first?.automatic == true && listed.first?.outcome == .stillBusy, "automatic flag and outcome kept")
try? "not json".write(to: logDir.appendingPathComponent("broken.json"), atomically: true, encoding: .utf8)
check(log.list().count == 2, "an unreadable record is skipped, not fatal")
try? FileManager.default.removeItem(at: logDir)

// MARK: Text
let englishRequested = CommandLine.arguments.dropFirst().elementsEqual(["-runawayLanguage", "en"])
check(RunawayText.english == englishRequested, "Arabic by default; English when selected")
check(RunawayText.t("ع", "e") == (englishRequested ? "e" : "ع"), "process labels use the selected language")
check(RunawayText.duration(600).contains("10"), "duration text")
let underAMinute = englishRequested ? "under a minute" : "أقل من دقيقة"
check(RunawayText.duration(20) == underAMinute && RunawayText.cpuTime(5) == underAMinute,
      "under a minute uses the selected language and is not shown as zero")
check(RunawayMonitor.displayName("background-helper-with-a-delibe", path: "/x/background-helper-with-a-deliberately-long-name")
      == "background-helper-with-a-deliberately-long-name", "a cut kernel name shows in full from its path")
check(RunawayMonitor.displayName("bird", path: "/x/other") == "bird", "a different path never renames the process")
check(RunawayText.cpuTime(13 * 3600 + 120).contains("13"), "CPU time in hours")

// MARK: Real owned process (opt-in, takes about a minute)
if ProcessInfo.processInfo.environment["SWEEPLY_RUNAWAY_REAL"] == "1" {
    // realpath, not resolvingSymlinksInPath: the kernel reports /private/var/…, which that method strips.
    let made = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("runaway-real-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
    let dir = URL(fileURLWithPath: realpath(made.path, nil).map { p in defer { free(p) }; return String(cString: p) } ?? made.path)
    let burner = dir.appendingPathComponent("sweeply-burner")
    let built = ProcessInfo.processInfo.environment["SWEEPLY_RUNAWAY_BURNER"] ?? ".build/checks/sweeply-burner"
    try? FileManager.default.copyItem(at: URL(fileURLWithPath: built), to: burner)
    let flag = dir.appendingPathComponent("calm")
    // A stand-in for launchd: start the burner again whenever it exits.
    let keeper = Process()
    keeper.executableURL = URL(fileURLWithPath: "/bin/sh")
    keeper.arguments = ["-c", "for i in 1 2 3; do '\(burner.path)' '\(flag.path)'; done"]
    try? keeper.run()
    Thread.sleep(forTimeInterval: 1.5)
    let pid = RunawayStopper.pids(matching: burner.path).first ?? 0
    let first = ProcessInspector.info(pid)
    check(pid > 0 && first != nil, "real: owned burner found by exact path")
    check(ProcessInspector.path(pid) == burner.path, "real: path read from the kernel")
    Thread.sleep(forTimeInterval: 2)
    if let first, let second = ProcessInspector.info(pid) {
        let share = (second.cpuSeconds - first.cpuSeconds) / 2
        print("real: burner share over 2 s = \(String(format: "%.2f", share))")
        check(share > RunawayRules.cpuThreshold, "real: burner is busy")
        check(first.uid == me, "real: burner is ours")
    }
    let catalog = [KnownProcess(name: "sweeply-burner", paths: [burner.path], arabic: "تجربة", english: "test")]
    let roots = [dir.path + "/"]
    let facts = ProcessFacts(path: ProcessInspector.path(pid), uid: first?.uid, currentUID: me)
    check(RunawayClassifier.classify(name: "sweeply-burner", facts: facts, catalog: catalog, roots: roots).1 == .stoppable,
          "real: owned burner classified stoppable with the test catalog")
    check(RunawayClassifier.classify(name: "sweeply-burner", facts: facts).1 != .stoppable,
          "real: the shipped allowlist never allows it")

    func realStop(_ t: RunawayTarget, catalog: [KnownProcess], roots: [String]) -> RunawayStopResult {
        var out: RunawayStopResult!
        Task { out = await RunawayStopper.stop(t, userFacing: false, system: { var s = ProcessSystem(); s.permitsStop = { _ in true }; return s }(), catalog: catalog, roots: roots); semaphore.signal() }
        semaphore.wait()
        return out
    }
    if let first {
        let wrong = RunawayTarget(pid: pid, startSeconds: first.startSeconds &+ 1, startMicroseconds: first.startMicroseconds,
                                  name: "sweeply-burner", path: burner.path)
        let refused = realStop(wrong, catalog: catalog, roots: roots)
        check(refused.outcome == .refused && ProcessInspector.info(pid) != nil, "real: stale start time refused, process untouched")
        let shipped = realStop(RunawayTarget(pid: pid, startSeconds: first.startSeconds, startMicroseconds: first.startMicroseconds,
                                             name: "sweeply-burner", path: burner.path),
                               catalog: RunawayCatalog.entries, roots: RunawayCatalog.allowedRoots)
        check(shipped.outcome == .refused && ProcessInspector.info(pid) != nil, "real: shipped allowlist refuses an owned look-alike")

        FileManager.default.createFile(atPath: flag.path, contents: Data())   // the relaunch will be calm
        let started = Date()
        let result = realStop(RunawayTarget(pid: pid, startSeconds: first.startSeconds, startMicroseconds: first.startMicroseconds,
                                            name: "sweeply-burner", path: burner.path), catalog: catalog, roots: roots)
        print("real: outcome \(result.outcome.rawValue), after \(String(format: "%.1f", Date().timeIntervalSince(started))) s, share after \(result.shareAfter.map { String(format: "%.2f", $0) } ?? "-"), detail: \(result.detail)")
        let oldGone = ProcessInspector.info(pid).map { $0.startSeconds != first.startSeconds || $0.startMicroseconds != first.startMicroseconds } ?? true
        check(oldGone, "real: the stopped burner exited")
        check(result.outcome == .calm, "real: relaunched copy measured calm")
    }
    keeper.terminate()
    for p in RunawayStopper.pids(matching: burner.path) { kill(p, SIGTERM) }
    Thread.sleep(forTimeInterval: 0.5)
    check(RunawayStopper.pids(matching: burner.path).isEmpty, "real: no burner left running")
    try? FileManager.default.removeItem(at: dir)
}

print("\(total) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
