// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

// Test host only: record AppKit sheet ownership and visibility, without driving UI.
@MainActor enum ConfirmationProbe {
    static var events: [[String: Any]] = []
    static func record(_ event: String) {
        let windows = NSApp.windows.map { window -> [String: Any] in
            ["number": window.windowNumber, "title": window.title,
             "visible": window.isVisible, "isSheet": window.isSheet,
             "key": window.isKeyWindow, "main": window.isMainWindow,
             "sheetParent": window.sheetParent?.windowNumber ?? -1,
             "attachedSheet": window.attachedSheet?.windowNumber ?? -1,
             "alpha": window.alphaValue,
             "frame": NSStringFromRect(window.frame)]
        }
        events.append(["event": event, "uptime": ProcessInfo.processInfo.systemUptime,
                       "active": NSApp.isActive, "modalWindow": NSApp.modalWindow?.windowNumber ?? -1,
                       "windows": windows])
        let output = FS.home.deletingLastPathComponent().appendingPathComponent("modal-events.json")
        try! JSONSerialization.data(withJSONObject: events, options: [.prettyPrinted, .sortedKeys]).write(to: output, options: .atomic)
    }
    static func requested() {
        record("confirmation-requested")
        Task { @MainActor in
            for delay in [0.2, 0.6, 1.2] {
                try? await Task.sleep(for: .seconds(delay))
                record("after-request")
            }
        }
    }
}
