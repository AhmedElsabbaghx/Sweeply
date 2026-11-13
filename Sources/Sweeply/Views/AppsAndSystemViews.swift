import SwiftUI
import AppKit

// MARK: - Uninstaller

/// Shared across visits to this pane so a running transfer cannot be replaced
/// by leaving the pane and opening it again.
@MainActor
final class UninstallTransfer: ObservableObject {
    @Published private(set) var isRunning = false

    func begin() -> Bool {
        guard !isRunning else { return false }
        isRunning = true
        return true
    }

    func end() { isRunning = false }
}

struct UninstallerView: View {
    @ObservedObject var transfer: UninstallTransfer
    @State private var apps: [AppInfo] = []
    @StateObject private var appJob = ScanCoordinator<[AppInfo]>()
    @StateObject private var leftoverJob = ScanCoordinator<AppRemovalPlan>()
    @ObservedObject private var exclusions = ScanExclusions.shared
    @State private var leftoverTask: Task<Void, Never>?
    @State private var pickID = UUID()
    private var loading: Bool { appJob.isRunning }
    @State private var search = ""
    @State private var showHostsComparison = false
    @State private var chosen: AppInfo?
    @State private var leftovers: [CleanItem] = []
    @State private var removalPlan = AppRemovalPlan()
    @State private var selected: Set<UUID> = []
    private var loadingLeftovers: Bool { leftoverJob.isRunning }
    private var leftoverCoverageNotes: [String] {
        guard let report = leftoverJob.report, report.outcome != .cancelled else { return [] }
        var notes: [String] = []
        if report.value.ownershipCoverage == .leftoversWithheld {
            notes.append("بعض البواقي مش متاحة للنقل لأن ملكيتها ما اتأكدتش.")
        } else if report.value.ownershipCoverage == .limited {
            notes.append("مراجعة الملكية محدودة. راجع الأدلة قبل اختيار أي بواقي.")
        }
        if !report.value.servicesComplete {
            notes.append("مراجعة الخدمات المرتبطة بالتطبيق مش كاملة. راجع تنبيهات الإزالة قبل النقل.")
        }
        return notes
    }

    private var leftoversLocked: Bool { loadingLeftovers || loading || leftoverJob.report?.outcome == .cancelled || leftoverJob.scopeChanged }

    private var selectedItems: [CleanItem] {
        leftovers.filter { selected.contains($0.id) }
    }

    private var serviceRemovalBlock: String? {
        guard removalPlan.servicesComplete else {
            return "حصر الخدمات ناقص؛ النقل متوقف. راجع تفاصيل الفحص وافحص التطبيق تاني."
        }
        if let service = selectedItems.lazy.flatMap({ $0.uninstallProof?.services ?? [] }).first(where: { !$0.canStop }) {
            return "النقل متوقف لحماية الخدمة " + service.label + ": " + (service.refusal ?? "الإيقاف غير متاح.")
        }
        return nil
    }

    @ViewBuilder private var coverageNote: some View {
        if let coverage = removalPlan.ownershipCoverage, !leftoversLocked {
            if let block = serviceRemovalBlock {
                Label(block, systemImage: "lock").foregroundStyle(Theme.warningText)
            }
            if coverage == .leftoversWithheld {
                Label("حصر مالكي البيانات ناقص؛ البواقي محمية ومش متاحة للنقل. راجع تفاصيل الفحص.", systemImage: "shield")
                    .foregroundStyle(Theme.warningText)
            } else if serviceRemovalBlock == nil,
                      coverage == .limited || appJob.report?.outcome == .partial || leftoverJob.report?.outcome == .partial {
                Label("الفحص ما غطّاش كل الأماكن. العناصر المتاحة تقدر تراجعها؛ سويبلي هيعيد التحقق منها قبل النقل.", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var filtered: [AppInfo] {
        search.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .uninstaller) {
                Button { Task { await load() } } label: { Label("تحديث", systemImage: "arrow.clockwise") }.disabled(loading || transfer.isRunning)
            }
            if transfer.isRunning {
                Label("إزالة تطبيق شغّالة. استنى النتيجة قبل ما تختار تطبيق تاني.", systemImage: "clock")
                    .font(.callout).foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 20).padding(.bottom, 8)
            }
            ScanExclusionsView().disabled(transfer.isRunning)
            ScanStatusView(scan: appJob, scope: "قايمة التطبيقات", compact: chosen != nil && !loading)
                .disabled(transfer.isRunning)
            // Two expanded status cards can leave no usable review row at minimum height.
            // Keep the outcome, scope warning and issue details visible without repeating the explanation.
            ScanStatusView(scan: leftoverJob, scope: "ملفات التطبيق", compact: chosen != nil && !loadingLeftovers,
                           coverageNotes: leftoverCoverageNotes)
                .disabled(transfer.isRunning)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    TextField("دوّر على تطبيق", text: $search)
                        .textFieldStyle(.roundedBorder)
                        .padding(10)
                    if loading {
                        ScanningView(text: "بجمع التطبيقات…")
                    } else {
                        List(filtered, selection: Binding(get: { chosen?.id }, set: { id in
                            guard !transfer.isRunning else { return }
                            pick(apps.first { $0.id == id })
                        })) { app in
                            HStack(spacing: 10) {
                                Image(nsImage: app.icon).resizable().frame(width: 28, height: 28).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(app.name).lineLimit(1).truncationMode(.middle).help(app.name)
                                    Text(app.version).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(app.size.bytes).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }
                            .tag(app.id)
                            .glassRowBackground(selected: chosen?.id == app.id)
                        }
                        .listStyle(.inset)
                        .scrollContentBackground(.hidden)
                    }
                }
                .frame(width: 320)
                .disabled(transfer.isRunning)
                Divider()
                VStack(spacing: 0) {
                    detail
                    // Keep the alert mounted after the selected app leaves the list.
                    actionBar(for: chosen, token: pickID)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .sheet(isPresented: $showHostsComparison) {
            if let chosen { HostsComparisonView(appName: chosen.name) }
        }
        .onChange(of: leftoversLocked) { _, locked in if locked { selected = [] } }
        .task(id: transfer.isRunning) { if apps.isEmpty && !transfer.isRunning { await load() } }
        .onDisappear { appJob.cancel(); leftoverJob.cancel(); pickID = UUID() }
    }

    @ViewBuilder private var detail: some View {
        if let app = chosen {
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    Image(nsImage: app.icon).resizable().frame(width: 64, height: 64).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.name).font(.title2.bold())
                        Text(app.bundleID).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        if app.isRunning {
                            Label("التطبيق شغال — اقفله الأول", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption).foregroundStyle(Theme.warningText)
                        }
                    }
                    Spacer()
                }
                .padding(18)
                Text("المكتشف مش معناه إنه محدد للإزالة. راجع الملفات والخدمات قبل الاختيار؛ مفيش اختيار تلقائي، ومفيش حذف نهائي.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.bottom, 12)
                if loadingLeftovers {
                    ScanningView(text: "بدوّر على بواقي التطبيق…")
                } else {
                    removalNotes
                    ItemChecklist(items: leftovers, selected: $selected, selectionEnabled: !leftoversLocked && !transfer.isRunning)
                }
            }
        } else {
            EmptyStateView(symbol: "app.dashed", title: "اختار تطبيق",
                           message: "هنعرض التطبيق والملفات اللي قدرنا نربطها بيه للمراجعة. الملفات المشتركة أو غير المؤكدة مش بنقترح إزالتها. تطبيقات آبل مش بتظهر هنا.")
        }
    }

    private var removalNotes: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("مكتشف: \(leftovers.count + removalPlan.observations.count) عنصر • محدد: \(selected.count) • خدمات مرتبطة: \(removalPlan.services.count)")
                .font(.caption).monospacedDigit()
            coverageNote.font(.caption)
            DisclosureGroup("الملفات المحفوظة والخدمات وحدود الفحص") {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(removalPlan.services, id: \.plist) { service in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(service.label).font(.headline)
                                Text(service.evidence)
                                Text(service.canStop ? (service.requiresAdministrator ? "محتاج تفويض مؤقت من نافذة النظام. هنوقفه ونتحقق قبل النقل؛ استرجاع ملفه محتاج التطبيق الأصلي الأول." : "هيتوقف ويتلغى تسجيله قبل نقل أي ملف مرتبط. استرجاع الملف مش بيعيد تشغيل الخدمة تلقائيًا.") : service.refusal ?? "الإيقاف غير متاح")
                                    .foregroundStyle(service.canStop ? Theme.secondaryText : Theme.warningText)
                                Text(service.program.path).environment(\.layoutDirection, .leftToRight).textSelection(.enabled)
                            }
                        }
                        ForEach(removalPlan.observations) { item in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.url.lastPathComponent).font(.headline)
                                Text(item.url.path).environment(\.layoutDirection, .leftToRight).textSelection(.enabled)
                                Text(item.size.map { "الحجم المقاس: " + $0.bytes } ?? "الحجم غير مقاس")
                                Text(item.evidence)
                                Text("محفوظ: " + item.refusal).foregroundStyle(Theme.warningText)
                            }
                        }
                        Text("التغطية محدودة بالمسارات المقروءة. بيانات الدعم والمشاريع والحاويات المشتركة محفوظة. الاستثناء لخدمات نظام الطرف الثالث المثبتة فقط. خدمات كل المستخدمين والتسجيلات المدمجة غير المدعومة محفوظة؛ مش بنعرضها كإزالة مكتملة.")
                    }
                    .font(.caption).frame(maxWidth: .infinity, alignment: .leading).padding(6)
                }.frame(height: 160)
            }.font(.caption)
            Button { showHostsComparison = true } label: {
                Label("راجع تغييرات الاتصال", systemImage: "network")
            }
            .font(.caption)
            .disabled(transfer.isRunning)
        }
        .padding(.horizontal, 18).padding(.bottom, 8)
        .layoutPriority(1)
    }

    private func actionBar(for app: AppInfo?, token: UUID) -> some View {
        let finish: (TrashResult) -> Void = { result in
            guard let app, pickID == token else { return }
            if result.trashed.contains(where: { $0.standardizedFileURL.path == app.url.standardizedFileURL.path }) {
                apps.removeAll { $0.id == app.id }
                pick(nil)
            } else {
                pick(app)
            }
        }
        return TrashActionBar(items: selectedItems,
                              validate: {
                                  guard let app, pickID == token, !leftoversLocked else {
                                      return "النتيجة اتغيّرت. افحص التطبيق تاني قبل التنفيذ."
                                  }
                                  if let block = serviceRemovalBlock { return block }
                                  return app.isRunning ? "\(app.name) شغال دلوقتي. اقفله وبعدين جرّب تاني." : nil
                              },
                              onDone: { result in
                                  if result.needsAdmin.isEmpty { finish(result) }
                              },
                              selectableCount: leftovers.count,
                              onSelectAll: { on in selected = on ? Set(leftovers.map(\.id)) : [] },
                              selectAllShortcut: false,
                              uninstallTransfer: transfer,
                              onAdminDeclined: finish)
            .disabled(app == nil || leftoversLocked)
    }

    private func pick(_ app: AppInfo?) {
        chosen = app; leftovers = []; removalPlan = AppRemovalPlan(); selected = []
        let token = UUID(); pickID = token
        leftoverJob.cancel()
        let previous = leftoverTask
        leftoverTask = Task {
            await previous?.value
            guard pickID == token else { return }
            leftoverJob.reset()
            guard let app else { return }
            let report = await leftoverJob.run { AppRemovalPlan.inspect(app, context: $0) }
            guard pickID == token else { return }
            removalPlan = report.outcome == .cancelled ? AppRemovalPlan() : report.value
            leftovers = removalPlan.items
            selected = []
        }
    }

    private func load() async {
        guard !transfer.isRunning else { return }
        pick(nil)
        let report = await appJob.run { AppUninstaller.listApps(context: $0) }
        apps = report.outcome == .cancelled ? [] : report.value
    }
}

// MARK: - Login items & launch agents

struct LoginItemsView: View {
    @StateObject private var scanJob = ScanCoordinator<StartupReport>()
    @ObservedObject private var exclusions = ScanExclusions.shared
    @State private var report: StartupReport?
    @State private var selected: Set<UUID> = []
    @State private var focusedID: UUID?
    @State private var settingsFailed = false
    @State private var stopWarnings: [String] = []
    @State private var loadToken = 0
    @State private var loadTask: Task<Void, Never>?
    private let stopLog = StartupStopLog()

    private var items: [LaunchItem] { report?.items ?? [] }
    private var problems: [StartupFileProblem] { report?.problems ?? [] }
    /// A cancelled or out-of-scope result stays readable, but nothing in it can go to review.
    private var reviewLocked: Bool { scanJob.isRunning || scanJob.scopeChanged || scanJob.report?.outcome == .cancelled }
    private var editableItems: [LaunchItem] { reviewLocked ? [] : items.filter(\.editable) }

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .login) {
                Button { settingsFailed = !LoginItemsService.openSystemSettings() } label: { Label("Login Items في الإعدادات", systemImage: "gearshape") }
                Button { reload() } label: { Label("تحديث", systemImage: "arrow.clockwise") }.disabled(scanJob.isRunning)
            }
            ScanExclusionsView()
            ScanStatusView(scan: scanJob, coverageNotes: [
                report?.launchdStateKnown == false ? "حالة بعض خدمات بدء التشغيل مش مؤكدة لأن قراءة سجل النظام تعذّرت." : nil,
                report?.limitReached == true ? "عدد ملفات بدء التشغيل عدى حد القراءة. بعض الملفات مش داخلة في النتيجة." : nil
            ].compactMap { $0 })
            notes
            if scanJob.isRunning {
                ScanningView(text: "براجع ملفات بدء التشغيل…")
            } else if items.isEmpty && problems.isEmpty {
                EmptyStateView(symbol: "power", title: "مفيش نتائج معروضة", message: "النتيجة تخص ملفات الخدمات في المسارات المحددة؛ راجع حالة الفحص ومشاكل القراءة فوق.")
            } else {
                List(selection: $focusedID) {
                    section(.user, note: "تقدر تراجع وتشيل بتاعتك. هنحاول نوقفها وننقل ملفها للسلة، وخدمات Apple للعرض بس.")
                    section(.allUsers, note: "للعرض بس — بتاعة النظام كله ومحتاجة صلاحيات admin.")
                    section(.daemon, note: "للعرض بس — خدمات بتشتغل قبل تسجيل الدخول.")
                    problemSection
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .onKeyPress(keys: [.space]) { press in
                    guard press.modifiers.intersection([.control, .option, .command]).isEmpty,
                          let focusedID, editableItems.contains(where: { $0.id == focusedID }) else { return .ignored }
                    if selected.contains(focusedID) { selected.remove(focusedID) } else { selected.insert(focusedID) }
                    return .handled
                }
            }
            TrashActionBar(items: editableItems.filter { selected.contains($0.id) }.map(\.item),
                           before: stopBeforeTrash,
                           onDone: { _ in stopWarnings = stopLog.drain(); reload() },
                           selectableCount: editableItems.count,
                           onSelectAll: { on in selected = on ? Set(editableItems.map(\.id)) : [] })
                .disabled(reviewLocked)
        }
        .onAppear(perform: reload)
        .onDisappear { loadToken += 1; scanJob.cancel() }
    }

    /// Runs on the Trash worker, so it takes a copy of the labels rather than reading view state.
    private var stopBeforeTrash: @Sendable ([CleanItem]) -> Void {
        let labels = Dictionary(items.map { ($0.item.url, $0.label) }, uniquingKeysWith: { kept, _ in kept })
        return { [stopLog] list in
            for item in list {
                let label = labels[item.url] ?? item.url.deletingPathExtension().lastPathComponent
                if let warning = LoginItemsService.stopBeforeTrash(url: item.url, label: label) { stopLog.add(warning) }
            }
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label("بنعرض ملفات launchd بس. التطبيقات اللي بتتسجل بنفسها بتظهر في إعدادات النظام، ومن هناك بتتحكم فيها.", systemImage: "info.circle")
                .foregroundStyle(.secondary)
            if report?.launchdStateKnown == false {
                Label("مقدرناش نقرا سجل launchd، فحالة الإيقاف من الملف نفسه وممكن تكون مختلفة.", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warningText)
            }
            if report?.limitReached == true {
                Label("الفولدر فيه ملفات أكتر من الحد، فبنعرض أول \(LoginItemsService.maxFilesPerFolder) بس.", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warningText)
            }
            if settingsFailed {
                Label("مقدرناش نفتح الإعدادات؛ افتح System Settings ثم General ثم Login Items يدويًا.", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warningText)
            }
            ForEach(stopWarnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warningText)
                    .lineLimit(1).truncationMode(.middle).help(warning)
            }
        }
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.bottom, 8)
    }

    @ViewBuilder private func section(_ scope: LaunchItem.Scope, note: String) -> some View {
        let list = items.filter { $0.scope == scope }
        if !list.isEmpty {
            Section {
                ForEach(list) { item in
                    HStack(spacing: 10) {
                        if item.editable && !reviewLocked {
                            Toggle("", isOn: Binding(
                                get: { selected.contains(item.id) },
                                set: { if $0 { selected.insert(item.id) } else { selected.remove(item.id) } }))
                                .toggleStyle(.checkbox).labelsHidden()
                                .accessibilityLabel("ضيف \(item.label) لمراجعة النقل للسلة")
                        } else {
                            Image(systemName: "lock.fill").foregroundStyle(.tertiary).frame(width: 14)
                                .help(item.blockReason ?? "للعرض بس")
                                .accessibilityLabel(item.blockReason ?? "للعرض بس")
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.label).lineLimit(1).truncationMode(.middle).help(item.label)
                            Text(item.owner.map { "من \($0)" } ?? "المصدر مش محدد").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            Text(item.program).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                .help(item.program).environment(\.layoutDirection, .leftToRight)
                        }
                        Spacer()
                        if item.programState == .missing { badge("البرنامج مش موجود", Theme.warningText) }
                        if item.disabled { badge(item.disabledByLaunchd == true ? "متوقف من launchd" : "متوقف", .gray) }
                        else if item.disabledByLaunchd == false { badge("مفعّل", Theme.accent) }
                        if item.runAtLoad { badge("بيشتغل مع الدخول", Pane.login.tint) }
                        if item.keepAlive { badge("بيفضل شغال", Pane.login.tint) }
                        ForEach(item.triggers, id: \.self) { badge($0, .gray) }
                        Button { NSWorkspace.shared.activateFileViewerSelecting([item.item.url]) } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("اعرض ملف \(item.label) في Finder")
                    }
                    .tag(item.id)
                    .glassRowBackground(selected: selected.contains(item.id) || focusedID == item.id)
                }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(scope.rawValue).font(.headline)
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var problemSection: some View {
        if !problems.isEmpty {
            Section {
                ForEach(problems) { problem in
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).frame(width: 14).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(problem.url.lastPathComponent).lineLimit(1).truncationMode(.middle).help(problem.url.path)
                            Text(problem.scope.rawValue + " — " + problem.reason).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Button { NSWorkspace.shared.activateFileViewerSelecting([problem.url]) } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("اعرض \(problem.url.lastPathComponent) في Finder")
                    }
                    .accessibilityElement(children: .combine)
                    .selectionDisabled()
                    .glassRowBackground()
                }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("ملفات مقدرناش نفهمها").font(.headline)
                    Text("حالتها مش معروفة ومفيش إجراء ليها هنا.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        // Text stays at readable contrast on the pale fill in both appearances; the color only tints the fill.
        Text(text).font(.caption2.bold()).lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(.primary)
    }

    private func reload() {
        loadToken += 1
        let token = loadToken
        selected = []
        focusedID = nil
        report = nil
        scanJob.cancel()
        let previous = loadTask
        loadTask = Task {
            await previous?.value
            guard token == loadToken else { return }
            let result = await scanJob.run { LoginItemsService.inspect(context: $0) }
            guard token == loadToken else { return }
            report = result.value
        }
    }
}

// MARK: - System monitor

struct MonitorView: View {
    @EnvironmentObject var model: AppModel
    @State private var monitor = SystemMonitor()
    @AppStorage(SystemMonitor.RefreshInterval.preferenceKey) private var refreshSeconds = SystemMonitor.RefreshInterval.balanced.rawValue

    private var refreshInterval: SystemMonitor.RefreshInterval {
        .init(storedValue: refreshSeconds)
    }

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .monitor)
            ScrollView {
                VStack(spacing: 22) {
                    HStack {
                        Picker("تحديث القراءات", selection: Binding(
                            get: { refreshInterval },
                            set: { refreshSeconds = $0.rawValue }
                        )) {
                            ForEach(SystemMonitor.RefreshInterval.allCases, id: \.self) { interval in
                                Text(interval.title).tag(interval)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 380)
                        Spacer(minLength: 0)
                    }
                    PerformanceCaptureView(capture: model.performance)
                    RunawayProcessView(monitor: model.watcher.runaway)
                    MonitorUsageRings(monitor: monitor)
                    ProcessControlView(monitor: monitor)
                }
                .padding(24)
            }
            .modifier(MonitorScrollUpdates(monitor: monitor))
        }
        .onAppear { monitor.start(interval: refreshInterval) }
        .onChange(of: refreshInterval) { _, interval in monitor.setRefreshInterval(interval) }
        .onDisappear { monitor.stop() }
    }
}

/// Only the live cards observe readings; the surrounding scroll layout stays stable.
private struct MonitorUsageRings: View {
    @ObservedObject var monitor: SystemMonitor
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(monitor.usageUpdatedAt.map {
                "آخر قراءة لاستهلاك الجهاز: " + $0.formatted(date: .omitted, time: .standard)
            } ?? "لسه مفيش قراءة كاملة لاستهلاك الجهاز.")
                .font(.caption).foregroundStyle(.secondary)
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
        }
    }
}

private struct MonitorScrollUpdates: ViewModifier {
    let monitor: SystemMonitor
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.onScrollPhaseChange { _, phase in monitor.setScrolling(phase != .idle) }
        } else { content }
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
                    // Live samples update directly; no repeated 0.6-second render animation.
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
        .glass(radius: 16)
    }
}
