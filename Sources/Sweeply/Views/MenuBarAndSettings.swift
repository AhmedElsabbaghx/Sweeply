// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import AppKit

// MARK: - Menu bar panel

struct MenuBarView: View {
    static let width: CGFloat = 340

    @EnvironmentObject var model: AppModel
    @ObservedObject var watcher: HealthWatcher
    @StateObject private var monitor = SystemMonitor(diskReader: { DiskInfo.recent() })
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(RunawayText.languageKey) private var statusLanguage = "ar"
    @State private var detail: PanelDetail?
    @State private var battery = BatteryInfo.status()
    @State private var batteryHealth: BatteryHealth?
    @State private var panelVisible = false
    @AccessibilityFocusState private var detailFocused: Bool
    @FocusState private var closeFocused: Bool
    private var statusEnglish: Bool { statusLanguage == "en" }

    private func detailTitle(_ item: PanelDetail) -> String {
        item == .status && statusEnglish ? "Device status" : item.title
    }

    var body: some View {
        VStack(spacing: 12) {
            header.panelReveal(0)
            PanelIssues(watcher: watcher, english: statusEnglish) { showDetail(.status) }.panelReveal(1)
            RunawayPanelRow(monitor: watcher.runaway) { open(.monitor) }.panelReveal(1)
            HStack(spacing: 10) {
                detailButton(.cpu) {
                    RingTile(title: AppLanguage.text("المعالج", "CPU"), value: monitor.cpu, detail: AppLanguage.text("الحمل دلوقتي", "Current load"), tint: Pane.monitor.tint)
                }
                detailButton(.memory) {
                    RingTile(title: AppLanguage.text("الذاكرة", "Memory"), value: ratio(monitor.memoryUsed, monitor.memoryTotal),
                             detail: monitor.memoryUsed.bytes, tint: Pane.duplicates.tint)
                }
                detailButton(.disk) {
                    RingTile(title: AppLanguage.text("الديسك", "Disk"), value: ratio(monitor.diskTotal - monitor.diskFree, monitor.diskTotal),
                             detail: AppLanguage.text("\(monitor.diskFree.bytes) فاضي", "\(monitor.diskFree.bytes) free"), tint: Pane.large.tint)
                }
            }
            .panelReveal(1)
            NetworkRow(speed: monitor.network, compact: true)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .glass(radius: 14)
                .panelReveal(2)
            HStack(spacing: 10) {
                detailButton(.uptime) { PanelUptime(watcher: model.watcher) }
                if let battery {
                    detailButton(.battery) { PanelBattery(status: battery, health: batteryHealth) }
                }
            }
            .panelReveal(2)
            FanTile(fans: model.fans) { showDetail(.fans) }.panelReveal(3)
            scanTile.panelReveal(4)
            HStack(spacing: 8) {
                Button(AppLanguage.text("افتح Sweeply", "Open Sweeply")) { open(.smart) }.buttonStyle(BrandButtonStyle())
                Spacer()
                Button(action: showSettings) { Image(systemName: "gearshape") }
                    .accessibilityLabel(AppLanguage.text("الإعدادات", "Settings")).help(AppLanguage.text("الإعدادات", "Settings"))
                ExitSweeplyButton(compact: true)
            }
            .panelReveal(5)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.82), value: watcher.issues.map(\.id))
        .padding(14)
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .buttonStyle(GlassButtonStyle())
        .environment(\.flatGlass, true)
        .background { GlassBackdrop().clipped() }
        .disabled(detail != nil)
        .allowsHitTesting(detail == nil)
        .accessibilityHidden(detail != nil)
        .overlay {
            if let detail { detailOverlay(detail) }
        }
        .environment(\.layoutDirection, AppLanguage.layoutDirection)
        .task(id: panelVisible) {
            while panelVisible, !Task.isCancelled {
                battery = BatteryInfo.status()
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .onChange(of: detail) { _, item in monitor.readsProcesses = item == .cpu }
        .task {
            guard battery != nil else { return }
            batteryHealth = await Task.detached(priority: .utility) { BatteryInfo.health() }.value
        }
        // The closed panel keeps this view alive, so its readings follow the window and not onDisappear.
        .onWindowVisibilityChange(setPanelVisible)
        .onDisappear { setPanelVisible(false) }
    }

    private func setPanelVisible(_ visible: Bool) {
        guard panelVisible != visible else { return }
        panelVisible = visible
        if visible {
            monitor.readsProcesses = detail == .cpu
            monitor.start()
            model.fans.startReading()
            // The full health check queries the disk, so it waits for the opening motion to finish.
            Task {
                try? await Task.sleep(for: .milliseconds(550))
                guard panelVisible else { return }
                watcher.check()
                monitor.refreshNow()
            }
        } else {
            detail = nil
            monitor.stop()
            model.fans.stopReading()
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            LogoMark(size: 28).accessibilityHidden(true)
            Text("Sweeply").font(.system(.headline, design: .rounded))
            Spacer()
            detailButton(.status) { PanelStatus(watcher: model.watcher, english: statusEnglish) }
        }
    }

    private var scanTile: some View {
        HStack(spacing: 8) {
            detailButton(.scan) {
                Image(systemName: "wind").foregroundStyle(Pane.junk.tint)
                    .padding(.vertical, 4)
            }
            .accessibilityLabel(AppLanguage.text("تفاصيل آخر فحص", "Latest scan details"))
            if model.isScanningJunk {
                Text(AppLanguage.text("بفحص…", "Scanning…")).foregroundStyle(.secondary)
                ProgressView().controlSize(.small)
                Spacer()
                Button(model.junkScan.isCancelling ? AppLanguage.text("بوقف…", "Cancelling…") : AppLanguage.text("إلغاء", "Cancel")) { model.junkScan.cancel() }
                    .disabled(model.junkScan.isCancelling)
            } else {
                detailButton(.scan) {
                    if model.junkScanned {
                        Text(model.junkScan.isRestored ? AppLanguage.text("محفوظ: \(model.junkTotal.bytes)", "Saved: \(model.junkTotal.bytes)") : model.junkScan.report?.outcome == .partial ? AppLanguage.text("جزئي: \(model.junkTotal.bytes)", "Partial: \(model.junkTotal.bytes)") : AppLanguage.text("النتيجة: \(model.junkTotal.bytes)", "Result: \(model.junkTotal.bytes)"))
                    } else {
                        Text(AppLanguage.text("لسه مفحصناش", "Not scanned yet")).foregroundStyle(.secondary)
                    }
                }
                .font(.callout).lineLimit(1)
                Spacer()
                Button(AppLanguage.text("افحص", "Scan")) { Task { await model.scanJunk() } }
                if model.junkScanned { Button(AppLanguage.text("راجع", "Review")) { open(.junk) } }
            }
        }
        .padding(10)
        .glass(radius: 14)
    }

    private func detailButton<Content: View>(_ item: PanelDetail, @ViewBuilder content: () -> Content) -> some View {
        Button { showDetail(item) } label: { content().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .help(item == .status && statusEnglish ? "Show device status" : AppLanguage.text("اعرض تفاصيل \(item.title)", "Show \(item.title) details"))
    }

    private func showDetail(_ item: PanelDetail?) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { detail = item }
    }

    private func detailOverlay(_ item: PanelDetail) -> some View {
        ZStack {
            Rectangle().fill(.black.opacity(0.42))
                .contentShape(Rectangle())
                .onTapGesture { showDetail(nil) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(detailTitle(item), systemImage: item.icon)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($detailFocused)
                    Spacer()
                    if item == .status {
                        Picker(statusEnglish ? "Status language" : AppLanguage.text("لغة التطبيق", "App language"), selection: $statusLanguage) {
                            Text("العربية").tag("ar")
                            Text("English").tag("en")
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                    }
                    Button { showDetail(nil) } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(item == .status && statusEnglish ? "Close details" : AppLanguage.text("اقفل التفاصيل", "Close details"))
                        .focused($closeFocused)
                        .keyboardShortcut(.cancelAction)
                }
                if item == .status && statusNeedsScrolling {
                    ScrollView { detailRows(item) }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(maxHeight: 220)
                } else {
                    detailRows(item).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(width: 300)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.glassEdge).allowsHitTesting(false))
            .shadow(color: .black.opacity(0.26), radius: 14, y: 5)
            .environment(\.layoutDirection, AppLanguage.layoutDirection)
            .accessibilityAddTraits(.isModal)
            .onAppear { closeFocused = true; detailFocused = true }
        }
        .onExitCommand { showDetail(nil) }
        .transition(.opacity)
    }

    private var statusNeedsScrolling: Bool {
        if watcher.issues.count > 1 { return true }
        guard let name = watcher.issues.first?.processName else { return false }
        return watcher.runaway.processes.filter { $0.name == name }.count > 1
    }

    private func detailRows(_ item: PanelDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) { detailContent(item) }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func detailContent(_ item: PanelDetail) -> some View {
        switch item {
        case .status:
            if watcher.issues.isEmpty {
                Text(statusEnglish ? "No device alerts right now." : AppLanguage.text("متابعة الحالة مفيهاش تنبيهات دلوقتي.", "No device alerts right now.")).font(.callout)
            }
            ForEach(watcher.issues) { issue in
                Text(issue.localizedTitle(english: statusEnglish)).font(.callout.weight(.semibold))
                Text(issue.localizedDetail(english: statusEnglish)).font(.caption).foregroundStyle(.secondary)
                if let processName = issue.processName {
                    HealthProcessStopControl(processName: processName, monitor: watcher.runaway, english: statusEnglish)
                }
                if issue.kind == .cache || issue.kind == .disk {
                    Button(AppLanguage.text("راجع الملفات", "Review files")) {
                        open(issue.kind.pane)
                        if issue.kind == .cache { watcher.cacheHandled() }
                    }
                }
            }
        case .cpu:
            detailRow(AppLanguage.text("الاستخدام الحالي", "Current usage"), percent(monitor.cpu))
            detailRow(AppLanguage.text("الأنوية المنطقية", "Logical cores"), ProcessInfo.processInfo.activeProcessorCount.formatted(.number.locale(AppLanguage.locale)))
            if let error = monitor.processError {
                Text(error).font(.caption).foregroundStyle(.secondary)
            } else if !monitor.processes.isEmpty {
                Text(AppLanguage.text("الأكثر استهلاكًا للمعالج", "Highest CPU use")).font(.caption.weight(.semibold))
                ForEach(monitor.processes.prefix(3)) { process in
                    detailRow(process.name, percent(process.cpu / 100))
                }
            }
        case .memory:
            detailRow(AppLanguage.text("المستخدمة", "Used"), monitor.memoryUsed.bytes)
            detailRow(AppLanguage.text("الإجمالي", "Total"), monitor.memoryTotal.bytes)
            detailRow(AppLanguage.text("المستخدم من الإجمالي", "Share used"), percent(ratio(monitor.memoryUsed, monitor.memoryTotal)))
        case .disk:
            if monitor.diskTotal > 0 {
                detailRow(AppLanguage.text("المستخدمة", "Used"), max(0, monitor.diskTotal - monitor.diskFree).bytes)
                detailRow(AppLanguage.text("المتاحة", "Available"), monitor.diskFree.bytes)
                detailRow(AppLanguage.text("الإجمالي", "Total"), monitor.diskTotal.bytes)
            } else {
                Text(AppLanguage.text("قراءة مساحة الديسك مش متاحة دلوقتي.", "Disk capacity reading is unavailable.")).font(.callout)
            }
        case .uptime:
            detailRow(AppLanguage.text("مدة التشغيل", "Uptime"), HealthRules.uptimeText(days: watcher.uptimeDays))
            if let issue = watcher.issues.first(where: { $0.kind == .restart }) {
                Text(AppLanguage.localized(issue.detail)).font(.caption).foregroundStyle(.secondary)
            } else {
                Text(AppLanguage.text("متابعة الحالة مش مقترحة إعادة تشغيل دلوقتي.", "No restart is suggested by health watch right now.")).font(.caption).foregroundStyle(.secondary)
            }
        case .battery:
            if let battery {
                detailRow(AppLanguage.text("الشحن", "Charge"), percent(Double(battery.percent) / 100))
                detailRow(AppLanguage.text("الطاقة", "Power"), battery.charging ? AppLanguage.text("بتشحن", "Charging") : battery.onPower ? AppLanguage.text("على الشاحن", "Connected to power") : AppLanguage.text("على البطارية", "On battery"))
                detailRow(AppLanguage.text("السعة القصوى", "Maximum capacity"), batteryHealth?.maximumCapacity.map { percent(Double($0) / 100) } ?? AppLanguage.text("مش متاحة", "Unavailable"))
                detailRow(AppLanguage.text("دورات الشحن", "Charge cycles"), batteryHealth?.cycles?.formatted(.number.locale(AppLanguage.locale)) ?? AppLanguage.text("مش متاحة", "Unavailable"))
            } else {
                Text(AppLanguage.text("قراءة البطارية مش متاحة دلوقتي.", "Battery reading is unavailable.")).font(.callout)
            }
        case .fans:
            detailRow(AppLanguage.text("التحكم", "Control"), model.fans.percent == FanController.auto ? AppLanguage.text("تلقائي", "Automatic") : percent(Double(model.fans.percent) / 100))
            if model.fans.fans.isEmpty { Text(AppLanguage.text("مفيش قراءات مراوح متاحة.", "No fan readings available.")).font(.callout) }
            ForEach(Array(model.fans.fans.enumerated()), id: \.element.id) { index, fan in
                detailRow(AppLanguage.text("المروحة \(index + 1)", "Fan \(index + 1)"), AppLanguage.text("\(Int(fan.rpm).formatted(.number.locale(AppLanguage.locale))) لفة في الدقيقة", "\(Int(fan.rpm).formatted(.number.locale(AppLanguage.locale))) RPM"))
            }
            if let failure = model.fans.failure { Text(AppLanguage.localized(failure)).font(.caption).foregroundStyle(Theme.warningText) }
        case .scan:
            if model.isScanningJunk {
                Text(AppLanguage.text("الفحص شغال دلوقتي.", "Scan in progress.")).font(.callout)
            } else if let report = model.junkScan.report, model.junkScanned {
                detailRow(AppLanguage.text("الحجم المكتشف", "Detected size"), model.junkTotal.bytes)
                detailRow(AppLanguage.text("عدد العناصر", "Item count"), model.junkCount.formatted(.number.locale(AppLanguage.locale)))
                detailRow(AppLanguage.text("وقت الفحص", "Scan time"), report.finishedAt.formatted(.dateTime.year().month().day().hour().minute().locale(AppLanguage.locale)))
                detailRow(AppLanguage.text("حالة النتيجة", "Result state"), model.junkScan.isRestored ? AppLanguage.text("محفوظة", "Saved") : report.outcome == .partial ? AppLanguage.text("جزئية", "Partial") : AppLanguage.text("مكتملة", "Complete"))
            } else {
                Text(AppLanguage.text("لسه مفيش نتيجة فحص.", "No scan result yet.")).font(.callout)
            }
        }
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).monospacedDigit().multilineTextAlignment(.trailing)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    private func percent(_ share: Double) -> String {
        share.formatted(.percent.precision(.fractionLength(0)).locale(AppLanguage.locale))
    }

    /// The panel closes as focus moves, so the app comes forward first or the window stays behind everything.
    private func showSettings() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        AppLifetime.shared.openSettings()
        MenuPanelController.shared.close()
        Task { @MainActor in
            for _ in 0..<5 {
                try? await Task.sleep(for: .milliseconds(100))
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeKey && $0.identifier?.rawValue.contains("Settings") == true }) else { continue }
                window.collectionBehavior.insert(.moveToActiveSpace)
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                return
            }
        }
    }

    private func ratio(_ part: Int64, _ whole: Int64) -> Double {
        whole > 0 ? Double(part) / Double(whole) : 0
    }

    private func open(_ pane: Pane) {
        model.show(pane)
        MenuPanelController.shared.close()
    }
}

extension HealthIssue.Kind {
    /// The screen that helps with this problem.
    var pane: Pane {
        switch self {
        case .cache: .junk
        case .disk: .smart
        case .thermal, .memory, .cpu, .fans, .heavyApp, .restart: .monitor
        }
    }
}

private enum PanelDetail {
    case status, cpu, memory, disk, uptime, battery, fans, scan

    var title: String {
        switch self {
        case .status: AppLanguage.text("حالة الجهاز", "Device status")
        case .cpu: AppLanguage.text("المعالج", "CPU")
        case .memory: AppLanguage.text("الذاكرة", "Memory")
        case .disk: AppLanguage.text("الديسك", "Disk")
        case .uptime: AppLanguage.text("مدة التشغيل", "Uptime")
        case .battery: AppLanguage.text("البطارية", "Battery")
        case .fans: AppLanguage.text("المراوح", "Fans")
        case .scan: AppLanguage.text("آخر فحص", "Latest scan")
        }
    }

    var icon: String {
        switch self {
        case .status: "checkmark.circle"
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .disk: "internaldrive"
        case .uptime: "clock"
        case .battery: "battery.75"
        case .fans: "fan"
        case .scan: "wind"
        }
    }
}

private struct PanelStatus: View {
    @ObservedObject var watcher: HealthWatcher
    let english: Bool
    var body: some View {
        let clear = watcher.issues.isEmpty
        let title = english ? (clear ? "All clear" : "Needs attention") : (clear ? AppLanguage.text("كله تمام", "All clear") : AppLanguage.text("محتاج نظرة", "Needs attention"))
        Label(title, systemImage: clear ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .font(.caption.weight(.medium))
            .foregroundStyle(clear ? Theme.accent : Theme.warningText)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Capsule().fill(Theme.glassFill))
            .overlay(Capsule().strokeBorder(Theme.glassEdge))
    }
}

private struct PanelUptime: View {
    @ObservedObject var watcher: HealthWatcher
    var body: some View {
        let restart = watcher.issues.contains { $0.kind == .restart }
        VStack(alignment: .leading, spacing: 3) {
            Label(AppLanguage.text("شغال من", "Running for"), systemImage: "clock").font(.caption).foregroundStyle(.secondary)
            Text(HealthRules.uptimeText(days: watcher.uptimeDays)).font(.callout.weight(.semibold)).lineLimit(1)
            Text(restart ? AppLanguage.text("محتاج ريستارت", "Restart suggested") : AppLanguage.text("مش محتاج ريستارت", "No restart suggested")).font(.caption2)
                .foregroundStyle(restart ? Theme.warningText : Color.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .padding(10)
        .glass(radius: 14)
        .accessibilityElement(children: .combine)
    }
}

private struct PanelBattery: View {
    let status: BatteryStatus
    let health: BatteryHealth?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(status.charging ? AppLanguage.text("بتشحن", "Charging") : status.onPower ? AppLanguage.text("على الشاحن", "Connected to power") : AppLanguage.text("البطارية", "Battery"),
                  systemImage: status.charging ? "battery.100.bolt" : "battery.75")
                .font(.caption).foregroundStyle(.secondary)
            Text("\(status.percent)%").font(.callout.weight(.semibold)).monospacedDigit()
            Text(healthLine).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .padding(10)
        .glass(radius: 14)
        .accessibilityElement(children: .combine)
    }

    private var healthLine: String {
        guard let capacity = health?.maximumCapacity else { return AppLanguage.text("الصحة مش معروفة", "Battery health unknown") }
        if let cycles = health?.cycles { return AppLanguage.text("الصحة \(AppLanguage.number(capacity))% و\(AppLanguage.number(cycles)) دورة", "Health \(capacity)%, \(cycles) cycles") }
        return AppLanguage.text("الصحة \(AppLanguage.number(capacity))%", "Health \(capacity)%")
    }
}

private struct PanelIssues: View {
    @ObservedObject var watcher: HealthWatcher
    let english: Bool
    let showDetails: () -> Void
    var body: some View {
        ForEach(watcher.issues.filter { $0.kind != .restart }.prefix(3)) { issue in
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(issue.localizedTitle(english: english)).font(.callout.weight(.semibold))
                    Text(issue.localizedDetail(english: english)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button(english ? "View" : AppLanguage.text("شوف", "View"), action: showDetails)
            }
            .environment(\.layoutDirection, english ? .leftToRight : .rightToLeft)
            .padding(10)
            .glass(radius: 14, tint: Theme.warningText)
        }
    }
}

private struct RingTile: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.panelRevealed) private var revealed
    /// Nil until the panel opens, false while the gauge fills, then true.
    @State private var settled: Bool?
    let title: String
    let value: Double
    let detail: String
    let tint: Color

    var body: some View {
        // Whole percents, like the label, so a change nobody can see never redraws the gauge.
        let share = (min(max(value, 0), 1) * 100).rounded() / 100
        // Each opening draws the gauges from empty; later readings only nudge them.
        let drawn = revealed && settled != nil ? share : 0
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(tint.opacity(0.16), lineWidth: 6)
                Circle().trim(from: 0, to: drawn)
                    .stroke(tint.gradient, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion || !revealed ? nil : .easeOut(duration: settled == true ? 0.25 : 0.7), value: drawn)
                Text("\(Int((share * 100).rounded()))%").font(.system(.callout, design: .rounded).weight(.semibold)).monospacedDigit()
            }
            .frame(width: 58, height: 58)
            // Mirroring would start the gauge at the bottom and run it backwards.
            .environment(\.layoutDirection, .leftToRight)
            Text(AppLanguage.localized(title)).font(.caption.weight(.medium))
            Text(AppLanguage.localized(detail)).font(.caption2).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10).padding(.horizontal, 4)
        .glass(radius: 14)
        .task(id: revealed) {
            guard revealed else { settled = nil; return }
            settled = false
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { settled = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(AppLanguage.text("\(Int((share * 100).rounded()))%، \(detail)", "\(Int((share * 100).rounded()))%, \(detail)"))
    }
}

private struct FanTile: View {
    @ObservedObject var fans: FanController
    let showDetails: () -> Void
    @State private var manual = 50.0
    @State private var showsManual = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button(action: showDetails) {
                HStack(spacing: 8) {
                    Image(systemName: "fan").foregroundStyle(Pane.monitor.tint).accessibilityHidden(true)
                    Text(AppLanguage.text("المراوح", "Fans")).font(.callout.weight(.semibold))
                    Spacer()
                    if fans.fans.isEmpty {
                        Text(AppLanguage.text("الجهاز ده من غير مراوح", "This Mac has no fans")).font(.caption).foregroundStyle(.secondary)
                    } else if fans.fans.allSatisfy({ $0.rpm <= 0 }) {
                        Text(AppLanguage.text("واقفة", "Stopped")).font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(fans.fans) { fan in
                            Text(fan.rpm > 0 ? AppLanguage.text("\(AppLanguage.number(Int(fan.rpm))) لفة", "\(AppLanguage.number(Int(fan.rpm))) RPM") : AppLanguage.text("واقفة", "Stopped")).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(AppLanguage.text("اعرض تفاصيل المراوح", "Show fan details"))
            if !fans.fans.isEmpty {
                if fans.helperReady { controls } else { enable }
            }
            if let failure = fans.failure {
                Text(AppLanguage.localized(failure)).font(.caption).foregroundStyle(Theme.warningText).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .glass(radius: 14)
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                preset(AppLanguage.text("تلقائي", "Auto"), FanController.auto)
                preset(AppLanguage.text("متوسط", "Mid"), 50)
                preset(AppLanguage.text("أقصى", "Max"), 100)
                Button(AppLanguage.text("يدوي", "Manual")) { withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) { showsManual.toggle() } }
                    .buttonStyle(GlassButtonStyle(selected: showsManual || isCustom))
            }
            .disabled(fans.isBusy)
            if showsManual {
                Slider(value: $manual, in: 0...100, step: 5) { editing in
                    if !editing { Task { await fans.apply(percent: Int(manual)) } }
                }
                .accessibilityLabel(AppLanguage.text("سرعة المراوح", "Fan speed"))
                .accessibilityValue(AppLanguage.text("\(Int(manual)) في المية", "\(Int(manual)) percent"))
            }
        }
        .onAppear { if fans.percent >= 0 { manual = Double(fans.percent) } }
    }

    private var isCustom: Bool { ![FanController.auto, 50, 100].contains(fans.percent) }

    private func preset(_ title: String, _ percent: Int) -> some View {
        Button(title) {
            showsManual = false
            Task { await fans.apply(percent: percent) }
        }
        .buttonStyle(GlassButtonStyle(selected: fans.percent == percent))
    }

    private var enable: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(AppLanguage.text("التغيير محتاج إذن مرة واحدة بكلمة سر الجهاز. لحد ما تفعّله، النظام هو اللي بيتحكم.", "Changing fan control requires one-time administrator authorization. macOS controls the fans until you enable it."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button(AppLanguage.text("فعّل التحكم", "Enable control")) { Task { await fans.install() } }.disabled(fans.isBusy)
        }
    }
}

// MARK: - Settings

private struct TestAlarmRow: View {
    @ObservedObject var watcher: HealthWatcher
    var body: some View {
        Button(AppLanguage.text("جرّب صوت التنبيه", "Test alert sound")) { Task { await watcher.sendTestAlarm() } }
        if let result = watcher.testAlarmResult {
            Text(result).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(RunawayText.languageKey) private var statusLanguage = "ar"
    @AppStorage(Prefs.menuBar) private var menuBar = true
    @AppStorage(Prefs.autoScan) private var autoScan = true
    @AppStorage(Prefs.autoScanHours) private var hours = 24
    @AppStorage(Prefs.thresholdMB) private var thresholdMB = 1000
    @AppStorage(Prefs.healthWatch) private var healthWatch = true
    @State private var startsWithMac = LoginLaunch.isEnabled

    var body: some View {
        Form {
            Section(AppLanguage.text("لغة التطبيق", "App language")) {
                Picker(AppLanguage.text("اللغة", "Language"), selection: $statusLanguage) {
                    Text("العربية").tag("ar")
                    Text("English").tag("en")
                }
                Text(AppLanguage.text("بيغيّر لغة الشاشات والقوائم والتنبيهات واتجاه العرض.", "Changes the language of screens, menus, alerts, and layout direction."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(AppLanguage.text("استثناءات الفحص", "Scan exclusions")) { ScanExclusionsView() }
            Section(AppLanguage.text("شريط القوائم", "Menu Bar")) {
                Toggle(AppLanguage.text("اعرض Sweeply في شريط القوائم", "Show Sweeply in the menu bar"), isOn: $menuBar)
                Text(AppLanguage.text("قفل الشباك أو اختصار الإنهاء بيسيبه شغال في الخلفية، حتى لو أخفيت أيقونة شريط القوائم. للإنهاء الكامل استخدم زر «إنهاء Sweeply».", "Closing the window or using the quit shortcut keeps Sweeply running in the background, even when its menu bar icon is hidden. Use Quit Sweeply to exit completely."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(AppLanguage.text("إنهاء التطبيق", "Quit App")) {
                ExitSweeplyButton()
                Text(AppLanguage.text("ده زر الإنهاء الكامل. تقدر كمان تستخدم الإنهاء الإجباري من النظام. إغلاق الماك أو إعادة تشغيله بيتم بشكل طبيعي.", "Use this button to exit completely. You can also force quit from macOS. Shutdown and restart work normally."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(AppLanguage.text("حماية الملفات المهمة", "Important file protection")) {
                Text(AppLanguage.text("مفاتيح الدخول وكلمات السر، وملفات iCloud والتخزين السحابي، والنسخ الاحتياطية، ومكتبات الصور والموسيقى، والبريد والرسايل، وقواعد بيانات XAMPP، وأي مشروع فيه تاريخ git: دي كلها Sweeply مش بينقلها أبدًا، حتى لو حد اختارها.", "Sweeply never moves credentials, passwords, iCloud or cloud storage data, backups, photo or music libraries, mail or messages, XAMPP databases, or projects containing Git history."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text(AppLanguage.text("أي ملف تاني مش بيتحرك غير لما تختاره وتأكد، وبيروح السلة وتقدر ترجعه.", "Other files move only after you select and confirm them. They go to Trash with recovery available."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section(AppLanguage.text("التشغيل والمتابعة", "Startup and Monitoring")) {
                Toggle(AppLanguage.text("شغّل Sweeply مع الجهاز", "Start Sweeply with your Mac"), isOn: $startsWithMac)
                    .onChange(of: startsWithMac) { _, on in
                        if !LoginLaunch.set(enabled: on) { startsWithMac = LoginLaunch.isEnabled }
                    }
                Text(AppLanguage.text("بيستنى في شريط القوائم من غير شباك، وبترجع نفس سرعة المراوح اللي اخترتها.", "Starts in the menu bar without a window and restores your selected fan speed."))
                    .font(.caption).foregroundStyle(.secondary)
                Toggle(AppLanguage.text("تابع حالة الجهاز ونبّهني لو فيه مشكلة", "Monitor device health and alert me to problems"), isOn: $healthWatch)
                Text(AppLanguage.text("بينبهك بصوت لو الجهاز تقل، أو الكاش زاد، أو برنامج بقى تقيل، أو الجهاز محتاج ريستارت. التنبيه عمره ما بيقفل أو يمسح حاجة.", "Alerts you if your Mac slows down, cache grows, a process stays busy, or a restart is suggested. Alerts never quit apps or delete files."))
                    .font(.caption).foregroundStyle(.secondary)
                TestAlarmRow(watcher: model.watcher)
                RunawayAutoStopSetting()
            }
            Section(AppLanguage.text("الوصول الكامل للقرص", "Full Disk Access")) {
                Text(AppLanguage.text("اختياري. من غيره الفحص بيعدّي الأماكن المحمية ويقول إن النتيجة جزئية.", "Optional. Without it, scans skip protected locations and report partial results."))
                    .font(.caption).foregroundStyle(.secondary)
                Button(AppLanguage.text("افتح صفحة الإذن في إعدادات النظام", "Open permission page in System Settings")) {
                    DiskAccess.openSettings()
                }
            }
            Section(AppLanguage.text("الفحص التلقائي", "Automatic Scanning")) {
                Toggle(AppLanguage.text("افحص الملفات الزايدة تلقائي ونبّهني", "Scan junk automatically and notify me"), isOn: $autoScan)
                    .onChange(of: autoScan) { _, on in if on { AutoScanner.requestPermission() } }
                Picker(AppLanguage.text("كل قد إيه", "Frequency"), selection: $hours) {
                    Text(AppLanguage.text("6 ساعات", "6 hours")).tag(6)
                    Text(AppLanguage.text("12 ساعة", "12 hours")).tag(12)
                    Text(AppLanguage.text("يوم", "One day")).tag(24)
                    Text(AppLanguage.text("3 أيام", "3 days")).tag(72)
                    Text(AppLanguage.text("أسبوع", "One week")).tag(168)
                }
                .disabled(!autoScan)
                Picker(AppLanguage.text("نبّهني لما توصل", "Notify when size reaches"), selection: $thresholdMB) {
                    Text(Int64(500_000_000).bytes).tag(500)
                    Text(Int64(1_000_000_000).bytes).tag(1000)
                    Text(Int64(2_000_000_000).bytes).tag(2000)
                    Text(Int64(5_000_000_000).bytes).tag(5000)
                }
                .disabled(!autoScan)
                Text(AppLanguage.text("الفحص التلقائي بيحسب بس. عمره ما بينقل أو يمسح حاجة لوحده، ولازم انت تراجع وتأكد.", "Automatic scans only measure. Review and confirm before any file move."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Text(AppLanguage.text("تصميم وتطوير Ahmed Elsabbagh", "Made by Ahmed Elsabbagh"))
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .frame(width: 480)
        .glassSheet()
        .environment(\.layoutDirection, AppLanguage.layoutDirection)
    }
}
