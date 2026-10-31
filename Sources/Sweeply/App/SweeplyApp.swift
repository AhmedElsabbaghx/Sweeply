import SwiftUI
import Combine

@main
struct SweeplyApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @StateObject private var model = AppModel()
    @AppStorage(Prefs.menuBar) private var menuBarEnabled = true

    var body: some Scene {
        Window("Sweeply", id: "main") {
            ContentView()
                .environmentObject(model)
                .task { AutoScanner.shared.start(model: model) }
                .environment(\.layoutDirection, .rightToLeft)
                .frame(minWidth: 1000, minHeight: 660)
        }
        .windowToolbarStyle(.unified(showsTitle: false))

        MenuBarExtra(isInserted: $menuBarEnabled) {
            MenuBarView().environmentObject(model)
        } label: {
            Image(systemName: "sparkles")
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        Prefs.register()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// With the menu bar item on, closing the window keeps Sweeply running there.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !UserDefaults.standard.bool(forKey: Prefs.menuBar)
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
    let junkScan = ScanCoordinator<[CleanGroup]>()
    let trashScan = ScanCoordinator<Int64?>()
    let performance = PerformanceCapture()
    private var scanUpdates: AnyCancellable?
    private var trashUpdates: AnyCancellable?
    private var performanceUpdates: AnyCancellable?

    init() {
        trashUpdates = trashScan.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        performanceUpdates = performance.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        scanUpdates = junkScan.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        Task { @MainActor [weak self] in
            guard let self else { return }
            await junkScan.restoreCached(key: .junk, configuration: "junk-v1")
            if let saved = junkScan.report, junkScan.isRestored {
                junkGroups = saved.value; junkSelected = []; junkScanned = true
            }
        }
    }

    var isScanningJunk: Bool { junkScan.isRunning }

    @Published var trashSize: Int64?
    @Published var trashChecked = false

    var selectedJunk: [CleanItem] {
        junkGroups.flatMap(\.items).filter { junkSelected.contains($0.id) }
    }

    var junkTotal: Int64 { junkGroups.reduce(0) { $0 + $1.total } }
    var junkCount: Int { junkGroups.reduce(0) { $0 + $1.items.count } }

    func selectAllJunk(_ on: Bool) {
        junkSelected = on ? Set(junkGroups.flatMap { $0.items.map(\.id) }) : []
    }

    func scanJunk() async {
        // New callers join the shared run without clearing selections a second time.
        if !junkScan.isRunning { junkSelected = [] }
        let report = await junkScan.runCached(key: .junk, configuration: "junk-v1") { JunkScanner.scan(context: $0) }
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
