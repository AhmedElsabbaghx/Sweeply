// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import UserNotifications

enum Prefs {
    static let menuBar = "menuBarEnabled"
    static let autoScan = "autoScanEnabled"
    static let autoScanHours = "autoScanHours"
    static let thresholdMB = "notifyThresholdMB"
    static let lastAutoScan = "lastAutoScan"
    static let lastReminder = "lastJunkReminder"
    static let lastReminderBytes = "lastJunkReminderBytes"
    static let healthWatch = "healthWatchEnabled"
    static let runawayAutoStop = RunawayRules.autoStopKey
    static let fanPercent = "fanPercent"
    static let cacheBaseline = CacheHealthRefresh.baselineKey
    static let healthAlerts = "healthAlertTimes"

    static func register() {
        UserDefaults.standard.register(defaults: [
            menuBar: true, autoScan: true, autoScanHours: 24, thresholdMB: 1000, healthWatch: true, fanPercent: -1, runawayAutoStop: false,
            AppLanguage.preferenceKey: AppLanguage.forMac(),
        ])
    }
}

/// Periodically measures junk in the background and sends a notification when it passes the threshold.
/// It only counts — it never moves or deletes anything by itself.
@MainActor
final class AutoScanner {
    static let shared = AutoScanner()
    /// One name, so a new reminder replaces the old one in Notification Center.
    static let reminderID = "cleanup-reminder"
    private var timer: Timer?
    private weak var model: AppModel?

    func start(model: AppModel) {
        guard self.model == nil else { return }
        self.model = model
        if UserDefaults.standard.bool(forKey: Prefs.autoScan) { Self.requestPermission() }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            Task(priority: .utility) { @MainActor in await AutoScanner.shared.runIfDue() }
        }
        timer?.tolerance = 600
        Task(priority: .utility) {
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
        // Nobody is waiting for this scan, so it stays out of the way of a hot or battery-saving Mac and tries again in an hour.
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled, ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else { return }
        guard let model, !model.isScanningJunk else { return }
        await model.scanJunk()
        guard defaults.bool(forKey: Prefs.autoScan), let report = model.junkScan.report,
              !model.junkScan.isRestored, !model.junkScan.scopeChanged,
              report.outcome != .cancelled else { return }
        defaults.set(now, forKey: Prefs.lastAutoScan)
        // Without Full Disk Access a few of Apple's private folders are unreadable on every scan. That must not silence the reminder:
        // the total below counts only items that were measured in full.
        let cleanable = report.value.flatMap(\.items).filter(\.recommended).totalSize
        let last = defaults.object(forKey: Prefs.lastReminder) as? Date
        guard cleanable >= Int64(defaults.integer(forKey: Prefs.thresholdMB)) * 1_000_000,
              HealthRules.reminderDue(bytes: cleanable, lastBytes: Int64(defaults.integer(forKey: Prefs.lastReminderBytes)), last: last, now: Date()) else { return }

        let content = UNMutableNotificationContent()
        content.title = "Sweeply"
        content.body = AppLanguage.text("فيه ملفات زايدة حجمها \(cleanable.bytes). دوس هنا علشان تراجعها.", "\(cleanable.bytes) of junk files are ready to review. Click to see them.")
        content.sound = .default
        do {
            try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.reminderID, content: content, trigger: nil))
            defaults.set(Date(), forKey: Prefs.lastReminder)
            defaults.set(Int(cleanable), forKey: Prefs.lastReminderBytes)
        } catch {}
    }

    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
}
