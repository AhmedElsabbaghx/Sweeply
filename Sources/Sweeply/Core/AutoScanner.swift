import Foundation
import UserNotifications

enum Prefs {
    static let menuBar = "menuBarEnabled"
    static let autoScan = "autoScanEnabled"
    static let autoScanHours = "autoScanHours"
    static let thresholdMB = "notifyThresholdMB"
    static let lastAutoScan = "lastAutoScan"
    static let healthWatch = "healthWatchEnabled"
    static let runawayAutoStop = RunawayRules.autoStopKey
    static let fanPercent = "fanPercent"
    static let cacheBaseline = CacheHealthRefresh.baselineKey
    static let healthAlerts = "healthAlertTimes"

    static func register() {
        UserDefaults.standard.register(defaults: [
            menuBar: true, autoScan: true, autoScanHours: 24, thresholdMB: 1000, healthWatch: true, fanPercent: -1, runawayAutoStop: false,
        ])
    }
}

/// Periodically measures junk in the background and sends a notification when it passes the threshold.
/// It only counts — it never moves or deletes anything by itself.
@MainActor
final class AutoScanner {
    static let shared = AutoScanner()
    private var timer: Timer?
    private weak var model: AppModel?

    func start(model: AppModel) {
        guard self.model == nil else { return }
        self.model = model
        if UserDefaults.standard.bool(forKey: Prefs.autoScan) { Self.requestPermission() }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            Task { @MainActor in await AutoScanner.shared.runIfDue() }
        }
        Task {
            try? await Task.sleep(for: .seconds(60))
            await runIfDue()
        }
    }

    func runIfDue() async {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: Prefs.autoScan) else { return }
        let now = Date().timeIntervalSince1970
        let interval = Double(defaults.integer(forKey: Prefs.autoScanHours)) * 3600
        guard now - defaults.double(forKey: Prefs.lastAutoScan) >= interval else { return }
        guard let model, !model.isScanningJunk else { return }
        await model.scanJunk()
        guard defaults.bool(forKey: Prefs.autoScan), let report = model.junkScan.report,
              !model.junkScan.isRestored, !model.junkScan.scopeChanged,
              report.outcome != .cancelled else { return }
        defaults.set(now, forKey: Prefs.lastAutoScan)
        guard report.outcome == .completed else { return }
        let cleanable = report.value.flatMap(\.items).filter(\.recommended).totalSize
        guard cleanable >= Int64(defaults.integer(forKey: Prefs.thresholdMB)) * 1_000_000 else { return }

        let content = UNMutableNotificationContent()
        content.title = "Sweeply"
        content.body = AppLanguage.text("فيه \(cleanable.bytes) ملفات مقترحة للمراجعة في آخر فحص مكتمل. افتح Sweeply وراجع تأثير إزالتها.", "The last completed scan found \(cleanable.bytes) files to review. Open Sweeply and review the effect of removing them.")
        content.sound = .default
        try? await UNUserNotificationCenter.current()
            .add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
}
