import SwiftUI
import AppKit

// MARK: - Menu bar panel

struct MenuBarLabel: View {
    @ObservedObject var watcher: HealthWatcher
    var body: some View {
        Image(systemName: watcher.issues.isEmpty ? "sparkles" : "exclamationmark.triangle.fill")
            .accessibilityLabel(watcher.issues.first?.title ?? "Sweeply")
    }
}

struct MenuBarView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var monitor = SystemMonitor()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(spacing: 12) {
            header
            PanelIssues(watcher: model.watcher, openPane: open)
            RunawayPanelRow(monitor: model.watcher.runaway) { open(.monitor) }
            HStack(spacing: 10) {
                RingTile(title: "المعالج", value: monitor.cpu, detail: "الحمل دلوقتي", tint: Pane.monitor.tint)
                RingTile(title: "الذاكرة", value: ratio(monitor.memoryUsed, monitor.memoryTotal),
                         detail: monitor.memoryUsed.bytes, tint: Pane.duplicates.tint)
                RingTile(title: "الديسك", value: ratio(monitor.diskTotal - monitor.diskFree, monitor.diskTotal),
                         detail: "\(monitor.diskFree.bytes) فاضي", tint: Pane.large.tint)
            }
            HStack(spacing: 10) {
                PanelUptime(watcher: model.watcher)
                PanelBattery()
            }
            FanTile(fans: model.fans)
            scanTile
            HStack(spacing: 8) {
                Button("افتح Sweeply") { open(.smart) }.buttonStyle(BrandButtonStyle())
                Spacer()
                Button(action: showSettings) { Image(systemName: "gearshape") }
                    .accessibilityLabel("الإعدادات").help("الإعدادات")
                ExitSweeplyButton(compact: true)
            }
        }
        .padding(14)
        .frame(width: 340)
        .buttonStyle(GlassButtonStyle())
        .background(GlassBackdrop())
        .environment(\.layoutDirection, .rightToLeft)
        .onAppear {
            monitor.start()
            model.fans.startReading()
            model.watcher.check()
        }
        .onDisappear {
            monitor.stop()
            model.fans.stopReading()
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            LogoMark(size: 28).accessibilityHidden(true)
            Text("Sweeply").font(.system(.headline, design: .rounded))
            Spacer()
            PanelStatus(watcher: model.watcher)
        }
    }

    private var scanTile: some View {
        HStack(spacing: 8) {
            Image(systemName: "wind").foregroundStyle(Pane.junk.tint).accessibilityHidden(true)
            if model.isScanningJunk {
                Text("بفحص…").foregroundStyle(.secondary)
                ProgressView().controlSize(.small)
                Spacer()
                Button(model.junkScan.isCancelling ? "بوقف…" : "إلغاء") { model.junkScan.cancel() }
                    .disabled(model.junkScan.isCancelling)
            } else {
                Group {
                    if model.junkScanned {
                        Text(model.junkScan.isRestored ? "محفوظ: \(model.junkTotal.bytes)" : model.junkScan.report?.outcome == .partial ? "جزئي: \(model.junkTotal.bytes)" : "النتيجة: \(model.junkTotal.bytes)")
                    } else {
                        Text("لسه مفحصناش").foregroundStyle(.secondary)
                    }
                }
                .font(.callout).lineLimit(1)
                Spacer()
                Button("افحص") { Task { await model.scanJunk() } }
                if model.junkScanned { Button("راجع") { open(.junk) } }
            }
        }
        .padding(10)
        .glass(radius: 14)
    }

    /// The panel closes as focus moves, so the app comes forward first or the window stays behind everything.
    private func showSettings() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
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
        model.pane = pane
        NSApp.setActivationPolicy(.regular)
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}

private struct PanelStatus: View {
    @ObservedObject var watcher: HealthWatcher
    var body: some View {
        let clear = watcher.issues.isEmpty
        Label(clear ? "كله تمام" : "محتاج نظرة", systemImage: clear ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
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
            Label("شغال من", systemImage: "clock").font(.caption).foregroundStyle(.secondary)
            Text(HealthRules.uptimeText(days: watcher.uptimeDays)).font(.callout.weight(.semibold)).lineLimit(1)
            Text(restart ? "محتاج ريستارت" : "مش محتاج ريستارت").font(.caption2)
                .foregroundStyle(restart ? Theme.warningText : Color.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .padding(10)
        .glass(radius: 14)
        .accessibilityElement(children: .combine)
    }
}

private struct PanelBattery: View {
    @State private var status = BatteryInfo.status()
    @State private var health: BatteryHealth?
    private let ticks = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if let status {
                VStack(alignment: .leading, spacing: 3) {
                    Label(status.charging ? "بتشحن" : status.onPower ? "على الشاحن" : "البطارية",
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
        }
        .onReceive(ticks) { _ in status = BatteryInfo.status() }
        .task {
            health = await Task.detached(priority: .utility) { BatteryInfo.health() }.value
        }
    }

    private var healthLine: String {
        guard let capacity = health?.maximumCapacity else { return "الصحة مش معروفة" }
        if let cycles = health?.cycles { return "الصحة \(capacity)% و\(cycles) دورة" }
        return "الصحة \(capacity)%"
    }
}

private struct PanelIssues: View {
    @ObservedObject var watcher: HealthWatcher
    let openPane: (Pane) -> Void
    var body: some View {
        ForEach(watcher.issues.filter { $0.kind != .restart }.prefix(3)) { issue in
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(issue.title).font(.callout.weight(.semibold))
                    Text(issue.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button("شوف") { openPane(issue.kind == .disk || issue.kind == .cache ? .junk : .monitor) }
            }
            .padding(10)
            .glass(radius: 14, tint: Theme.warningText)
        }
    }
}

private struct RingTile: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let value: Double
    let detail: String
    let tint: Color

    var body: some View {
        let share = min(max(value, 0), 1)
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(tint.opacity(0.16), lineWidth: 6)
                Circle().trim(from: 0, to: share)
                    .stroke(tint.gradient, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: share)
                Text("\(Int((share * 100).rounded()))%").font(.system(.callout, design: .rounded).weight(.semibold)).monospacedDigit()
            }
            .frame(width: 58, height: 58)
            Text(title).font(.caption.weight(.medium))
            Text(detail).font(.caption2).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10).padding(.horizontal, 4)
        .glass(radius: 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(detail)")
    }
}

private struct FanTile: View {
    @ObservedObject var fans: FanController
    @State private var manual = 50.0
    @State private var showsManual = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "fan").foregroundStyle(Pane.monitor.tint).accessibilityHidden(true)
                Text("المراوح").font(.callout.weight(.semibold))
                Spacer()
                if fans.fans.isEmpty {
                    Text("الجهاز ده من غير مراوح").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(fans.fans) { fan in
                        Text(fan.rpm > 0 ? "\(Int(fan.rpm)) لفة" : "واقفة").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
            if !fans.fans.isEmpty {
                if fans.helperReady { controls } else { enable }
            }
            if let failure = fans.failure {
                Text(failure).font(.caption).foregroundStyle(Theme.warningText).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .glass(radius: 14)
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                preset("تلقائي", FanController.auto)
                preset("متوسط", 50)
                preset("أقصى", 100)
                Button("يدوي") { showsManual.toggle() }
                    .buttonStyle(GlassButtonStyle(selected: showsManual || isCustom))
            }
            .disabled(fans.isBusy)
            if showsManual {
                Slider(value: $manual, in: 0...100, step: 5) { editing in
                    if !editing { Task { await fans.apply(percent: Int(manual)) } }
                }
                .accessibilityLabel("سرعة المراوح")
                .accessibilityValue("\(Int(manual)) في المية")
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
            Text("التغيير محتاج إذن مرة واحدة بكلمة سر الجهاز. لحد ما تفعّله، النظام هو اللي بيتحكم.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("فعّل التحكم") { Task { await fans.install() } }.disabled(fans.isBusy)
        }
    }
}

// MARK: - Settings

private struct TestAlarmRow: View {
    @ObservedObject var watcher: HealthWatcher
    var body: some View {
        Button("جرّب صوت التنبيه") { Task { await watcher.sendTestAlarm() } }
        if let result = watcher.testAlarmResult {
            Text(result).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(Prefs.menuBar) private var menuBar = true
    @AppStorage(Prefs.autoScan) private var autoScan = true
    @AppStorage(Prefs.autoScanHours) private var hours = 24
    @AppStorage(Prefs.thresholdMB) private var thresholdMB = 1000
    @AppStorage(Prefs.healthWatch) private var healthWatch = true
    @State private var startsWithMac = LoginLaunch.isEnabled

    var body: some View {
        Form {
            Section("استثناءات الفحص") { ScanExclusionsView() }
            Section("شريط القوائم") {
                Toggle("اعرض Sweeply في شريط القوائم", isOn: $menuBar)
                Text("قفل الشباك أو اختصار الإنهاء بيسيبه شغال في الخلفية، حتى لو أخفيت أيقونة شريط القوائم. للإنهاء الكامل استخدم زر «إنهاء Sweeply».")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("إنهاء التطبيق") {
                ExitSweeplyButton()
                Text("ده زر الإنهاء الكامل. تقدر كمان تستخدم الإنهاء الإجباري من النظام. إغلاق الماك أو إعادة تشغيله بيتم بشكل طبيعي.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("حماية الملفات المهمة") {
                Text("مفاتيح الدخول وكلمات السر، وملفات iCloud والتخزين السحابي، والنسخ الاحتياطية، ومكتبات الصور والموسيقى، والبريد والرسايل، وقواعد بيانات XAMPP، وأي مشروع فيه تاريخ git: دي كلها Sweeply مش بينقلها أبدًا، حتى لو حد اختارها.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text("أي ملف تاني مش بيتحرك غير لما تختاره وتأكد، وبيروح السلة وتقدر ترجعه.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section("التشغيل والمتابعة") {
                Toggle("شغّل Sweeply مع الجهاز", isOn: $startsWithMac)
                    .onChange(of: startsWithMac) { _, on in
                        if !LoginLaunch.set(enabled: on) { startsWithMac = LoginLaunch.isEnabled }
                    }
                Text("بيستنى في شريط القوائم من غير شباك، وبترجع نفس سرعة المراوح اللي اخترتها.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("تابع حالة الجهاز ونبّهني لو فيه مشكلة", isOn: $healthWatch)
                Text("بينبهك بصوت لو الجهاز تقل، أو الكاش زاد، أو برنامج بقى تقيل، أو الجهاز محتاج ريستارت. التنبيه عمره ما بيقفل أو يمسح حاجة.")
                    .font(.caption).foregroundStyle(.secondary)
                TestAlarmRow(watcher: model.watcher)
                RunawayAutoStopSetting()
            }
            Section("الوصول الكامل للقرص") {
                Text("اختياري. من غيره الفحص بيعدّي الأماكن المحمية ويقول إن النتيجة جزئية.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("افتح صفحة الإذن في إعدادات النظام") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            Section("الفحص التلقائي") {
                Toggle("افحص الملفات الزايدة تلقائي ونبّهني", isOn: $autoScan)
                    .onChange(of: autoScan) { _, on in if on { AutoScanner.requestPermission() } }
                Picker("كل قد إيه", selection: $hours) {
                    Text("6 ساعات").tag(6)
                    Text("12 ساعة").tag(12)
                    Text("يوم").tag(24)
                    Text("3 أيام").tag(72)
                    Text("أسبوع").tag(168)
                }
                .disabled(!autoScan)
                Picker("نبّهني لما توصل", selection: $thresholdMB) {
                    Text("500 MB").tag(500)
                    Text("1 GB").tag(1000)
                    Text("2 GB").tag(2000)
                    Text("5 GB").tag(5000)
                }
                .disabled(!autoScan)
                Text("الفحص التلقائي بيحسب بس. عمره ما بينقل أو يمسح حاجة لوحده، ولازم انت تراجع وتأكد.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .frame(width: 480)
        .glassSheet()
        .environment(\.layoutDirection, .rightToLeft)
    }
}
