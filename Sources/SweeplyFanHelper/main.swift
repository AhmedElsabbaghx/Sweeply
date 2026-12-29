// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import FanCore

// Root helper. It does one thing: hold the fans at a share of their own range for the user who
// installed it, and hand them back to macOS on request, on silence, on heat and on exit.

guard let ownerArg = CommandLine.arguments.dropFirst().first, let owner = uid_t(ownerArg), let smc = SMC() else { exit(64) }

let manualMode: UInt8 = 1
var savedModes: [Int: UInt8] = [:]
var savedTest: UInt8?
var forced = false
var lastRenew = ProcessInfo.processInfo.systemUptime

func returnToAuto() {
    for fan in smc.fans() { smc.write("F\(fan.id)Md", [savedModes[fan.id] ?? fan.mode]) }
    if let savedTest { smc.write("Ftst", [savedTest]) }
    savedModes = [:]
    savedTest = nil
    forced = false
}

func hold(percent: Int) -> String {
    if FanPolicy.mustReturnToAuto(thermalState: ProcessInfo.processInfo.thermalState.rawValue) {
        returnToAuto()
        return "err hot"
    }
    let fans = smc.fans()
    guard !fans.isEmpty else { return "err nofans" }
    if !forced {
        savedModes = Dictionary(uniqueKeysWithValues: fans.map { ($0.id, $0.mode) })
        if smc.has("Ftst") {
            savedTest = smc.readByte("Ftst")
            smc.write("Ftst", [1])
        }
    }
    for fan in fans {
        guard let rpm = FanPolicy.rpm(percent: percent, min: fan.minRPM, max: fan.maxRPM) else { returnToAuto(); return "err range" }
        // macOS can take a few seconds to let go of the fan after the test flag is set.
        var taken = false
        for _ in 0..<60 {
            smc.write("F\(fan.id)Md", [manualMode])
            if smc.readByte("F\(fan.id)Md") == manualMode { taken = true; break }
            usleep(100_000)
        }
        let target = withUnsafeBytes(of: rpm) { Array($0) }
        guard taken, smc.write("F\(fan.id)Tg", target) else { returnToAuto(); return "err write" }
    }
    forced = true
    lastRenew = ProcessInfo.processInfo.systemUptime
    return "ok"
}

func respond(to line: String) -> String {
    switch FanCommand(line: line) {
    case .ping: return forced ? "ok forced" : "ok auto"
    case .auto: returnToAuto(); return "ok"
    case .renew: lastRenew = ProcessInfo.processInfo.systemUptime; return forced ? "ok" : "err released"
    case .set(let percent): return hold(percent: percent)
    case nil: return "err command"
    }
}

var stopSources: [DispatchSourceSignal] = []
for number in [SIGTERM, SIGINT] {
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
    source.setEventHandler {
        returnToAuto()
        unlink(FanPolicy.socketPath)
        exit(0)
    }
    source.resume()
    stopSources.append(source)
}

unlink(FanPolicy.socketPath)
let listener = socket(AF_UNIX, SOCK_STREAM, 0)
var address = sockaddr_un()
address.sun_family = sa_family_t(AF_UNIX)
withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(FanPolicy.socketPath.utf8) + [0]) }
let bound = withUnsafePointer(to: &address) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.stride)) }
}
guard listener >= 0, bound == 0, chmod(FanPolicy.socketPath, 0o666) == 0, listen(listener, 4) == 0 else { exit(70) }

while true {
    var waiting = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
    let ready = poll(&waiting, 1, 5000)
    if forced {
        let now = ProcessInfo.processInfo.systemUptime
        if FanPolicy.leaseExpired(lastRenew: lastRenew, now: now)
            || FanPolicy.mustReturnToAuto(thermalState: ProcessInfo.processInfo.thermalState.rawValue) {
            returnToAuto()
        }
    }
    guard ready > 0 else { continue }
    let client = accept(listener, nil, nil)
    guard client >= 0 else { continue }
    defer { close(client) }
    var timeout = timeval(tv_sec: 2, tv_usec: 0)
    setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.stride))
    var peerUser: uid_t = 0, peerGroup: gid_t = 0
    guard getpeereid(client, &peerUser, &peerGroup) == 0, peerUser == owner else {
        _ = "err owner\n".withCString { write(client, $0, 10) }
        continue
    }
    var buffer = [UInt8](repeating: 0, count: 32)
    let count = read(client, &buffer, buffer.count)
    guard count > 0 else { continue }
    let line = String(decoding: buffer[0..<count], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    let reply = respond(to: line) + "\n"
    _ = reply.withCString { write(client, $0, strlen($0)) }
}
