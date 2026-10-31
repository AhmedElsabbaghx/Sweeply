import SwiftUI
import AppKit

// MARK: - Uninstaller

struct UninstallerView: View {
    @State private var apps: [AppInfo] = []
    @StateObject private var appJob = ScanCoordinator<[AppInfo]>()
    @StateObject private var leftoverJob = ScanCoordinator<[CleanItem]>()
    @ObservedObject private var exclusions = ScanExclusions.shared
    @State private var leftoverTask: Task<Void, Never>?
    @State private var pickID = UUID()
    private var loading: Bool { appJob.isRunning }
    @State private var search = ""
    @State private var chosen: AppInfo?
    @State private var leftovers: [CleanItem] = []
    @State private var selected: Set<UUID> = []
    private var loadingLeftovers: Bool { leftoverJob.isRunning }

    private var filtered: [AppInfo] {
        search.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .uninstaller) {
                Button { Task { await load() } } label: { Label("تحديث", systemImage: "arrow.clockwise") }.disabled(loading)
            }
            ScanExclusionsView()
            ScanStatusView(scan: appJob)
            ScanStatusView(scan: leftoverJob)
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    TextField("دوّر على تطبيق", text: $search)
                        .textFieldStyle(.roundedBorder)
                        .padding(10)
                    if loading {
                        ScanningView(text: "بجمع التطبيقات…")
                    } else {
                        List(filtered, selection: Binding(get: { chosen?.id }, set: { id in pick(apps.first { $0.id == id }) })) { app in
                            HStack(spacing: 10) {
                                Image(nsImage: app.icon).resizable().frame(width: 28, height: 28)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(app.name).lineLimit(1)
                                    Text(app.version).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(app.size.bytes).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }
                            .tag(app.id)
                        }
                    }
                }
                .frame(width: 320)
                Divider()
                detail.frame(maxWidth: .infinity)
            }
        }
        .task { if apps.isEmpty { await load() } }
        .onDisappear { appJob.cancel(); leftoverJob.cancel(); pickID = UUID() }
    }

    @ViewBuilder private var detail: some View {
        if let app = chosen {
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    Image(nsImage: app.icon).resizable().frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.name).font(.title2.bold())
                        Text(app.bundleID).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        if app.isRunning {
                            Label("التطبيق شغال — اقفله الأول", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption).foregroundStyle(.orange)
                        }
                    }
                    Spacer()
                }
                .padding(18)
                Text("بيانات التطبيق وإعداداته مش مختارة تلقائيًا. راجعها واختارها بنفسك لو عايز تشيلها.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.bottom, 12)
                Divider()
                if loadingLeftovers {
                    ScanningView(text: "بدوّر على بواقي التطبيق…")
                } else {
                    List(leftovers) { item in
                        ItemRow(item: item, isOn: Binding(
                            get: { selected.contains(item.id) },
                            set: { if $0 { selected.insert(item.id) } else { selected.remove(item.id) } }))
                    }
                    .listStyle(.inset)
                }
                Divider()
                TrashActionBar(items: leftovers.filter { selected.contains($0.id) },
                               validate: { app.isRunning ? "\(app.name) شغال دلوقتي. اقفله وبعدين جرّب تاني." : nil },
                               onDone: { r in
                    if r.trashed.contains(app.url) {
                        apps.removeAll { $0.id == app.id }
                        chosen = nil
                    } else {
                        pick(app)
                    }
                },
                               selectableCount: leftovers.count,
                               onSelectAll: { on in selected = on ? Set(leftovers.map(\.id)) : [] },
                               selectAllShortcut: false)
                    .disabled(loadingLeftovers || loading || leftoverJob.report?.outcome == .cancelled || leftoverJob.scopeChanged)
            }
        } else {
            EmptyStateView(symbol: "app.dashed", title: "اختار تطبيق",
                           message: "هنعرض التطبيق والملفات اللي قدرنا نربطها بيه للمراجعة. الملفات المشتركة أو غير المؤكدة مش بنقترح إزالتها. تطبيقات آبل مش بتظهر هنا.")
        }
    }

    private func pick(_ app: AppInfo?) {
        chosen = app; leftovers = []; selected = []
        let token = UUID(); pickID = token
        leftoverJob.cancel()
        let previous = leftoverTask
        leftoverTask = Task {
            await previous?.value
            guard pickID == token, let app else { return }
            leftoverJob.reset()
            let report = await leftoverJob.run { AppUninstaller.leftovers(for: app, context: $0) }
            guard pickID == token else { return }
            leftovers = report.outcome == .cancelled ? [] : report.value
            selected = report.outcome == .completed ? Set(leftovers.filter(\.recommended).map(\.id)) : []
        }
    }

    private func load() async {
        pick(nil)
        let report = await appJob.run { AppUninstaller.listApps(context: $0) }
        apps = report.outcome == .cancelled ? [] : report.value
    }
}

// MARK: - Login items & launch agents

struct LoginItemsView: View {
    @StateObject private var scanJob = ScanCoordinator<[LaunchItem]>()
    @ObservedObject private var exclusions = ScanExclusions.shared
    @State private var items: [LaunchItem] = []
    @State private var selected: Set<UUID> = []

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .login) {
                Button { LoginItemsService.openSystemSettings() } label: { Label("Login Items في الإعدادات", systemImage: "gearshape") }
                Button { reload() } label: { Label("تحديث", systemImage: "arrow.clockwise") }.disabled(scanJob.isRunning)
            }
            ScanExclusionsView()
            ScanStatusView(scan: scanJob)
            Divider()
            if scanJob.isRunning {
                ScanningView(text: "براجع ملفات بدء التشغيل…")
            } else if items.isEmpty {
                EmptyStateView(symbol: "power", title: "مفيش نتائج معروضة", message: "النتيجة تخص ملفات الخدمات في المسارات المحددة؛ راجع حالة الفحص ومشاكل القراءة فوق.")
            } else {
                List {
                    section(.user, note: "تقدر تشيلها. هنوقفها وننقل ملفها للسلة.")
                    section(.allUsers, note: "للعرض بس — بتاعة النظام كله ومحتاجة صلاحيات admin.")
                    section(.daemon, note: "للعرض بس — خدمات بتشتغل قبل تسجيل الدخول.")
                }
                .listStyle(.inset)
            }
            Divider()
            TrashActionBar(items: items.filter { $0.editable && selected.contains($0.id) }.map(\.item),
                           before: { list in list.forEach { LoginItemsService.bootout($0.url) } },
                           onDone: { _ in reload() },
                           selectableCount: items.filter(\.editable).count,
                           onSelectAll: { on in selected = on ? Set(items.filter(\.editable).map(\.id)) : [] })
                .disabled(scanJob.isRunning || scanJob.scopeChanged)
        }
        .onAppear(perform: reload)
        .onDisappear { scanJob.cancel() }
    }

    @ViewBuilder private func section(_ scope: LaunchItem.Scope, note: String) -> some View {
        let list = items.filter { $0.scope == scope }
        if !list.isEmpty {
            Section {
                ForEach(list) { item in
                    HStack(spacing: 10) {
                        if item.editable {
                            Toggle("", isOn: Binding(
                                get: { selected.contains(item.id) },
                                set: { if $0 { selected.insert(item.id) } else { selected.remove(item.id) } }))
                                .toggleStyle(.checkbox).labelsHidden()
                        } else {
                            Image(systemName: "lock.fill").foregroundStyle(.tertiary).frame(width: 14)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.label).lineLimit(1)
                            Text(item.program).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        if item.disabled { badge("متوقف", .gray) }
                        if item.runAtLoad { badge("بيشتغل مع الدخول", Pane.login.tint) }
                        Button { NSWorkspace.shared.activateFileViewerSelecting([item.item.url]) } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.borderless)
                    }
                }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(scope.rawValue).font(.headline)
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption2.bold())
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }

    private func reload() {
        guard !scanJob.isRunning else { return }
        selected = []
        Task {
            let report = await scanJob.run { LoginItemsService.list(context: $0) }
            items = report.outcome == .cancelled ? [] : report.value
        }
    }
}

// MARK: - System monitor

struct MonitorView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var monitor = SystemMonitor()

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .monitor)
            Divider()
            ScrollView {
                VStack(spacing: 22) {
                    PerformanceCaptureView(capture: model.performance)
                    HStack(spacing: 18) {
                        UsageRing(value: monitor.cpu, title: "المعالج (CPU)",
                                  detail: "\(ProcessInfo.processInfo.activeProcessorCount) أنوية", tint: Pane.monitor.tint)
                        UsageRing(value: monitor.memoryTotal > 0 ? Double(monitor.memoryUsed) / Double(monitor.memoryTotal) : 0,
                                  title: "الذاكرة (RAM)",
                                  detail: "\(monitor.memoryUsed.bytes) من \(monitor.memoryTotal.bytes)", tint: Pane.duplicates.tint)
                        UsageRing(value: monitor.diskTotal > 0 ? Double(monitor.diskTotal - monitor.diskFree) / Double(monitor.diskTotal) : 0,
                                  title: "الديسك",
                                  detail: "\(monitor.diskFree.bytes) فاضي من \(monitor.diskTotal.bytes)", tint: Pane.large.tint)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("أكتر العمليات استهلاكًا للمعالج").font(.headline)
                        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                            GridRow {
                                Text("العملية").foregroundStyle(.secondary)
                                Text("CPU").foregroundStyle(.secondary)
                                Text("الذاكرة").foregroundStyle(.secondary)
                            }
                            .font(.caption)
                            Divider()
                            ForEach(monitor.processes) { p in
                                GridRow {
                                    Text(p.name).lineLimit(1)
                                    Text(String(format: "%.1f%%", p.cpu)).monospacedDigit()
                                    Text(p.memory.bytes).monospacedDigit()
                                }
                            }
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .padding(24)
            }
        }
        .onAppear { monitor.start() }
        .onDisappear { monitor.stop() }
    }
}

private struct UsageRing: View {
    let value: Double
    let title: String
    let detail: String
    let tint: Color

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().stroke(tint.opacity(0.15), lineWidth: 14)
                Circle()
                    .trim(from: 0, to: min(max(value, 0), 1))
                    .stroke(LinearGradient(colors: [tint.opacity(0.6), tint], startPoint: .top, endPoint: .bottom),
                            style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeInOut(duration: 0.6), value: value)
                Text("\(Int((value * 100).rounded()))%")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
            .frame(width: 130, height: 130)
            .environment(\.layoutDirection, .leftToRight)
            Text(title).font(.headline)
            Text(detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
