// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Starts Sweeply quietly when the user logs in. A per-user launch agent, removable from Settings.
enum LoginLaunch {
    static let backgroundArgument = "--background"
    static let label = "app.sweeply.login"

    static var startedInBackground: Bool { CommandLine.arguments.contains(backgroundArgument) }

    static var agentURL: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool { FileManager.default.fileExists(atPath: agentURL.path) }

    static func agent(executable: String) -> [String: Any] {
        ["Label": label, "ProgramArguments": [executable, backgroundArgument], "RunAtLoad": true, "ProcessType": "Interactive"]
    }

    /// Moving the app leaves the agent pointing at nothing, and it would silently stop starting with the Mac.
    /// An agent whose app still exists is left alone, so running a second copy never takes it over.
    static func repairMovedApp() {
        guard let data = try? Data(contentsOf: agentURL),
              let agent = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let recorded = (agent["ProgramArguments"] as? [String])?.first,
              needsRepair(recorded: recorded, exists: FileManager.default.fileExists(atPath:)) else { return }
        set(enabled: true)
    }

    static func needsRepair(recorded: String, exists: (String) -> Bool) -> Bool { !exists(recorded) }

    @discardableResult
    static func set(enabled: Bool) -> Bool {
        guard enabled else {
            do { try FileManager.default.removeItem(at: agentURL); return true }
            catch { return !isEnabled }
        }
        guard let executable = Bundle.main.executablePath,
              let data = try? PropertyListSerialization.data(fromPropertyList: agent(executable: executable), format: .xml, options: 0)
        else { return false }
        do {
            try FileManager.default.createDirectory(at: agentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: agentURL, options: .atomic)
            return true
        } catch { return false }
    }
}
