// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

// Maintenance and security, startup signers, network speed and the language helpers they show.
// Every system command here is a fake one: nothing is restarted, cleared or rebuilt on the Mac that runs this.

var checks = 0, failures = 0
func check(_ passed: @autoclosure () -> Bool, _ name: String) {
    checks += 1
    if !passed() { failures += 1; print("FAIL \(name)") }
}
/// Held in memory for this process only, so the checks leave no settings file behind.
func speak(_ language: String) { UserDefaults.standard.setVolatileDomain([AppLanguage.preferenceKey: language], forName: UserDefaults.argumentDomain) }

final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [[String]] = []
    var calls: [[String]] { lock.withLock { list } }
    func add(_ call: [String]) { lock.withLock { list.append(call) } }
}

// MARK: Protection

let now = Date(timeIntervalSince1970: 1_800_000_000)
let healthy: [String: String] = [
    "fdesetup": "FileVault is On.", "socketfilterfw": "Firewall is enabled. (State = 1)", "spctl": "assessments enabled",
    "csrutil": "System Integrity Protection status: enabled.", "sysadminctl": "2026-12-29 sysadminctl[1:2] screenLock delay is immediate",
    "launchctl": "disabled services = {\n\t\"com.openssh.sshd\" => disabled\n\t\"com.apple.screensharing\" => disabled\n}",
]
func read(_ changes: [String: String?] = [:], updates: [String: Any]? = [:], login: [String: Any]? = [:],
          definitions: Date? = now.addingTimeInterval(-10 * 86_400), recorder: Recorder? = nil) -> [ProtectionCheck.Kind: ProtectionCheck] {
    let answers = healthy.merging(changes.compactMapValues { $0 }) { $1 }
    let silent = Set(changes.filter { $0.value == nil }.keys)
    let result = ProtectionReader.read(
        run: { path, arguments in
            recorder?.add([path] + arguments)
            let tool = (path as NSString).lastPathComponent
            return silent.contains(tool) ? nil : answers[tool].map { .init(status: 0, output: $0) }
        },
        plist: { $0.contains("SoftwareUpdate") ? updates : login }, modified: { _ in definitions }, now: now)
    return Dictionary(uniqueKeysWithValues: result.map { ($0.kind, $0) })
}

let commands = Recorder()
let good = read(recorder: commands)
check(good.count == ProtectionCheck.Kind.allCases.count, "every protection is reported once")
check(good.values.allSatisfy { $0.state == .good }, "a protected Mac has nothing to review")
check(Set(commands.calls) == [["/usr/bin/fdesetup", "status"], ["/usr/libexec/ApplicationFirewall/socketfilterfw", "--getglobalstate"], ["/usr/sbin/spctl", "--status"],
                              ["/usr/bin/csrutil", "status"], ["/usr/sbin/sysadminctl", "-screenLock", "status"], ["/bin/launchctl", "print-disabled", "system"]],
      "only status commands run, never one that changes a setting")

let problems: [(ProtectionCheck.Kind, String, String)] = [
    (.fileVault, "fdesetup", "FileVault is Off."), (.firewall, "socketfilterfw", "Firewall is disabled. (State = 0)"),
    (.gatekeeper, "spctl", "assessments disabled"), (.integrity, "csrutil", "System Integrity Protection status: disabled."),
    (.integrity, "csrutil", "System Integrity Protection status: enabled (Custom Configuration)."), (.screenLock, "sysadminctl", "screenLock is off"),
    (.remoteAccess, "launchctl", "disabled services = {\n\t\"com.openssh.sshd\" => enabled\n}"),
]
for (kind, tool, answer) in problems {
    let result = read([tool: answer])
    check(result[kind]?.state == .attention, "\(kind.rawValue): \(answer.prefix(60))")
    check(result.values.filter { $0.state != .good }.count == 1, "\(kind.rawValue) changes only its own row")
}
check(read(["launchctl": "\"com.openssh.sshd\" => enabled\n\"com.apple.screensharing\" => enabled"])[.remoteAccess]?.value == "SSH, Screen Sharing", "remote access names what is open")
for (kind, tool) in [(ProtectionCheck.Kind.fileVault, "fdesetup"), (.firewall, "socketfilterfw"), (.gatekeeper, "spctl"), (.integrity, "csrutil"), (.screenLock, "sysadminctl"), (.remoteAccess, "launchctl")] {
    check(read([tool: nil])[kind]?.state == .unknown, "\(kind.rawValue): no answer is unknown, not fine")
    if kind != .remoteAccess { check(read([tool: "something new"])[kind]?.state == .unknown, "\(kind.rawValue): an answer we do not know is unknown") }
}
check(read(definitions: now.addingTimeInterval(-91 * 86_400))[.malwareData]?.state == .attention, "old malware definitions need review")
check(read(definitions: nil)[.malwareData]?.state == .unknown, "missing malware definitions are unknown")
check(read(updates: ["CriticalUpdateInstall": false])[.updates]?.state == .attention, "security updates turned off")
check(read(updates: ["AutomaticCheckEnabled": true, "CriticalUpdateInstall": true, "ConfigDataInstall": true])[.updates]?.state == .good, "security updates turned on")
check(read(updates: nil)[.updates]?.state == .unknown, "unreadable update settings are unknown")
check(read(login: ["autoLoginUser": "someone"])[.automaticLogin]?.state == .attention, "automatic login needs review")
check(read(login: ["autoLoginUser": ""])[.automaticLogin]?.state == .good, "an empty automatic login is off")
for language in ["ar", "en"] {
    speak(language)
    for kind in ProtectionCheck.Kind.allCases {
        for state in [ProtectionCheck.State.good, .attention, .unknown] {
            let row = ProtectionCheck(kind: kind, state: state, value: "X")
            check(!row.title.isEmpty && !row.detail.isEmpty && !row.symbol.isEmpty, "\(language) \(kind.rawValue) has words")
        }
        check(ProtectionCheck(kind: kind, state: .good).detail != ProtectionCheck(kind: kind, state: .attention).detail, "\(language) \(kind.rawValue): on and off read differently")
    }
}
check(ProtectionCheck.Kind.allCases.filter { ProtectionCheck(kind: $0, state: .good).settings == nil } == [.integrity], "every other protection opens its settings page")

// MARK: Upkeep

speak("en")
for task in UpkeepTask.allCases {
    let recorder = Recorder()
    var scripts: [String] = []
    let outcome = await task.run(runner: { path, arguments in recorder.add([path] + arguments); return .init(status: 0, output: "") },
                                 authorize: { scripts.append($0); return .done })
    check(outcome == .done, "\(task.rawValue) finishes")
    if task.needsAdministrator {
        check(recorder.calls.isEmpty && scripts == [task.script], "\(task.rawValue) runs only through macOS's own permission window")
        let cancelled = await task.run(runner: { _, _ in nil }, authorize: { _ in .cancelled })
        check(cancelled == .cancelled, "\(task.rawValue): cancelling is not a failure")
    } else {
        check(scripts.isEmpty && recorder.calls == task.commands, "\(task.rawValue) runs its own commands in order")
        let failing = Recorder()
        let failed = await task.run(runner: { path, arguments in failing.add([path] + arguments); return .init(status: 1, output: "no process\n") })
        check(failed == .failed("no process") && failing.calls.count == 1, "\(task.rawValue) stops at the first failure and says why")
        let missing = await task.run(runner: { _, _ in nil })
        check(missing != .done, "\(task.rawValue): a tool that never ran is a failure")
    }
    check(task.commands.allSatisfy { FileManager.default.isExecutableFile(atPath: $0[0]) }, "\(task.rawValue) uses tools this macOS has")
    check(!task.purpose.isEmpty && !task.title.isEmpty, "\(task.rawValue) says when it helps")
}
let words = UpkeepTask.allCases.flatMap(\.commands).flatMap { $0 }
check(!words.contains { ["rm", "/bin/rm", "sudo", "defaults", "-9", "-KILL"].contains($0) }, "no upkeep command deletes files, changes settings or forces a kill")
check(UpkeepTask.allCases.filter { $0.warning != nil } == [.spotlight, .finder], "the two that interrupt work ask first")
check(UpkeepTask.dns.script == "'/usr/bin/dscacheutil' '-flushcache' && '/usr/bin/killall' '-HUP' 'mDNSResponder'", "the administrator script is fixed and quoted")

check(SystemCommand.run("/bin/echo", ["hello"]) == .init(status: 0, output: "hello\n"), "a command's answer comes back")
check(SystemCommand.run("/nonexistent/tool", []) == nil, "a missing tool has no answer")

// MARK: Startup signers

check(ProgramSigner.read("/bin/ls") == .apple, "a macOS tool is signed by Apple")
check(ProgramSigner.read("/bin/sh") == .script && ProgramSigner.read("/usr/bin/osascript") == .script, "a shell is reported as a script, not as Apple")
check(ProgramSigner.read("/nonexistent/tool") == nil && ProgramSigner.read("relative") == nil, "a program that cannot be read has no signer")
check(ProgramSigner.name(from: "Developer ID Application: Google LLC (EQHXZ8M8AV)") == "Google LLC", "the developer's name without the certificate words")
check(ProgramSigner.name(from: "Developer ID Application: A (B) Studio (TEAM123456)") == "A (B) Studio", "brackets in a name stay")
check(ProgramSigner.name(from: "Apple Mac OS Application Signing") == "App Store", "App Store apps are named after the store")

let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sweeply-care-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let script = folder.appendingPathComponent("task"), plain = folder.appendingPathComponent("plain")
try Data("#!/bin/zsh\ntrue\n".utf8).write(to: script)
try Data("plain".utf8).write(to: plain)
check(ProgramSigner.read(script.path) == .script, "a script file is a script")
check(ProgramSigner.read(plain.path) == .unknown, "an unsigned file has no known developer")
func startup(_ name: String, _ values: [String: Any]) throws {
    try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0).write(to: folder.appendingPathComponent(name + ".plist"))
}
try startup("empty", [:]); try startup("apple", ["Label": "apple", "Program": "/bin/ls"]); try startup("gone", ["ProgramArguments": [folder.path + "/gone"]])
let report = LoginItemsService.inspect(roots: [(folder, .user)], runner: { _ in .init(status: 0, output: "") }, actionReason: { _ in nil })
let startupItems = Dictionary(uniqueKeysWithValues: report.items.map { ($0.label, $0) })
check(startupItems["empty"]?.startsNothing == true && startupItems["empty"]?.signer == nil, "an empty startup file starts nothing")
check(startupItems["apple"]?.signer == .apple && startupItems["apple"]?.startsNothing == false, "a startup item shows who signed its program")
check(startupItems["gone"]?.programState == .missing && startupItems["gone"]?.signer == nil, "a missing program has no signer")

// MARK: Unused apps

func app(_ days: Double?) -> AppInfo {
    AppInfo(url: folder, name: "App", bundleID: "app", version: "1", size: 1, lastUsed: days.map { now.addingTimeInterval(-$0 * 86_400) })
}
check(app(183).isUnused(now: now) && !app(181).isUnused(now: now), "unused means six months")
check(!app(nil).isUnused(now: now), "an app macOS has no record of is not called unused")

// MARK: Network

func counters(_ received: UInt64, _ sent: UInt64) -> NetworkCounters { .init(ports: ["en0": .init(received: received, sent: sent)]) }
let start = counters(1_000, 500)
let speed = NetworkSpeed(from: start, to: counters(21_000, 4_500), seconds: 2)
check(speed?.download == 10_000 && speed?.upload == 2_000, "speed is bytes over time")
let wrapped = NetworkSpeed(from: counters(UInt64(UInt32.max) - 999, 0), to: counters(3_000, 0), seconds: 2)
check(wrapped?.download == 2_000, "a total that starts over at 4 GB keeps its speed")
check(NetworkSpeed(from: counters(3_000_000_000, 900), to: counters(10, 1_000), seconds: 1).map { $0.download == 0 && $0.upload == 100 } == true, "a replaced port is not a burst of traffic")
check(NetworkSpeed(from: start, to: .init(ports: ["en0": .init(received: 1_000, sent: 500), "en7": .init(received: 9_000_000, sent: 9)]), seconds: 1)?.download == 0, "a new port waits for its second reading")
check(NetworkSpeed(from: start, to: start, seconds: 0) == nil, "two readings at once are not a speed")
check(NetworkCounters.counts("en0") && NetworkCounters.counts("pdp_ip0") && !["lo0", "utun3", "bridge0", "awdl0", "ap1"].contains(where: NetworkCounters.counts), "only real ports count")
speak("en"); check(NetworkSpeed.text(1_500_000) == "1.5 MB/s", "speed in English"); check(NetworkSpeed.text(-5).hasSuffix("/s"), "never negative")
if let table = SystemCommand.run("/usr/sbin/netstat", ["-ibn"])?.output, let mine = NetworkCounters.current() {
    // Same totals as Apple's own tool, up to the 4 GB cut. A little traffic may pass between the two readings.
    var ports = Set<String>()
    for line in table.split(separator: "\n") {
        let columns = line.split(separator: " ")
        guard let name = columns.first.map({ $0.replacingOccurrences(of: "*", with: "") }), NetworkCounters.counts(name), columns.count > 8, columns[2].hasPrefix("<Link") else { continue }
        // The address column is empty for some ports, so count from the end: Ibytes is the fifth from last.
        let theirs = (UInt64(columns[columns.count - 5]) ?? 0) % (1 << 32), ours = (mine.ports[name]?.received ?? 0) % (1 << 32)
        check(max(theirs, ours) - min(theirs, ours) <= 100_000_000, "\(name) matches netstat (\(theirs) and \(ours))")
        ports.insert(name)
    }
    check(ports == Set(mine.ports.keys), "the same ports as netstat")
}

// MARK: Language

check(!AppLanguage.readsRightToLeft("_cacache") && !AppLanguage.readsRightToLeft("~/Downloads") && !AppLanguage.readsRightToLeft("2026"), "Latin names and numbers read left to right")
check(AppLanguage.readsRightToLeft("ملف (1).pdf") && AppLanguage.readsRightToLeft("_صور"), "Arabic names read right to left")
check(AppLanguage.isolated("a").unicodeScalars.map(\.value) == [0x2068, 0x61, 0x2069], "a name is isolated from the text around it")
speak("ar")
func files(_ count: Int) -> String { AppLanguage.counted(count, one: "ملف واحد", two: "ملفين", few: "ملفات", many: "ملف") }
check([1, 2, 3, 10, 11, 99, 100, 103].map(files) == ["ملف واحد", "ملفين", "3 ملفات", "10 ملفات", "11 ملف", "99 ملف", "100 ملف", "103 ملفات"], "Arabic nouns follow their number")
check(AppLanguage.number(1_234_567) == "1,234,567", "Arabic numbers use the digits of file sizes")
check(!AppLanguage.date(now).unicodeScalars.contains { (0x0660...0x0669).contains($0.value) }, "Arabic dates use the same digits")

try? FileManager.default.removeItem(at: folder)
print("\(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
