// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// The whole vocabulary the root helper accepts. Speed is a share of each fan's own range,
/// so no request can ask for less than the fan's minimum or more than its maximum.
public enum FanCommand: Equatable, Sendable {
    case ping, auto, renew
    case set(percent: Int)

    public init?(line: String) {
        let parts = line.split(separator: " ", omittingEmptySubsequences: false)
        switch (parts.first, parts.count) {
        case ("ping", 1): self = .ping
        case ("auto", 1): self = .auto
        case ("renew", 1): self = .renew
        case ("set", 2):
            guard let percent = Int(parts[1]), (0...100).contains(percent), String(percent) == parts[1] else { return nil }
            self = .set(percent: percent)
        default: return nil
        }
    }

    public var line: String {
        switch self {
        case .ping: "ping"
        case .auto: "auto"
        case .renew: "renew"
        case .set(let percent): "set \(percent)"
        }
    }
}

public enum FanPolicy {
    public static let socketPath = "/var/run/app.sweeply.fanhelper.sock"
    public static let helperLabel = "app.sweeply.fanhelper"
    public static let helperPath = "/Library/PrivilegedHelperTools/app.sweeply.fanhelper"
    public static let daemonPlistPath = "/Library/LaunchDaemons/app.sweeply.fanhelper.plist"
    /// The app renews every 30 seconds. Silence for this long returns the fans to macOS.
    public static let leaseSeconds: TimeInterval = 120
    /// ProcessInfo.ThermalState.serious.
    public static let thermalLimit = 2

    public static func rpm(percent: Int, min: Float, max: Float) -> Float? {
        guard min > 0, max >= min else { return nil }
        let share = Float(Swift.min(Swift.max(percent, 0), 100)) / 100
        return min + (max - min) * share
    }

    public static func leaseExpired(lastRenew: TimeInterval, now: TimeInterval) -> Bool {
        now - lastRenew >= leaseSeconds
    }

    /// A hot Mac always gets its fans back, whatever was requested.
    public static func mustReturnToAuto(thermalState: Int) -> Bool { thermalState >= thermalLimit }
}
