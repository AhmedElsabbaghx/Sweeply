// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import Combine
import UserNotifications

@main
enum SweeplyEntryPoint {
    static func main() {
        if AdminTrash.runWorkerIfRequested() { return }
        // Never create the normal GUI or background services in a root process.
        guard geteuid() != 0 else { return }
        // Before any screen is built, so the first one already speaks the right language.
        Prefs.register()
        SweeplyApp.main()
    }
}

struct SweeplyApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        Window("Sweeply", id: "main") {
            ContentView()
                .modifier(ReopenWindowBridge(windowID: "main"))
                .environmentObject(model)
                .modifier(AppLanguageEnvironment())
                .frame(minWidth: 1000, minHeight: 660)
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands { ResidentAppCommands() }

        Settings {
            SettingsView().environmentObject(model).modifier(AppLanguageEnvironment())
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        Prefs.register()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        LoginLaunch.repairMovedApp()
        // Neither depends on a window or the menu bar icon being shown.
        MenuPanelController.shared.start(model: .shared)
        AutoScanner.shared.start(model: .shared)
        AppModel.shared.startBackgroundWork()
        guard LoginLaunch.startedInBackground else {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        // Started with the Mac: wait in the menu bar without a window or a Dock icon.
        NSApp.setActivationPolicy(.accessory)
        // SwiftUI creates the main window a moment after launch, so keep closing it briefly.
        Task { @MainActor in
            for _ in 0..<20 {
                NSApp.windows.filter { $0.isVisible && $0.canBecomeMain }.forEach { $0.close() }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    /// macOS drops a notification with no banner or sound while its app is in front, unless the app asks for them.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    /// A notification leads to the screen it is about. Without this a click does nothing visible while no window is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let identifier = response.notification.request.identifier
        await MainActor.run {
            AppModel.shared.show(Self.pane(forNotification: identifier))
            if identifier == "health-\(HealthIssue.Kind.cache.rawValue)" { AppModel.shared.watcher.cacheHandled() }
        }
    }

    static func pane(forNotification identifier: String) -> Pane {
        if identifier == AutoScanner.reminderID { return .junk }
        let health = "health-"
        guard identifier.hasPrefix(health), let kind = HealthIssue.Kind(rawValue: String(identifier.dropFirst(health.count))) else { return .monitor }
        return kind.pane
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        NSApp.setActivationPolicy(.regular)
        if !flag { AppLifetime.shared.reopen() }
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    /// Closing the final window never terminates the monitor, even with the menu-bar icon hidden.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if AppLifetime.shared.shouldTerminate(event: NSAppleEventManager.shared().currentAppleEvent) {
            return .terminateNow
        }
        // Dock/external ordinary Quit requests also hide rather than ending the process.
        AppLifetime.hideToBackground()
        return .terminateCancel
    }
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    /// Changes with the places the scan covers, so a result saved for a smaller scope is not shown as current.
    static let junkConfiguration = "junk-v4"

    @Published var pane: Pane? = .smart
    @Published var advisorQuery = ""
    @Published var advisorGoal: DiagnosisGoal = .general

    @Published var junkGroups: [CleanGroup] = []
    @Published var junkSelected: Set<UUID> = []
    @Published var junkScanned = false
    let uninstallTransfer = UninstallTransfer()
    let junkScan = ScanCoordinator<[CleanGroup]>()
    let trashScan = ScanCoordinator<Int64?>()
    let performance = PerformanceCapture()
    let fans = FanController()
    let watcher = HealthWatcher()
    let overview = Overview()
    private var backgroundWorkStarted = false
    private var scanUpdates: AnyCancellable?
    private var trashUpdates: AnyCancellable?
    private var performanceUpdates: AnyCancellable?
    private var overviewUpdates: AnyCancellable?

    init() {
        trashUpdates = trashScan.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        performanceUpdates = performance.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        overviewUpdates = overview.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        scanUpdates = junkScan.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        Task { @MainActor [weak self] in
            guard let self else { return }
            await junkScan.restoreCached(key: .junk, configuration: AppModel.junkConfiguration)
            if let saved = junkScan.report, junkScan.isRestored {
                junkGroups = saved.value; junkSelected = []; junkScanned = true
            }
        }
    }

    /// Brings the main window forward on one screen, from the menu bar panel or a notification.
    func show(_ pane: Pane) {
        self.pane = pane
        NSApp.setActivationPolicy(.regular)
        AppLifetime.shared.reopen()
        NSApp.activate(ignoringOtherApps: true)
    }

    func startBackgroundWork() {
        guard !backgroundWorkStarted else { return }
        backgroundWorkStarted = true
        fans.start()
        watcher.start(fans: fans)
    }

    var isScanningJunk: Bool { junkScan.isRunning }

    @Published var trashSize: Int64?
    @Published var trashChecked = false

    var selectedJunk: [CleanItem] {
        junkGroups.flatMap(\.items).filter { junkSelected.contains($0.id) }
    }

    var junkTotal: Int64 { junkGroups.reduce(0) { $0 + $1.total } }
    var junkCount: Int { junkGroups.reduce(0) { $0 + $1.items.count } }

    // Bulk selection covers only recommended items, including its toggle state.
    // Manually selected installers must not make an incomplete bulk selection look full.
    var recommendedJunkIDs: Set<UUID> {
        Set(junkGroups.flatMap { $0.items.filter(\.recommended).map(\.id) })
    }
    var allRecommendedJunkSelected: Bool {
        !recommendedJunkIDs.isEmpty && recommendedJunkIDs.isSubset(of: junkSelected)
    }

    func selectAllJunk(_ on: Bool) {
        // Installers and partly measured items are only ever ticked one by one.
        junkSelected = on ? recommendedJunkIDs : []
    }

    func scanJunk() async {
        // New callers join the shared run without clearing selections a second time.
        if !junkScan.isRunning { junkSelected = [] }
        let report = await junkScan.runCached(key: .junk, configuration: AppModel.junkConfiguration) { JunkScanner.scan(context: $0) }
        guard junkScan.report?.finishedAt == report.finishedAt else { return }
        guard report.outcome != .cancelled else {
            junkGroups = []
            junkSelected = []
            junkScanned = false
            return
        }
        junkGroups = report.value
        // A partial scan never chooses files for cleanup automatically.
        junkSelected = report.outcome == .completed
            ? Set(report.value.flatMap { $0.items.filter(\.recommended).map(\.id) }) : []
        junkScanned = true
    }

    /// Smart Scan: the file scan plus the light checks, side by side.
    func smartScan() async {
        async let junk: Void = scanJunk()
        async let checks: Void = overview.readAll()
        async let trash: Void = refreshTrash()
        _ = await (junk, checks, trash)
    }

    func refreshTrash() async {
        let report = await trashScan.run { TrashService.trashSize(context: $0) }
        trashSize = report.outcome == .completed ? report.value : nil
        trashChecked = report.outcome != .cancelled
    }
}
