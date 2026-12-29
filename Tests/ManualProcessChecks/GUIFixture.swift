// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation

final class FixtureDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { .terminateNow }
    func applicationDidFinishLaunching(_ note: Notification) { NSApp.activate(ignoringOtherApps: true) }
}
let app = NSApplication.shared
let delegate = FixtureDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 240), styleMask: [.titled, .closable], backing: .buffered, defer: false)
window.title = "Sweeply — owned GUI fixture"
window.contentView = NSTextField(labelWithString: "Owned synthetic app. No documents, files or background work.")
window.center(); window.makeKeyAndOrderFront(nil)
let report: [String: Any] = ["pid": getpid(), "path": Bundle.main.executablePath!, "ownedFixtureOnly": true]
let root = Bundle.main.bundleURL.deletingLastPathComponent()
try JSONSerialization.data(withJSONObject: report).write(to: root.appendingPathComponent("gui-fixture.json"), options: .atomic)
app.run()
