// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

var failures = 0, total = 0
func check(_ ok: Bool, _ name: String) {
    total += 1
    if !ok { failures += 1; print("FAIL \(name)") }
}

// Commands
check(FanCommand(line: "set 50") == .set(percent: 50), "valid set")
check(FanCommand(line: "set 0") == .set(percent: 0), "lowest set")
check(FanCommand(line: "set 100") == .set(percent: 100), "highest set")
for bad in ["set 101", "set -1", "set", "set 50 1", "set 5.5", "set +5", "set 05", "SET 5", "", "auto now", "rm -rf", "set 99999999999999999999"] {
    check(FanCommand(line: bad) == nil, "rejects \(bad)")
}
for command in [FanCommand.ping, .auto, .renew, .set(percent: 35)] {
    check(FanCommand(line: command.line) == command, "round trip \(command.line)")
}

// Speed stays inside the fan's range
check(FanPolicy.rpm(percent: 0, min: 2317, max: 6800) == 2317, "zero is the fan minimum")
check(FanPolicy.rpm(percent: 100, min: 2317, max: 6800) == 6800, "full is the fan maximum")
check(FanPolicy.rpm(percent: -40, min: 2317, max: 6800) == 2317, "never under the minimum")
check(FanPolicy.rpm(percent: 400, min: 2317, max: 6800) == 6800, "never over the maximum")
check(FanPolicy.rpm(percent: 50, min: 0, max: 6800) == nil, "no minimum means no write")
check(FanPolicy.rpm(percent: 50, min: 7000, max: 6800) == nil, "reversed range means no write")

// Hand-back
check(!FanPolicy.leaseExpired(lastRenew: 100, now: 219), "lease holds")
check(FanPolicy.leaseExpired(lastRenew: 100, now: 220), "lease ends")
check(!FanPolicy.mustReturnToAuto(thermalState: 1), "fair heat keeps the choice")
check(FanPolicy.mustReturnToAuto(thermalState: 2), "serious heat returns fans")
check(FanPolicy.mustReturnToAuto(thermalState: 3), "critical heat returns fans")

// Health rules
let calm = HealthSample(cpu: 0.2, cpuBusySamples: 0, memoryPressure: 1, diskFree: 500_000_000_000, diskTotal: 1_000_000_000_000, thermalState: 0, fanShare: 0, fansHeld: false)
check(HealthRules.issues(calm).isEmpty, "calm Mac has no issues")
var s = calm
s.cpu = 0.95; s.cpuBusySamples = 2
check(HealthRules.issues(s).isEmpty, "short processor spike stays quiet")
s.cpuBusySamples = 3
check(HealthRules.issues(s, topProcess: "Blender").first?.detail.contains("Blender") == true, "busy processor names the program")
s = calm; s.thermalState = 2
check(HealthRules.issues(s).first?.kind == .thermal, "heat reported")
s = calm; s.memoryPressure = 2
check(HealthRules.issues(s).first?.kind == .memory, "memory pressure reported")
s = calm; s.diskFree = 9_000_000_000
check(HealthRules.issues(s).first?.kind == .disk, "low disk reported")
s = calm; s.diskTotal = 0; s.diskFree = 0
check(HealthRules.issues(s).isEmpty, "unknown disk is not a problem")
s = calm; s.fanShare = 0.95
check(HealthRules.issues(s).first?.kind == .fans, "system fans at full reported")
s.fansHeld = true
check(HealthRules.issues(s).isEmpty, "fans the user held are not a problem")
s = calm; s.thermalState = 3; s.diskFree = 1
check(HealthRules.issues(s).first?.kind == .thermal, "heat comes first")
s = calm; s.heavyByCPU = "appstoreagent"
check(HealthRules.issues(s).first(where: { $0.kind == .heavyApp })?.processName == "appstoreagent",
      "heavy CPU action has an explicit process name without parsing display text")
s = calm; s.memoryTotal = 1_000_000_000; s.heavyByMemory = HeavyProcess(name: "fixture", memory: s.memoryTotal)
check(HealthRules.issues(s).first(where: { $0.kind == .heavyApp })?.processName == "fixture",
      "heavy memory action refers to the memory culprit")
s = calm
s.heavyByCPU = "mediaanalysisd"
s.memoryTotal = 1_000_000_000
s.heavyByMemory = HeavyProcess(name: "mediaanalysisd", memory: s.memoryTotal)
check(HealthRules.issues(s).isEmpty, "scheduled media analysis does not create process-specific warnings")
check(HealthRules.heavyStreak(previous: "mediaanalysisd", current: "mediaanalysisd", cpu: 183).confirmed == nil,
      "high media-analysis CPU does not confirm a process warning")
s.cpu = 0.95
s.cpuBusySamples = 3
let deviceWarning = HealthRules.issues(s, topProcess: "mediaanalysisd").first
check(deviceWarning?.kind == .cpu && deviceWarning?.localizedDetail(english: true).contains("mediaanalysisd") == false,
      "independent device-wide CPU warnings remain generic when media analysis is the busiest")
check(HealthRules.issues(calm).allSatisfy { $0.processName == nil }, "unrelated health issues have no process stop target")
let now = Date()
check(HealthRules.shouldNotify(lastNotified: nil, now: now), "first alert sent")
check(!HealthRules.shouldNotify(lastNotified: now.addingTimeInterval(-3600), now: now), "repeat stays quiet")
check(HealthRules.shouldNotify(lastNotified: now.addingTimeInterval(-6 * 3600), now: now), "repeat allowed after six hours")

// Alarms
var a = calm
a.uptimeDays = 6.9
check(!HealthRules.needsRestart(a), "six days needs no restart")
a.uptimeDays = 7
check(HealthRules.issues(a).contains { $0.kind == .restart }, "a week asks for restart")
a.uptimeDays = 3; a.swapUsed = 4_000_000_000
check(HealthRules.needsRestart(a), "three heavy days ask for restart")
a.uptimeDays = 2
check(!HealthRules.needsRestart(a), "fresh start never asks")
a = calm; a.swapUsed = 6_000_000_000
check(HealthRules.issues(a).contains { $0.kind == .memory }, "heavy swap reported")
a = calm; a.cacheGrowth = 1_999_999_999
check(HealthRules.issues(a).isEmpty, "small cache growth stays quiet")
a.cacheGrowth = 2_000_000_000
check(HealthRules.issues(a).first?.kind == .cache, "cache growth reported")
check(HealthRules.cacheBaseline(saved: nil, current: 5) == 5, "first reading sets baseline")
check(HealthRules.cacheBaseline(saved: 9, current: 5) == 5, "baseline follows cleaning down")
check(HealthRules.cacheBaseline(saved: 5, current: 9) == 5, "growth keeps baseline")
a = calm; a.memoryTotal = 100; a.heavyByMemory = HeavyProcess(name: "Blender", memory: 24)
check(HealthRules.issues(a).isEmpty, "normal app memory stays quiet")
a.heavyByMemory = HeavyProcess(name: "Blender", memory: 25)
check(HealthRules.issues(a).first?.detail.contains("Blender") == true, "heavy app named")
check(HealthRules.heavyStreak(previous: nil, current: "X", cpu: 90).confirmed == nil, "one busy reading is not heavy")
check(HealthRules.heavyStreak(previous: "X", current: "X", cpu: 90).confirmed == "X", "two busy readings are heavy")
check(HealthRules.heavyStreak(previous: "Y", current: "X", cpu: 90).confirmed == nil, "different program restarts count")
check(HealthRules.heavyStreak(previous: "X", current: "X", cpu: 50).confirmed == nil, "calm program is fine")
check(HealthRules.heavyStreak(previous: "kernel_task", current: "kernel_task", cpu: 300).confirmed == nil, "system process ignored")
check(HealthRules.uptimeText(days: 0.4) == "أقل من يوم", "under a day")
check(HealthRules.uptimeText(days: 2.2) == "يومين", "two days")
let reminded = Date(timeIntervalSince1970: 1_800_000_000), gigabyte: Int64 = 1_000_000_000
check(HealthRules.reminderDue(bytes: gigabyte, lastBytes: 0, last: nil, now: reminded), "first cleanup reminder")
check(!HealthRules.reminderDue(bytes: 11 * gigabyte, lastBytes: 10 * gigabyte, last: reminded, now: reminded.addingTimeInterval(6 * 86_400)), "no daily cleanup reminder")
check(HealthRules.reminderDue(bytes: 10 * gigabyte, lastBytes: 10 * gigabyte, last: reminded, now: reminded.addingTimeInterval(7 * 86_400)), "cleanup reminder after a week")
check(HealthRules.reminderDue(bytes: 20 * gigabyte, lastBytes: 10 * gigabyte, last: reminded, now: reminded.addingTimeInterval(86_400)), "cleanup reminder when the amount doubles")
check(HealthRules.uptimeText(days: 12) == "12 يوم", "many days, in the digits used everywhere else")
check(!HealthRules.shouldNotify(lastNotified: now.addingTimeInterval(-7 * 3600), now: now, kind: .restart), "restart repeats daily only")

// Battery report
let report = BatteryHealth.parse("Battery Information:\n  Health Information:\n          Cycle Count: 153\n          Condition: Normal\n          Maximum Capacity: 94%\n")
check(report == BatteryHealth(maximumCapacity: 94, cycles: 153, condition: "Normal"), "battery report parsed")
check(BatteryHealth.parse("nothing here") == BatteryHealth(), "missing report stays unknown")

// Login agent
let agent = LoginLaunch.agent(executable: "/a/b/Sweeply")
check((agent["ProgramArguments"] as? [String]) == ["/a/b/Sweeply", "--background"], "agent starts in background")
check(agent["RunAtLoad"] as? Bool == true, "agent runs at login")
check(agent["KeepAlive"] == nil, "quitting Sweeply stays quit")

print("Fan and health checks: \(total - failures)/\(total) passed")
exit(failures == 0 ? 0 : 1)
