import AppKit

struct LaunchItem: Identifiable, Sendable {
    enum Scope: String, Sendable { case user = "المستخدم", allUsers = "كل المستخدمين", daemon = "خدمة نظام" }

    var id: UUID { item.id }
    let item: CleanItem
    let label: String
    let program: String
    let scope: Scope
    let disabled: Bool
    let runAtLoad: Bool

    var editable: Bool { scope == .user }
}

enum LoginItemsService {
    static func list(context: ScanContext = ScanContext(), roots: [(URL, LaunchItem.Scope)]? = nil) -> [LaunchItem] {
        let places: [(URL, LaunchItem.Scope)] = roots ?? [
            (FS.library.appendingPathComponent("LaunchAgents"), .user),
            (URL(fileURLWithPath: "/Library/LaunchAgents"), .allUsers),
            (URL(fileURLWithPath: "/Library/LaunchDaemons"), .daemon),
        ]
        var out: [LaunchItem] = []
        for (dir, scope) in places {
            guard !context.isCancelled else { break }
            context.setPhase("براجع خدمات " + scope.rawValue)
            for url in FS.children(dir, context: context, optional: true) where url.pathExtension == "plist" {
                guard !context.isCancelled else { break }
                context.visit()
                let dict: [String: Any]
                do {
                    guard let parsed = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), options: [], format: nil) as? [String: Any] else {
                        throw CocoaError(.propertyListReadCorrupt)
                    }
                    dict = parsed
                } catch { context.record(url, error: error); continue }
                let label = dict["Label"] as? String ?? url.deletingPathExtension().lastPathComponent
                let program = dict["Program"] as? String
                    ?? (dict["ProgramArguments"] as? [String])?.first
                    ?? "—"
                out.append(LaunchItem(
                    item: CleanItem(url: url, size: FS.size(of: url, context: context), modified: FS.modified(url), detail: label, recommended: false),
                    label: label, program: program, scope: scope,
                    disabled: dict["Disabled"] as? Bool ?? false,
                    runAtLoad: dict["RunAtLoad"] as? Bool ?? false))
            }
        }
        return out
    }

    /// Stops a user agent before its plist goes to the Trash.
    static func bootout(_ url: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = ["bootout", "gui/\(getuid())", url.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }

    static func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
