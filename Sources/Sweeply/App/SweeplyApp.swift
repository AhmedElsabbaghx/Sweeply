import SwiftUI
import Combine
import UserNotifications

@main
enum SweeplyEntryPoint {
    static func main() {
        if AdminTrash.runWorkerIfRequested() { return }
        // Never create the normal GUI or background services in a root process.
        guard geteuid() != 0 else { return }
        SweeplyApp.main()
    }
}

struct SweeplyApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @StateObject private var model = AppModel()
    @AppStorage(Prefs.menuBar) private var menuBarEnabled = true

    var body: some Scene {
        Window("Sweeply", id: "main") {
            ContentView()
                .modifier(ReopenWindowBridge(windowID: "main"))
                .environmentObject(model)
                .task {
                    AutoScanner.shared.start(model: model)
                    model.startBackgroundWork()
                }
                .modifier(AppLanguageEnvironment())
                .frame(minWidth: 1000, minHeight: 660)
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands { ResidentAppCommands() }

        MenuBarExtra(isInserted: $menuBarEnabled) {
            MenuBarView().environmentObject(model).modifier(AppLanguageEnvironment())
        } label: {
            MenuBarLabel(watcher: model.watcher)
                .task {
                    AutoScanner.shared.start(model: model)
                    model.startBackgroundWork()
                }
        }
        .menuBarExtraStyle(.window)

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
    private var backgroundWorkStarted = false
    private var scanUpdates: AnyCancellable?
    private var trashUpdates: AnyCancellable?
    private var performanceUpdates: AnyCancellable?

    init() {
        trashUpdates = trashScan.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        performanceUpdates = performance.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        scanUpdates = junkScan.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        Task { @MainActor [weak self] in
            guard let self else { return }
            await junkScan.restoreCached(key: .junk, configuration: "junk-v2")
            if let saved = junkScan.report, junkScan.isRestored {
                junkGroups = saved.value; junkSelected = []; junkScanned = true
            }
        }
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
        let report = await junkScan.runCached(key: .junk, configuration: "junk-v2") { JunkScanner.scan(context: $0) }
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

    func refreshTrash() async {
        let report = await trashScan.run { TrashService.trashSize(context: $0) }
        trashSize = report.outcome == .completed ? report.value : nil
        trashChecked = report.outcome != .cancelled
    }
}
