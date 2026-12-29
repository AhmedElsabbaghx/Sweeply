// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import AppKit
import FanCore

/// Reads fans directly. Changing them goes through the optional root helper, which the user installs with their password.
@MainActor
final class FanController: ObservableObject {
    static let auto = -1

    @Published private(set) var fans: [FanReading] = []
    @Published private(set) var helperReady = false
    @Published private(set) var isHolding = false
    @Published private(set) var failure: String?
    @Published private(set) var isBusy = false

    private let smc = SMC()
    private var renewal: Timer?
    private var readings: Timer?

    var percent: Int { UserDefaults.standard.integer(forKey: Prefs.fanPercent) }

    func currentReadings() -> [FanReading] { smc?.fans() ?? [] }

    /// Brings back the saved speed after a launch or a login.
    func start() {
        fans = currentReadings()
        Task {
            await refreshHelper()
            if helperReady, percent != Self.auto { await apply(percent: percent) }
        }
    }

    func startReading() {
        fans = currentReadings()
        Task { await refreshHelper() }
        readings?.invalidate()
        readings = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.fans = self.currentReadings()
            }
        }
    }

    func stopReading() {
        readings?.invalidate()
        readings = nil
    }

    func refreshHelper() async {
        let reply = await Self.send(.ping)
        helperReady = reply?.hasPrefix("ok") == true
        isHolding = reply == "ok forced"
        if isHolding { keepLease() }
    }

    func apply(percent: Int) async {
        UserDefaults.standard.set(percent, forKey: Prefs.fanPercent)
        objectWillChange.send()
        failure = nil
        isBusy = true
        defer { isBusy = false }
        let reply = await Self.send(percent == Self.auto ? .auto : .set(percent: percent))
        switch reply {
        case "ok":
            isHolding = percent != Self.auto
            if isHolding { keepLease() } else { dropLease() }
        case "err hot":
            isHolding = false
            dropLease()
            UserDefaults.standard.set(Self.auto, forKey: Prefs.fanPercent)
            failure = AppLanguage.text("الجهاز سخن، فرجعنا المراوح للنظام.", "Your Mac is hot. Fan control returned to macOS.")
        default:
            isHolding = false
            dropLease()
            UserDefaults.standard.set(Self.auto, forKey: Prefs.fanPercent)
            failure = AppLanguage.text("الجهاز رفض التغيير، والمراوح رجعت للنظام.", "The Mac refused the change. Fan control returned to macOS.")
        }
        fans = currentReadings()
    }

    private func keepLease() {
        guard renewal == nil else { return }
        renewal = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let reply = await Self.send(.renew)
                if reply != "ok" { await self.refreshHelper(); self.dropLeaseIfReleased() }
            }
        }
    }

    private func dropLeaseIfReleased() {
        if !isHolding {
            dropLease()
            UserDefaults.standard.set(Self.auto, forKey: Prefs.fanPercent)
            failure = AppLanguage.text("النظام رجّع المراوح لتحكمه.", "macOS took back fan control.")
            objectWillChange.send()
        }
    }

    private func dropLease() {
        renewal?.invalidate()
        renewal = nil
    }

    func install() async {
        guard let source = Bundle.main.url(forResource: "SweeplyFanHelper", withExtension: nil)?.path else {
            failure = AppLanguage.text("ملف التحكم في المراوح مش موجود في النسخة دي.", "The fan-control executable is missing from this build.")
            return
        }
        failure = nil
        isBusy = true
        defer { isBusy = false }
        let script = Self.installScript(source: source, owner: getuid())
        guard await Self.runAsAdmin(script) else {
            failure = AppLanguage.text("ما اتفعلش التحكم، والمراوح لسه مع النظام.", "Fan control was not enabled. macOS still controls the fans.")
            return
        }
        for _ in 0..<20 {
            await refreshHelper()
            if helperReady { return }
            try? await Task.sleep(for: .milliseconds(250))
        }
        failure = AppLanguage.text("اتثبت الملف بس مش بيرد، والمراوح لسه مع النظام.", "The executable was installed but does not respond. macOS still controls the fans.")
    }

    func uninstall() async {
        isBusy = true
        defer { isBusy = false }
        _ = await Self.send(.auto)
        guard await Self.runAsAdmin(Self.uninstallScript) else { return }
        UserDefaults.standard.set(Self.auto, forKey: Prefs.fanPercent)
        dropLease()
        isHolding = false
        helperReady = false
    }

    private static let uninstallScript = """
    /bin/launchctl bootout system/\(FanPolicy.helperLabel) 2>/dev/null; \
    /bin/rm -f '\(FanPolicy.daemonPlistPath)' '\(FanPolicy.helperPath)' '\(FanPolicy.socketPath)'
    """

    static func installScript(source: String, owner: uid_t) -> String {
        let quoted = "'" + source.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>Label</key><string>\(FanPolicy.helperLabel)</string><key>ProgramArguments</key><array><string>\(FanPolicy.helperPath)</string><string>\(owner)</string></array><key>RunAtLoad</key><true/><key>KeepAlive</key><true/></dict></plist>
        """
        return """
        /bin/launchctl bootout system/\(FanPolicy.helperLabel) 2>/dev/null; \
        /bin/mkdir -p /Library/PrivilegedHelperTools && \
        /bin/cp \(quoted) '\(FanPolicy.helperPath)' && \
        /usr/sbin/chown root:wheel '\(FanPolicy.helperPath)' && /bin/chmod 755 '\(FanPolicy.helperPath)' && \
        /bin/echo '\(plist)' > '\(FanPolicy.daemonPlistPath)' && \
        /usr/sbin/chown root:wheel '\(FanPolicy.daemonPlistPath)' && /bin/chmod 644 '\(FanPolicy.daemonPlistPath)' && \
        /bin/launchctl bootstrap system '\(FanPolicy.daemonPlistPath)'
        """
    }

    private static func runAsAdmin(_ script: String) async -> Bool {
        let escaped = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        return await Task.detached {
            var error: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&error)
            return error == nil
        }.value
    }

    private static func send(_ command: FanCommand) async -> String? {
        await Task.detached { exchange(command.line) }.value
    }

    nonisolated private static func exchange(_ line: String) -> String? {
        let client = socket(AF_UNIX, SOCK_STREAM, 0)
        guard client >= 0 else { return nil }
        defer { close(client) }
        var timeout = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.stride))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(FanPolicy.socketPath.utf8) + [0]) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(client, $0, socklen_t(MemoryLayout<sockaddr_un>.stride)) }
        }
        guard connected == 0 else { return nil }
        let request = line + "\n"
        guard request.withCString({ write(client, $0, strlen($0)) }) > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: 64)
        let count = read(client, &buffer, buffer.count)
        guard count > 0 else { return nil }
        return String(decoding: buffer[0..<count], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
