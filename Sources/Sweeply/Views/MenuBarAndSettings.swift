import SwiftUI
import AppKit

// MARK: - Menu bar mini monitor

struct MenuBarView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var monitor = SystemMonitor()
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                LogoMark(size: 26)
                Text("Sweeply").font(.system(.headline, design: .rounded))
                Spacer()
            }
            MiniBar(title: "المعالج", value: monitor.cpu, detail: "\(Int((monitor.cpu * 100).rounded()))%",
                    tint: Pane.monitor.tint)
            MiniBar(title: "الذاكرة", value: ratio(monitor.memoryUsed, monitor.memoryTotal),
                    detail: "\(monitor.memoryUsed.bytes) من \(monitor.memoryTotal.bytes)", tint: Pane.duplicates.tint)
            MiniBar(title: "الديسك", value: ratio(monitor.diskTotal - monitor.diskFree, monitor.diskTotal),
                    detail: "\(monitor.diskFree.bytes) فاضي", tint: Pane.large.tint)
            Divider()
            HStack {
                Image(systemName: "wind").foregroundStyle(Pane.junk.tint)
                if model.isScanningJunk {
                    Text("بفحص…").foregroundStyle(.secondary)
                    ProgressView().controlSize(.small)
                    Button(model.junkScan.isCancelling ? "بوقف…" : "إلغاء") { model.junkScan.cancel() }
                        .disabled(model.junkScan.isCancelling)
                } else if model.junkScanned {
                    Text(model.junkScan.isRestored ? "نتيجة محفوظة: \(model.junkTotal.bytes)" : model.junkScan.report?.outcome == .partial ? "فحص جزئي: \(model.junkTotal.bytes)" : "نتيجة الفحص: \(model.junkTotal.bytes)")
                } else {
                    Text("لسه مفحصناش").foregroundStyle(.secondary)
                }
                Spacer()
                Button("افحص") { Task { await model.scanJunk() } }
                    .disabled(model.isScanningJunk)
            }
            HStack {
                Button("افتح Sweeply") { open(.smart) }
                    .buttonStyle(BrandButtonStyle())
                Button("راجع ونضّف") { open(.junk) }
                Spacer()
            }
            Divider()
            HStack {
                SettingsLink { Text("الإعدادات…") }
                Spacer()
                Button("اقفل Sweeply") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 300)
        .buttonStyle(GlassButtonStyle())
        .environment(\.layoutDirection, .rightToLeft)
        .onAppear { monitor.start() }
        .onDisappear { monitor.stop() }
    }

    private func ratio(_ part: Int64, _ whole: Int64) -> Double {
        whole > 0 ? Double(part) / Double(whole) : 0
    }

    private func open(_ pane: Pane) {
        model.pane = pane
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}

private struct MiniBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let value: Double
    let detail: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.callout.weight(.medium))
                Spacer()
                Text(detail).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                Capsule().fill(tint.opacity(0.15))
                    .overlay(alignment: .leading) {
                        Capsule().fill(tint.gradient).frame(width: geo.size.width * CGFloat(min(max(value, 0), 1)))
                    }
            }
            .frame(height: 7)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: value)
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @AppStorage(Prefs.menuBar) private var menuBar = true
    @AppStorage(Prefs.autoScan) private var autoScan = true
    @AppStorage(Prefs.autoScanHours) private var hours = 24
    @AppStorage(Prefs.thresholdMB) private var thresholdMB = 1000

    var body: some View {
        Form {
            Section("استثناءات الفحص") { ScanExclusionsView() }
            Section("شريط القوائم") {
                Toggle("اعرض Sweeply في شريط القوائم", isOn: $menuBar)
                Text("لما يكون شغّال، قفل الشباك مش بيقفل التطبيق، ويفضل في شريط القوائم.")
                    .font(.caption).foregroundStyle(.secondary)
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
