// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import AppKit
import Darwin

@main struct Checks {
    @MainActor static func main() async {
        var count = 0, failures = 0
        func check(_ ok: Bool, _ label: String) { count += 1; if !ok { failures += 1; print("FAIL \(label)") } }
        let uid = getuid()
        func target(pid: Int32 = 424242, start: UInt64 = 100, uid owner: uid_t? = nil, parent: Int32 = 2,
                    path: String = "/Users/fixture/bin/worker", gui: Bool = false, bundle: String? = nil) -> ManagedProcessSnapshot {
            .init(pid: pid, startSeconds: start, startMicroseconds: 5, uid: owner ?? uid, parentPID: parent,
                  parentName: "parent", path: path, appName: gui ? "Fixture app" : nil, bundleID: bundle, userFacing: gui)
        }
        func guidance(_ p: ManagedProcessSnapshot) -> ProcessGuidance { ManualProcessPolicy.guidance(p, currentUID: uid, ownPID: 999999) }
        check(guidance(target()).action == .stopWorker, "owned standalone worker requires manual request")
        check(guidance(target(path: "/Applications/Fixture.app/Contents/MacOS/Fixture", gui: true, bundle: "owned.fixture")).action == .quitApplication, "regular owned app uses app quit")
        for name in ["WindowServer", "kernel_task", "launchd", "loginwindow", "Finder", "Dock", "SystemUIServer", "zsh", "bash", "sshd", "sudo"] {
            check(guidance(target(path: "/Users/fixture/bin/" + name)).action == .protectedProcess, "protected role \(name) is not stoppable even from another path")
        }
        for root in ManualProcessPolicy.systemRoots {
            check(guidance(target(path: root + "ffmpeg")).action == .protectedProcess, "system root \(root) is protected regardless of worker-like name")
        }
        check(guidance(target(uid: 0)).action == .protectedProcess, "root process blocked")
        check(guidance(target(uid: uid &+ 1)).action == .protectedProcess, "other account blocked")
        check(guidance(target(pid: 1)).action == .protectedProcess, "PID1 blocked")
        check(guidance(target(pid: 999999)).action == .protectedProcess, "controller itself blocked")
        check(guidance(target(gui: true, bundle: "app.sweeply.Sweeply")).action == .protectedProcess, "Sweeply uses its dedicated exit action")
        check(guidance(target(path: "/Applications/Editor.app/Contents/Helpers/node")).action == .protectedProcess, "embedded app component is not killed individually")
        check(guidance(target(path: "relative/worker")).action == .protectedProcess, "relative path blocked")
        check(guidance(target(path: "/Users/fixture/../bin/worker")).action == .protectedProcess, "dot-dot path blocked")
        check(guidance(target(path: "/opt/homebrew/Cellar/ffmpeg/1/bin/ffmpeg")).impact.contains("التصدير"), "video work describes interrupted export")
        check(guidance(target(path: "/Users/fixture/.nvm/node")).impact.contains("خادم"), "runtime warns about live services")
        check(guidance(target(path: "/Users/fixture/browser/chrome-headless-shell")).description.contains("متصفح"), "headless browser is explained as potential work")
        check(guidance(target()).description.contains("معندناش دليل"), "unknown process is not labelled unnecessary")
        let rows = SystemMonitor.parseProcesses(Data("10 484.5 100 ffmpeg\n11 2 9999 node\n0 3 8 bad\n12 nan 2 bad\n13 9 -1 bad\n14 5 9223372036854775807 bad\n".utf8), sort: .cpu)
        check(rows.count == 2 && rows.first?.id == 10 && rows.first?.cpu == 484.5, "CPU above100 preserved; malformed/overflow data rejected")
        let memoryRows = SystemMonitor.parseProcesses(Data("10 484.5 100 ffmpeg\n11 2 9999 node\n".utf8), sort: .memory)
        check(memoryRows.first?.id == 11 && memoryRows.first?.memory == 9999 * 1024, "memory sort uses all samples and converts RSS correctly")
        let many = (1...20).map { "\($0) \($0) 1 worker" }.joined(separator: "\n")
        check(SystemMonitor.parseProcesses(Data(many.utf8), sort: .cpu).count == 10, "display is bounded to ten processes")
        let original = target()
        @MainActor final class Fake {
            var current: ManagedProcessSnapshot?
            var signals: [Int32] = []
            var appRequests = 0
            var exits = true
            var unreadable = false
            var reused: ManagedProcessSnapshot?
            func system(uid: uid_t) -> ManualProcessSystem {
                var s = ManualProcessSystem(); s.currentUID = uid; s.ownPID = 999999
                s.inspect = { _ in self.current }
                s.absent = { _ in self.current == nil && !self.unreadable }
                s.signal = { _, sig in self.signals.append(sig); if self.exits { self.current = self.reused }; return 0 }
                s.quitApplication = { _ in self.appRequests += 1; if self.exits { self.current = nil }; return true }
                s.sleep = { _ in }
                return s
            }
        }
        for altered in [target(start: 101), target(uid: 0), target(parent: 3), target(path: "/Users/fixture/bin/other"), target(gui: true)] {
            let f = Fake(); f.current = altered
            let result = await ManualProcessStopper.stop(original, system: f.system(uid: uid))
            check(result.outcome == .refused && f.signals.isEmpty && f.appRequests == 0, "changed identity/owner/parent/path/role refuses before action")
        }
        var f = Fake(); f.current = original
        var result = await ManualProcessStopper.stop(original, system: f.system(uid: uid))
        check(result.outcome == .stopped && f.signals == [SIGTERM] && f.appRequests == 0, "one worker SIGTERM and verified exit")
        f = Fake(); f.current = original; f.exits = false
        result = await ManualProcessStopper.stop(original, system: f.system(uid: uid))
        check(result.outcome == .didNotExit && f.signals == [SIGTERM], "ignored request is not escalated or retried")
        f = Fake(); f.current = original; f.unreadable = true
        result = await ManualProcessStopper.stop(original, system: f.system(uid: uid))
        check(result.outcome == .unverified && f.signals == [SIGTERM], "unreadability after request is uncertain")
        f = Fake(); f.current = original; f.reused = target(start: 200)
        result = await ManualProcessStopper.stop(original, system: f.system(uid: uid))
        check(result.outcome == .stopped && f.signals.count == 1, "reused PID is never signalled again")
        let app = target(path: "/Applications/Fixture.app/Contents/MacOS/Fixture", gui: true, bundle: "owned.fixture")
        f = Fake(); f.current = app
        result = await ManualProcessStopper.stop(app, system: f.system(uid: uid))
        check(result.outcome == .stopped && f.appRequests == 1 && f.signals.isEmpty, "app termination never uses worker signal")
        f = Fake(); f.current = app; f.exits = false
        result = await ManualProcessStopper.stop(app, system: f.system(uid: uid))
        check(result.outcome == .quitRequested && f.appRequests == 1 && f.signals.isEmpty, "pending app save/quit is not falsely confirmed")
        f = Fake(); f.current = original
        var errorSystem = f.system(uid: uid); errorSystem.signal = { _, _ in errno = EPERM; return -1 }
        result = await ManualProcessStopper.stop(original, system: errorSystem)
        check(result.outcome == .failed && f.current != nil, "permission error never requests elevation")
        f = Fake(); f.current = nil
        result = await ManualProcessStopper.stop(original, system: f.system(uid: uid))
        check(result.outcome == .stopped && f.signals.isEmpty && f.appRequests == 0, "already-exited target is reported without an action")
        f = Fake(); f.current = nil; f.unreadable = true
        result = await ManualProcessStopper.stop(original, system: f.system(uid: uid))
        check(result.outcome == .refused && f.signals.isEmpty, "unreadable target before action is not a confirmed exit")
        f = Fake(); f.current = app
        let vanishedApp = f
        var vanishedSystem = f.system(uid: uid)
        vanishedSystem.quitApplication = { _ in vanishedApp.current = nil; return false }
        result = await ManualProcessStopper.stop(app, system: vanishedSystem)
        check(result.outcome == .stopped && f.signals.isEmpty, "app exiting during the request is not falsely failed")
        let logDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("manual-process-log-\(UUID().uuidString)")
        let log = ProcessActionLog(directory: logDir)
        f = Fake(); f.current = original
        let controller = ManualProcessController(log: log, system: f.system(uid: uid))
        await controller.stop(original, cpu: 484.5)
        check(log.list().count == 1 && log.list().first?.outcome == .stopped && log.list().first?.automatic == false, "manual result recorded in existing process history")
        check(controller.result?.outcome == .stopped && controller.actingID == nil, "result survives target leaving the table")
        try? FileManager.default.removeItem(at: logDir)
        // A process read finishing after the pane closes must not publish stale actionable rows.
        final class SlowReader: @unchecked Sendable {
            let lock = NSLock()
            let gate = DispatchSemaphore(value: 0)
            var total = 0
            var calls: Int { lock.lock(); defer { lock.unlock() }; return total }
            func read(_ sort: SystemMonitor.ProcessSort) -> [ProcessUsage]? {
                lock.lock(); total += 1; let call = total; lock.unlock()
                if call == 1 { gate.wait() }
                return [ProcessUsage(id: call == 1 ? 98764 : 98765, name: "synthetic", cpu: 1, memory: 2)]
            }
        }
        func until(_ condition: () -> Bool) async -> Bool {
            for _ in 0..<600 {
                if condition() { return true }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return false
        }
        let slow = SlowReader()
        let stoppedMonitor = SystemMonitor(processReader: { slow.read($0) })
        stoppedMonitor.start()
        let started = await until { slow.calls == 1 }
        check(started, "fixture slow process read started")
        stoppedMonitor.stop(); slow.gate.signal()
        try? await Task.sleep(for: .milliseconds(60))
        check(stoppedMonitor.processes.isEmpty, "pane exit rejects a late process read")
        let ordered = SlowReader()
        let orderedMonitor = SystemMonitor(processReader: { ordered.read($0) })
        orderedMonitor.start()
        _ = await until { ordered.calls == 1 }
        orderedMonitor.processSort = .memory
        let updated = await until { orderedMonitor.processes.first?.id == 98765 }
        check(updated, "new sort gets a fresh read while older read is blocked")
        ordered.gate.signal()
        try? await Task.sleep(for: .milliseconds(60))
        check(orderedMonitor.processes.first?.id == 98765, "older sort read cannot overwrite fresh rows")
        orderedMonitor.stop()
        let failedMonitor = SystemMonitor(processReader: { _ in nil })
        failedMonitor.start()
        _ = await until { failedMonitor.processError != nil }
        check(failedMonitor.processRows.isEmpty && failedMonitor.processError != nil, "read failure is explicit and exposes no actionable stale rows")
        failedMonitor.stop()
        let scrollingReader = SlowReader()
        let scrollingMonitor = SystemMonitor(processReader: { scrollingReader.read($0) })
        scrollingMonitor.start()
        _ = await until { scrollingReader.calls == 1 }
        scrollingMonitor.setScrolling(true)
        scrollingReader.gate.signal()
        try? await Task.sleep(for: .milliseconds(60))
        check(scrollingMonitor.processes.isEmpty, "in-flight read does not publish during scrolling")
        let sample = scrollingMonitor.cpu
        scrollingMonitor.refresh()
        scrollingMonitor.refreshProcessList()
        check(scrollingReader.calls == 1 && scrollingMonitor.cpu == sample, "scrolling suppresses fresh reads and ring updates")
        scrollingMonitor.setScrolling(false)
        _ = await until { scrollingMonitor.processes.first?.id == 98765 }
        check(scrollingMonitor.processes.first?.id == 98765, "idle refreshes latest readings after scrolling")
        scrollingMonitor.stop()
        scrollingMonitor.setScrolling(false)
        check(scrollingReader.calls == 2, "exited monitor does not resume reads")
        check(SystemMonitor.RefreshInterval(storedValue: 99) == .balanced, "unsupported stored interval uses the five-second default")
        let cadence = SystemMonitor(processReader: { _ in [] })
        cadence.start(interval: .fast)
        cadence.setRefreshInterval(.relaxed)
        try? await Task.sleep(for: .milliseconds(2400))
        check(cadence.usageUpdatedAt == nil, "changing to ten seconds cancels the old two-second timer")
        cadence.setRefreshInterval(.fast)
        let sampled = await until { cadence.usageUpdatedAt != nil }
        check(sampled, "a new complete reading is timestamped on the changed cadence")
        cadence.setScrolling(true)
        let heldTimestamp = cadence.usageUpdatedAt
        cadence.refresh()
        check(cadence.usageUpdatedAt == heldTimestamp, "scrolling keeps the last successful reading timestamp")
        cadence.setScrolling(false)
        check(cadence.usageUpdatedAt != heldTimestamp, "scroll idle takes a fresh timestamped reading")
        cadence.stop()
        let stoppedTimestamp = cadence.usageUpdatedAt
        cadence.setRefreshInterval(.balanced)
        cadence.refresh()
        check(cadence.usageUpdatedAt == stoppedTimestamp, "changing the setting on an inactive monitor does not sample")
        var diskReads = 0
        let diskMonitor = SystemMonitor(processReader: { _ in [] }, diskReader: { diskReads += 1; return (100, 50) })
        diskMonitor.start()
        diskMonitor.refresh(); diskMonitor.refresh()
        check(diskReads == 1 && diskMonitor.diskTotal == 100, "ticks inside the disk interval reuse the last free-space reading")
        diskMonitor.stop(); diskMonitor.refresh()
        check(diskReads == 1, "a paused monitor does not read free space")
        diskMonitor.start()
        check(diskReads == 2, "showing the window again reads free space straight away")
        diskMonitor.stop()
        var failedReads = 0
        let failedDisk = SystemMonitor(processReader: { _ in [] }, diskReader: { failedReads += 1; return (0, 0) })
        failedDisk.start(); failedDisk.refresh()
        check(failedReads == 2, "a failed free-space reading is retried on the next tick")
        failedDisk.stop()
        print("\(count) checks, \(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }
}
