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
let now = Date()
check(HealthRules.shouldNotify(lastNotified: nil, now: now), "first alert sent")
check(!HealthRules.shouldNotify(lastNotified: now.addingTimeInterval(-3600), now: now), "repeat stays quiet")
check(HealthRules.shouldNotify(lastNotified: now.addingTimeInterval(-6 * 3600), now: now), "repeat allowed after six hours")

// Login agent
let agent = LoginLaunch.agent(executable: "/a/b/Sweeply")
check((agent["ProgramArguments"] as? [String]) == ["/a/b/Sweeply", "--background"], "agent starts in background")
check(agent["RunAtLoad"] as? Bool == true, "agent runs at login")
check(agent["KeepAlive"] == nil, "quitting Sweeply stays quit")

print("Fan and health checks: \(total - failures)/\(total) passed")
exit(failures == 0 ? 0 : 1)
