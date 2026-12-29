// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Carbon
import SwiftUI

/// In-process lifetime policy, not a second app or a process-restarting service.
@MainActor
final class AppLifetime {
    static let shared = AppLifetime()
    private(set) var explicitExitRequested = false
    private var reopenAction: (@MainActor () -> Void)?

    func registerReopen(_ action: @escaping @MainActor () -> Void) { reopenAction = action }
    func reopen() { reopenAction?() }

    private var settingsAction: (@MainActor () -> Void)?
    func registerSettings(_ action: @escaping @MainActor () -> Void) { settingsAction = action }
    func openSettings() { settingsAction?() }

    func requestExit(terminate: @MainActor () -> Void = { NSApplication.shared.terminate(nil) }) {
        explicitExitRequested = true
        terminate()
    }

    func shouldTerminate(event: NSAppleEventDescriptor?) -> Bool {
        explicitExitRequested || Self.isSystemSessionQuit(event)
    }

    /// AERegistry.h documents these reasons for coordinated session termination.
    /// Plain Quit/Dock Quit has no reason; unknown reasons are not an explicit app exit.
    static func isSystemSessionQuit(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventClass == AEEventClass(kCoreEventClass),
              event.eventID == AEEventID(kAEQuitApplication),
              let reason = event.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))
                ?? event.paramDescriptor(forKeyword: AEKeyword(kAEQuitReason)) else { return false }
        let code: OSType
        switch reason.descriptorType {
        case DescType(typeEnumerated): code = reason.enumCodeValue
        case DescType(typeType): code = reason.typeCodeValue
        case DescType(typeSInt32): code = OSType(bitPattern: reason.int32Value)
        default: return false
        }
        return [kAEQuitAll, kAEShutDown, kAERestart, kAEReallyLogOut].contains(code)
    }

    static func hideToBackground() { NSApplication.shared.hide(nil) }
}

/// Both placements call the same explicit action; Settings remains reachable with menu bar off.
struct ExitSweeplyButton: View {
    var compact = false
    var body: some View {
        Button { AppLifetime.shared.requestExit() } label: {
            if compact { Image(systemName: "power") }
            else { Label(AppLanguage.text("إنهاء Sweeply", "Quit Sweeply"), systemImage: "power") }
        }
        .accessibilityLabel(AppLanguage.text("إنهاء Sweeply", "Quit Sweeply"))
        .help(AppLanguage.text("إنهاء Sweeply بالكامل؛ قفل الشباك لوحده بيسيبه شغال في الخلفية", "Quit Sweeply completely. Closing the window keeps it running in the background."))
    }
}

/// Keep a scene-aware openWindow action available after its last window has closed.
struct ReopenWindowBridge: ViewModifier {
    let windowID: String
    @Environment(\.openWindow) private var openWindow
    func body(content: Content) -> some View {
        content.onAppear {
            AppLifetime.shared.registerReopen { openWindow(id: windowID) }
        }
    }
}

struct ResidentAppCommands: Commands {
    @AppStorage(AppLanguage.preferenceKey) private var language = "ar"
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    var body: some Commands {
        let _ = language
        // The menu exists even when the app starts in the background and no window ever appears,
        // so the menu bar panel can always reach the scenes.
        let _ = AppLifetime.shared.registerReopen { openWindow(id: "main") }
        let _ = AppLifetime.shared.registerSettings { openSettings() }
        CommandGroup(replacing: .appTermination) {
            Button(AppLanguage.text("إخفاء Sweeply والاستمرار في الخلفية", "Hide Sweeply and continue in background")) { AppLifetime.hideToBackground() }
                .keyboardShortcut("q", modifiers: .command)
        }
    }
}
