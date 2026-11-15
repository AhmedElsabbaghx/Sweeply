import SwiftUI
import AppKit

// MARK: - Menu bar panel

struct MenuBarLabel: View {
    @ObservedObject var watcher: HealthWatcher
    @AppStorage(RunawayText.languageKey) private var statusLanguage = "ar"

    var body: some View {
        Image(systemName: watcher.issues.isEmpty ? "sparkles" : "exclamationmark.triangle.fill")
            .accessibilityLabel(watcher.issues.first?.localizedTitle(english: statusLanguage == "en") ?? "Sweeply")
    }
}

struct MenuBarView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var monitor = SystemMonitor()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(RunawayText.languageKey) private var statusLanguage = "ar"
    @State private var detail: PanelDetail?
    @State private var battery = BatteryInfo.status()
    @State private var batteryHealth: BatteryHealth?
    @AccessibilityFocusState private var detailFocused: Bool
    @FocusState private var closeFocused: Bool
    private var statusEnglish: Bool { statusLanguage == "en" }

    private func detailTitle(_ item: PanelDetail) -> String {
        item == .status && statusEnglish ? "Device status" : item.title
    }

    private let batteryTicks = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 12) {
            header
            PanelIssues(watcher: model.watcher, english: statusEnglish) { showDetail(.status) }
            RunawayPanelRow(monitor: model.watcher.runaway) { open(.monitor) }
            HStack(spacing: 10) {
                detailButton(.cpu) {
                    RingTile(title: "المعالج", value: monitor.cpu, detail: "الحمل دلوقتي", tint: Pane.monitor.tint)
                }
                detailButton(.memory) {
                    RingTile(title: "الذاكرة", value: ratio(monitor.memoryUsed, monitor.memoryTotal),
                             detail: monitor.memoryUsed.bytes, tint: Pane.duplicates.tint)
                }
                detailButton(.disk) {
                    RingTile(title: "الديسك", value: ratio(monitor.diskTotal - monitor.diskFree, monitor.diskTotal),
                             detail: "\(monitor.diskFree.bytes) فاضي", tint: Pane.large.tint)
                }
            }
            HStack(spacing: 10) {
                detailButton(.uptime) { PanelUptime(watcher: model.watcher) }
                if let battery {
                    detailButton(.battery) { PanelBattery(status: battery, health: batteryHealth) }
                }
            }
            FanTile(fans: model.fans) { showDetail(.fans) }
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
        .fixedSize(horizontal: false, vertical: true)
        .buttonStyle(GlassButtonStyle())
        .background { GlassBackdrop().clipped() }
        .disabled(detail != nil)
        .allowsHitTesting(detail == nil)
        .accessibilityHidden(detail != nil)
        .overlay {
            if let detail { detailOverlay(detail) }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .onReceive(batteryTicks) { _ in battery = BatteryInfo.status() }
        .task {
            guard battery != nil else { return }
            batteryHealth = await Task.detached(priority: .utility) { BatteryInfo.health() }.value
        }
        .onAppear {
            monitor.start()
            model.fans.startReading()
            model.watcher.check()
        }
        .onDisappear {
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
            .accessibilityLabel("تفاصيل آخر فحص")
            if model.isScanningJunk {
                Text("بفحص…").foregroundStyle(.secondary)
                ProgressView().controlSize(.small)
                Spacer()
                Button(model.junkScan.isCancelling ? "بوقف…" : "إلغاء") { model.junkScan.cancel() }
                    .disabled(model.junkScan.isCancelling)
            } else {
                detailButton(.scan) {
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

    private func detailButton<Content: View>(_ item: PanelDetail, @ViewBuilder content: () -> Content) -> some View {
        Button { showDetail(item) } label: { content().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .help(item == .status && statusEnglish ? "Show device status" : "اعرض تفاصيل \(item.title)")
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
                        Picker(statusEnglish ? "Status language" : "لغة حالة الجهاز", selection: $statusLanguage) {
                            Text("العربية").tag("ar")
                            Text("English").tag("en")
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                    }
                    Button { showDetail(nil) } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(item == .status && statusEnglish ? "Close details" : "اقفل التفاصيل")
                        .focused($closeFocused)
                        .keyboardShortcut(.cancelAction)
                }
                if item == .status && !model.watcher.issues.isEmpty {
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
            .environment(\.layoutDirection, item == .status && statusEnglish ? .leftToRight : .rightToLeft)
            .accessibilityAddTraits(.isModal)
            .onAppear { closeFocused = true; detailFocused = true }
        }
        .onExitCommand { showDetail(nil) }
        .transition(.opacity)
    }

    private func detailRows(_ item: PanelDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) { detailContent(item) }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func detailContent(_ item: PanelDetail) -> some View {
        switch item {
        case .status:
            if model.watcher.issues.isEmpty {
                Text(statusEnglish ? "No device alerts right now." : "متابعة الحالة مفيهاش تنبيهات دلوقتي.").font(.callout)
            }
            ForEach(model.watcher.issues) { issue in
                Text(issue.localizedTitle(english: statusEnglish)).font(.callout.weight(.semibold))
                Text(issue.localizedDetail(english: statusEnglish)).font(.caption).foregroundStyle(.secondary)
                if let processName = issue.processName {
                    HealthProcessStopControl(processName: processName, monitor: model.watcher.runaway, english: statusEnglish)
                }
            }
        case .cpu:
            detailRow("الاستخدام الحالي", percent(monitor.cpu))
            detailRow("الأنوية المنطقية", ProcessInfo.processInfo.activeProcessorCount.formatted())
            if let error = monitor.processError {
                Text(error).font(.caption).foregroundStyle(.secondary)
            } else if !monitor.processes.isEmpty {
                Text("الأكثر استهلاكًا للمعالج").font(.caption.weight(.semibold))
                ForEach(monitor.processes.prefix(3)) { process in
                    detailRow(process.name, percent(process.cpu / 100))
                }
            }
        case .memory:
            detailRow("المستخدمة", monitor.memoryUsed.bytes)
            detailRow("الإجمالي", monitor.memoryTotal.bytes)
            detailRow("المستخدم من الإجمالي", percent(ratio(monitor.memoryUsed, monitor.memoryTotal)))
        case .disk:
            if monitor.diskTotal > 0 {
                detailRow("المستخدمة", max(0, monitor.diskTotal - monitor.diskFree).bytes)
                detailRow("المتاحة", monitor.diskFree.bytes)
                detailRow("الإجمالي", monitor.diskTotal.bytes)
            } else {
                Text("قراءة مساحة الديسك مش متاحة دلوقتي.").font(.callout)
            }
        case .uptime:
            detailRow("مدة التشغيل", HealthRules.uptimeText(days: model.watcher.uptimeDays))
            if let issue = model.watcher.issues.first(where: { $0.kind == .restart }) {
                Text(issue.detail).font(.caption).foregroundStyle(.secondary)
            } else {
                Text("متابعة الحالة مش مقترحة إعادة تشغيل دلوقتي.").font(.caption).foregroundStyle(.secondary)
            }
        case .battery:
            if let battery {
                detailRow("الشحن", percent(Double(battery.percent) / 100))
                detailRow("الطاقة", battery.charging ? "بتشحن" : battery.onPower ? "على الشاحن" : "على البطارية")
                detailRow("السعة القصوى", batteryHealth?.maximumCapacity.map { percent(Double($0) / 100) } ?? "مش متاحة")
                detailRow("دورات الشحن", batteryHealth?.cycles?.formatted() ?? "مش متاحة")
            } else {
                Text("قراءة البطارية مش متاحة دلوقتي.").font(.callout)
            }
        case .fans:
            detailRow("التحكم", model.fans.percent == FanController.auto ? "تلقائي" : percent(Double(model.fans.percent) / 100))
            if model.fans.fans.isEmpty { Text("مفيش قراءات مراوح متاحة.").font(.callout) }
            ForEach(Array(model.fans.fans.enumerated()), id: \.element.id) { index, fan in
                detailRow("المروحة \(index + 1)", "\(Int(fan.rpm).formatted()) لفة في الدقيقة")
            }
            if let failure = model.fans.failure { Text(failure).font(.caption).foregroundStyle(Theme.warningText) }
        case .scan:
            if model.isScanningJunk {
                Text("الفحص شغال دلوقتي.").font(.callout)
            } else if let report = model.junkScan.report, model.junkScanned {
                detailRow("الحجم المكتشف", model.junkTotal.bytes)
                detailRow("عدد العناصر", model.junkCount.formatted())
                detailRow("وقت الفحص", report.finishedAt.formatted(date: .abbreviated, time: .shortened))
                detailRow("حالة النتيجة", model.junkScan.isRestored ? "محفوظة" : report.outcome == .partial ? "جزئية" : "مكتملة")
            } else {
                Text("لسه مفيش نتيجة فحص.").font(.callout)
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
        share.formatted(.percent.precision(.fractionLength(0)))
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

private enum PanelDetail {
    case status, cpu, memory, disk, uptime, battery, fans, scan

    var title: String {
        switch self {
        case .status: "حالة الجهاز"
        case .cpu: "المعالج"
        case .memory: "الذاكرة"
        case .disk: "الديسك"
        case .uptime: "مدة التشغيل"
        case .battery: "البطارية"
        case .fans: "المراوح"
        case .scan: "آخر فحص"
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
        let title = english ? (clear ? "All clear" : "Needs attention") : (clear ? "كله تمام" : "محتاج نظرة")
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
    let status: BatteryStatus
    let health: BatteryHealth?

    var body: some View {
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

    private var healthLine: String {
        guard let capacity = health?.maximumCapacity else { return "الصحة مش معروفة" }
        if let cycles = health?.cycles { return "الصحة \(capacity)% و\(cycles) دورة" }
        return "الصحة \(capacity)%"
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
                Button(english ? "View" : "شوف", action: showDetails)
            }
            .environment(\.layoutDirection, english ? .leftToRight : .rightToLeft)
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
        .accessibilityLabel(title)
        .accessibilityValue("\(Int((share * 100).rounded()))%، \(detail)")
    }
}

private struct FanTile: View {
    @ObservedObject var fans: FanController
    let showDetails: () -> Void
    @State private var manual = 50.0
    @State private var showsManual = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button(action: showDetails) {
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
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("اعرض تفاصيل المراوح")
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
    @AppStorage(RunawayText.languageKey) private var statusLanguage = "ar"
    @AppStorage(Prefs.menuBar) private var menuBar = true
    @AppStorage(Prefs.autoScan) private var autoScan = true
    @AppStorage(Prefs.autoScanHours) private var hours = 24
    @AppStorage(Prefs.thresholdMB) private var thresholdMB = 1000
    @AppStorage(Prefs.healthWatch) private var healthWatch = true
    @State private var startsWithMac = LoginLaunch.isEnabled

    var body: some View {
        Form {
            Section("لغة حالة الجهاز") {
                Picker("اللغة", selection: $statusLanguage) {
                    Text("العربية").tag("ar")
                    Text("English").tag("en")
                }
                Text("الاختيار بيغيّر تنبيهات حالة الجهاز ونصوص إيقاف العمليات.")
                    .font(.caption).foregroundStyle(.secondary)
            }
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
