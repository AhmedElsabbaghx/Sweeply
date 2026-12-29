// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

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
    @AppStorage("uninstallerOrder.v1") private var order = AppOrder.name
    @State private var unusedOnly = false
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
            notes.append(AppLanguage.text("بعض البواقي مش متاحة للنقل لأن ملكيتها ما اتأكدتش.", "Some leftovers cannot be moved because their ownership was not verified."))
        } else if report.value.ownershipCoverage == .limited {
            notes.append(AppLanguage.text("مراجعة الملكية محدودة. راجع الأدلة قبل اختيار أي بواقي.", "Ownership review is limited. Check the evidence before selecting leftovers."))
        }
        if !report.value.servicesComplete {
            notes.append(AppLanguage.text("مراجعة الخدمات المرتبطة بالتطبيق مش كاملة. راجع تنبيهات الإزالة قبل النقل.", "Review of associated services is incomplete. Check removal warnings before moving files."))
        }
        return notes
    }

    private var leftoversLocked: Bool { loadingLeftovers || loading || leftoverJob.report?.outcome == .cancelled || leftoverJob.scopeChanged }

    private var selectedItems: [CleanItem] {
        leftovers.filter { selected.contains($0.id) }
    }

    private var serviceRemovalBlock: String? {
        guard removalPlan.servicesComplete else {
            return AppLanguage.text("حصر الخدمات ناقص؛ النقل متوقف. راجع تفاصيل الفحص وافحص التطبيق تاني.", "Service inventory incomplete. Moving is blocked. Review scan details and scan the app again.")
        }
        if let service = selectedItems.lazy.flatMap({ $0.uninstallProof?.services ?? [] }).first(where: { !$0.canStop }) {
            return AppLanguage.text("النقل متوقف لحماية الخدمة ", "Moving is blocked to protect service ") + service.label + ": " + (service.refusal ?? AppLanguage.text("الإيقاف غير متاح.", "Stopping is unavailable."))
        }
        return nil
    }

    @ViewBuilder private var coverageNote: some View {
        if let coverage = removalPlan.ownershipCoverage, !leftoversLocked {
            if let block = serviceRemovalBlock {
                Label(block, systemImage: "lock").foregroundStyle(Theme.warningText)
            }
            if coverage == .leftoversWithheld {
                Label(AppLanguage.text("حصر مالكي البيانات ناقص؛ البواقي محمية ومش متاحة للنقل. راجع تفاصيل الفحص.", "Data-owner inventory is incomplete. Leftovers are protected and cannot be moved. Review scan details."), systemImage: "shield")
                    .foregroundStyle(Theme.warningText)
            } else if serviceRemovalBlock == nil,
                      coverage == .limited || appJob.report?.outcome == .partial || leftoverJob.report?.outcome == .partial {
                Label(AppLanguage.text("الفحص ما غطّاش كل الأماكن. العناصر المتاحة تقدر تراجعها؛ برنامج Sweeply هيعيد التحقق منها قبل النقل.", "The scan did not cover every location. Review the available items. Sweeply revalidates them before moving."), systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var filtered: [AppInfo] {
        order.sorted(apps.filter { (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) && (!unusedOnly || $0.isUnused()) })
    }

    enum AppOrder: String, CaseIterable {
        case name, size, lastUsed
        var title: String {
            switch self {
            case .name: AppLanguage.text("بالاسم", "By name")
            case .size: AppLanguage.text("بالحجم", "By size")
            case .lastUsed: AppLanguage.text("بآخر استخدام", "By last use")
            }
        }
        /// The list arrives sorted by name, so ties keep that order. Apps with no usage record go last.
        func sorted(_ apps: [AppInfo]) -> [AppInfo] {
            switch self {
            case .name: apps
            case .size: apps.sorted { $0.size > $1.size }
            case .lastUsed: apps.sorted { ($0.lastUsed ?? .distantFuture) < ($1.lastUsed ?? .distantFuture) }
            }
        }
    }

    private var listControls: some View {
        HStack(spacing: 8) {
            Picker(AppLanguage.text("الترتيب", "Sort"), selection: $order) {
                ForEach(AppOrder.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden().fixedSize()
            Spacer(minLength: 0)
            Toggle(AppLanguage.text("مش مستخدمة من 6 شهور", "Unused 6+ months"), isOn: $unusedOnly).toggleStyle(.checkbox).font(.callout).fixedSize()
        }
        .padding(.horizontal, 10).padding(.bottom, 8)
    }

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .uninstaller) {
                Button { Task { await load() } } label: { Label(AppLanguage.text("تحديث", "Refresh"), systemImage: "arrow.clockwise") }.disabled(loading || transfer.isRunning)
            }
            if transfer.isRunning {
                Label(AppLanguage.text("إزالة تطبيق شغّالة. استنى النتيجة قبل ما تختار تطبيق تاني.", "An app removal is in progress. Wait for the result before choosing another app."), systemImage: "clock")
                    .font(.callout).foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 20).padding(.bottom, 8)
            }
            ScanExclusionsView().disabled(transfer.isRunning)
            ScanStatusView(scan: appJob, scope: AppLanguage.text("قايمة التطبيقات", "App list"), compact: chosen != nil && !loading)
                .disabled(transfer.isRunning)
            // Two expanded status cards can leave no usable review row at minimum height.
            // Keep the outcome, scope warning and issue details visible without repeating the explanation.
            ScanStatusView(scan: leftoverJob, scope: AppLanguage.text("ملفات التطبيق", "App files"), compact: chosen != nil && !loadingLeftovers,
                           coverageNotes: leftoverCoverageNotes)
                .disabled(transfer.isRunning)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    TextField(AppLanguage.text("دوّر على تطبيق", "Search apps"), text: $search)
                        .textFieldStyle(.roundedBorder)
                        .padding(10)
                    listControls
                    if loading {
                        ScanningView(text: AppLanguage.text("بجمع التطبيقات…", "Finding apps…"))
                    } else {
                        List(filtered, selection: Binding(get: { chosen?.id }, set: { id in
                            guard !transfer.isRunning else { return }
                            pick(apps.first { $0.id == id })
                        })) { app in
                            HStack(spacing: 10) {
                                Image(nsImage: app.icon).resizable().frame(width: 28, height: 28).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(app.name).lineLimit(1).truncationMode(.middle).help(app.name).ownDirection(app.name)
                                    Text(app.version).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 1) {
                                    Text(app.size.bytes).font(.caption).monospacedDigit()
                                    if let used = app.lastUsed {
                                        Text(used, format: .dateTime.day().month().year().locale(AppLanguage.locale)).font(.caption2)
                                            .foregroundStyle(app.isUnused() ? Theme.warningText : Theme.secondaryText)
                                            .help(AppLanguage.text("آخر استخدام", "Last used"))
                                    }
                                }
                                .foregroundStyle(.secondary)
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
                        Text(app.name).font(.title2.bold()).ownDirection(app.name)
                        Text(app.bundleID).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        if app.isRunning {
                            Label(AppLanguage.text("التطبيق شغال — اقفله الأول", "App is running — quit it first"), systemImage: "exclamationmark.triangle.fill")
                                .font(.caption).foregroundStyle(Theme.warningText)
                        }
                    }
                    Spacer()
                }
                .padding(18)
                Text(AppLanguage.text("المكتشف مش معناه إنه محدد للإزالة. راجع الملفات والخدمات قبل الاختيار؛ مفيش اختيار تلقائي، ومفيش حذف نهائي.", "Detected does not mean selected for removal. Review files and services before selecting. Nothing is selected automatically or permanently deleted."))
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.bottom, 12)
                if loadingLeftovers {
                    ScanningView(text: AppLanguage.text("بدوّر على بواقي التطبيق…", "Finding associated files…"))
                } else {
                    removalNotes
                    ItemChecklist(items: leftovers, selected: $selected, selectionEnabled: !leftoversLocked && !transfer.isRunning)
                }
            }
        } else {
            EmptyStateView(symbol: "app.dashed", title: AppLanguage.text("اختار تطبيق", "Choose an app"),
                           message: AppLanguage.text("هنعرض التطبيق والملفات اللي قدرنا نربطها بيه للمراجعة. الملفات المشتركة أو غير المؤكدة مش بنقترح إزالتها. تطبيقات آبل مش بتظهر هنا.", "Review the app and files with verified associations. Shared and unverified files are preserved. Apple apps are excluded."))
        }
    }

    private var removalNotes: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(AppLanguage.text("مكتشف: \(AppLanguage.items(leftovers.count + removalPlan.observations.count)) • محدد: \(selected.count) • خدمات مرتبطة: \(removalPlan.services.count)", "Detected: \(AppLanguage.items(leftovers.count + removalPlan.observations.count)) • Selected: \(selected.count) • Associated services: \(removalPlan.services.count)"))
                .font(.caption).monospacedDigit()
            coverageNote.font(.caption)
            DisclosureGroup(AppLanguage.text("الملفات المحفوظة والخدمات وحدود الفحص", "Preserved files, services, and scan limits")) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(removalPlan.services, id: \.plist) { service in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(service.label).font(.headline)
                                Text(service.evidence)
                                Text(service.canStop ? (service.requiresAdministrator ? AppLanguage.text("محتاج تفويض مؤقت من نافذة النظام. هنوقفه ونتحقق قبل النقل؛ استرجاع ملفه محتاج التطبيق الأصلي الأول.", "Temporary authorization is required through macOS. The service is stopped and verified before moving. Restoring its file requires the original app first.") : AppLanguage.text("هيتوقف ويتلغى تسجيله قبل نقل أي ملف مرتبط. استرجاع الملف مش بيعيد تشغيل الخدمة تلقائيًا.", "The service will be stopped and unregistered before any associated file moves. Restoring the file does not restart the service.")) : service.refusal ?? AppLanguage.text("الإيقاف غير متاح", "Stop unavailable"))
                                    .foregroundStyle(service.canStop ? Theme.secondaryText : Theme.warningText)
                                Text(service.program.path).environment(\.layoutDirection, .leftToRight).textSelection(.enabled)
                            }
                        }
                        ForEach(removalPlan.observations) { item in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.url.lastPathComponent).font(.headline).ownDirection(item.url.lastPathComponent)
                                Text(item.url.path).environment(\.layoutDirection, .leftToRight).textSelection(.enabled)
                                Text(item.size.map { AppLanguage.text("الحجم المقاس: ", "Measured size: ") + $0.bytes } ?? AppLanguage.text("الحجم غير مقاس", "Size not measured"))
                                Text(item.evidence)
                                Text(AppLanguage.text("محفوظ: ", "Preserved: ") + item.refusal).foregroundStyle(Theme.warningText)
                            }
                        }
                        Text(AppLanguage.text("التغطية محدودة بالمسارات المقروءة. بيانات الدعم والمشاريع والحاويات المشتركة محفوظة. الاستثناء لخدمات نظام الطرف الثالث المثبتة فقط. خدمات كل المستخدمين والتسجيلات المدمجة غير المدعومة محفوظة؛ مش بنعرضها كإزالة مكتملة.", "Coverage is limited to readable paths. Support data, projects, and shared containers are preserved. Only verified third-party system services qualify for the exception. All-user services and unsupported embedded registrations remain preserved and are not reported as fully removed."))
                    }
                    .font(.caption).frame(maxWidth: .infinity, alignment: .leading).padding(6)
                }.frame(height: 160)
            }.font(.caption)
            Button { showHostsComparison = true } label: {
                Label(AppLanguage.text("راجع تغييرات الاتصال", "Review connectivity changes"), systemImage: "network")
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
                                      return AppLanguage.text("النتيجة اتغيّرت. افحص التطبيق تاني قبل التنفيذ.", "Results changed. Scan the app again before execution.")
                                  }
                                  if let block = serviceRemovalBlock { return block }
                                  return app.isRunning ? AppLanguage.text("تطبيق \(app.name) شغال دلوقتي. اقفله وبعدين جرّب تاني.", "\(app.name) is running. Quit it and try again.") : nil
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
                Button { settingsFailed = !LoginItemsService.openSystemSettings() } label: { Label(AppLanguage.text("افتح إعدادات Login Items", "Login Items in Settings"), systemImage: "gearshape") }
                Button { reload() } label: { Label(AppLanguage.text("تحديث", "Refresh"), systemImage: "arrow.clockwise") }.disabled(scanJob.isRunning)
            }
            ScanExclusionsView()
            ScanStatusView(scan: scanJob, coverageNotes: [
                report?.launchdStateKnown == false ? AppLanguage.text("حالة بعض خدمات بدء التشغيل مش مؤكدة لأن قراءة سجل النظام تعذّرت.", "Some startup-service states are uncertain because the system registry could not be read.") : nil,
                report?.limitReached == true ? AppLanguage.text("عدد ملفات بدء التشغيل عدى حد القراءة. بعض الملفات مش داخلة في النتيجة.", "Startup files exceeded the reading limit. Some files are excluded from results.") : nil
            ].compactMap { $0 })
            notes
            if scanJob.isRunning {
                ScanningView(text: AppLanguage.text("براجع ملفات بدء التشغيل…", "Reviewing startup files…"))
            } else if items.isEmpty && problems.isEmpty {
                EmptyStateView(symbol: "power", title: AppLanguage.text("مفيش نتائج معروضة", "No results displayed"), message: AppLanguage.text("النتيجة تخص ملفات الخدمات في المسارات المحددة؛ راجع حالة الفحص ومشاكل القراءة فوق.", "Results cover service files within the selected paths. Review scan state and reading issues above."))
            } else {
                List(selection: $focusedID) {
                    section(.user, note: AppLanguage.text("تقدر تراجع وتشيل بتاعتك. هنحاول نوقفها وننقل ملفها للسلة، وخدمات Apple للعرض بس.", "Review and remove your own items. Sweeply attempts to stop them and move their files to Trash. Apple services are read-only."))
                    section(.allUsers, note: AppLanguage.text("للعرض بس — بتاعة النظام كله ومحتاجة صلاحيات admin.", "Read-only — applies to all users and requires administrator authorization."))
                    section(.daemon, note: AppLanguage.text("للعرض بس — خدمات بتشتغل قبل تسجيل الدخول.", "Read-only — services that start before login."))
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
            Label(AppLanguage.text("بنعرض ملفات launchd بس. التطبيقات اللي بتتسجل بنفسها بتظهر في إعدادات النظام، ومن هناك بتتحكم فيها.", "Only launchd files are shown. Apps that register themselves are managed through System Settings."), systemImage: "info.circle")
                .foregroundStyle(.secondary)
            if report?.launchdStateKnown == false {
                Label(AppLanguage.text("مقدرناش نقرا سجل launchd، فحالة الإيقاف من الملف نفسه وممكن تكون مختلفة.", "Could not read the launchd registry. Disabled state comes from the file and may differ from the live state."), systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warningText)
            }
            if report?.limitReached == true {
                Label(AppLanguage.text("الفولدر فيه ملفات أكتر من الحد، فبنعرض أول \(LoginItemsService.maxFilesPerFolder) بس.", "The folder exceeds the file limit. Showing the first \(LoginItemsService.maxFilesPerFolder) files only."), systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warningText)
            }
            if settingsFailed {
                Label(AppLanguage.text("مقدرناش نفتح الإعدادات؛ افتح System Settings ثم General ثم Login Items يدويًا.", "Could not open settings. Open System Settings, General, then Login Items manually."), systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warningText)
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
                                .accessibilityLabel(AppLanguage.text("ضيف \(item.label) لمراجعة النقل للسلة", "Add \(item.label) to Trash review"))
                        } else {
                            Image(systemName: "lock.fill").foregroundStyle(.tertiary).frame(width: 14)
                                .help(item.blockReason ?? AppLanguage.text("للعرض بس", "Read-only"))
                                .accessibilityLabel(item.blockReason ?? AppLanguage.text("للعرض بس", "Read-only"))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.label).lineLimit(1).truncationMode(.middle).help(item.label).ownDirection(item.label)
                            Text(origin(item)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            if !item.startsNothing {
                                Text(item.program).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                    .help(item.program).environment(\.layoutDirection, .leftToRight)
                            }
                        }
                        Spacer()
                        if item.programState == .missing { badge(AppLanguage.text("البرنامج مش موجود", "Executable missing"), Theme.warningText) }
                        if item.disabled { badge(item.disabledByLaunchd == true ? AppLanguage.text("متوقف من launchd", "Disabled in launchd") : AppLanguage.text("متوقف", "Disabled"), .gray) }
                        else if item.disabledByLaunchd == false { badge(AppLanguage.text("مفعّل", "Enabled"), Theme.accent) }
                        if item.runAtLoad { badge(AppLanguage.text("بيشتغل مع الدخول", "Starts at login"), Pane.login.tint) }
                        if item.keepAlive { badge(AppLanguage.text("بيفضل شغال", "Keeps running"), Pane.login.tint) }
                        ForEach(item.triggers, id: \.self) { badge($0, .gray) }
                        Button { NSWorkspace.shared.activateFileViewerSelecting([item.item.url]) } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(AppLanguage.text("اعرض ملف \(item.label) في Finder", "Show \(item.label) file in Finder"))
                    }
                    .padding(.vertical, 5)
                    .tag(item.id)
                    .glassRowBackground(selected: selected.contains(item.id) || focusedID == item.id)
                }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(AppLanguage.localized(scope.rawValue)).font(.headline)
                    Text(AppLanguage.localized(note)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private static let fanHelper = "/Library/PrivilegedHelperTools/app.sweeply.fanhelper"

    private func origin(_ item: LaunchItem) -> String {
        if item.startsNothing { return AppLanguage.text("ملف فاضي، مش بيشغّل أي برنامج", "Empty file. It starts no program") }
        // Sweeply has no paid Apple certificate, so its own two services would read "unknown developer".
        if item.program == Self.fanHelper || item.program.hasPrefix(Bundle.main.bundlePath + "/") { return AppLanguage.text("خدمة Sweeply نفسه", "Sweeply's own service") }
        let owner = item.owner.map { AppLanguage.text("من \(AppLanguage.isolated($0))", "From \($0)") }
        let parts = [owner, item.signer?.title].compactMap { $0 }
        return parts.isEmpty ? AppLanguage.text("المصدر مش محدد", "Source unspecified") : parts.joined(separator: " · ")
    }

    @ViewBuilder private var problemSection: some View {
        if !problems.isEmpty {
            Section {
                ForEach(problems) { problem in
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).frame(width: 14).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(problem.url.lastPathComponent).lineLimit(1).truncationMode(.middle).help(problem.url.path).ownDirection(problem.url.lastPathComponent)
                            Text(AppLanguage.localized(problem.scope.rawValue) + " — " + AppLanguage.localized(problem.reason)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Button { NSWorkspace.shared.activateFileViewerSelecting([problem.url]) } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(AppLanguage.text("اعرض \(problem.url.lastPathComponent) في Finder", "Show \(problem.url.lastPathComponent) in Finder"))
                    }
                    .accessibilityElement(children: .combine)
                    .selectionDisabled()
                    .glassRowBackground()
                }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(AppLanguage.text("ملفات مقدرناش نفهمها", "Unrecognized files")).font(.headline)
                    Text(AppLanguage.text("حالتها مش معروفة ومفيش إجراء ليها هنا.", "Their state is unknown and no action is available here.")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        // Text stays at readable contrast on the pale fill in both appearances; the color only tints the fill.
        Text(AppLanguage.localized(text)).font(.caption2.bold()).lineLimit(1)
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
                        Picker(AppLanguage.text("تحديث القراءات", "Refresh readings"), selection: Binding(
                            get: { refreshInterval },
                            set: { refreshSeconds = $0.rawValue }
                        )) {
                            ForEach(SystemMonitor.RefreshInterval.allCases, id: \.self) { interval in
                                Text(AppLanguage.localized(interval.title)).tag(interval)
                            }
                        }
                        .pickerStyle(.segmented)
                        .fixedSize()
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
        // Hiding the app or covering its window keeps this page alive but pauses its readings.
        .onWindowVisibilityChange { visible in
            guard visible else { return monitor.stop() }
            monitor.start(interval: refreshInterval)
            Task {
                try? await Task.sleep(for: .seconds(1))
                monitor.refreshNow()
            }
        }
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
                AppLanguage.text("آخر قراءة لاستهلاك الجهاز: ", "Last device reading: ") + $0.formatted(.dateTime.hour().minute().second().locale(AppLanguage.locale))
            } ?? AppLanguage.text("لسه مفيش قراءة كاملة لاستهلاك الجهاز.", "No complete device reading yet."))
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 18) {
                UsageRing(value: monitor.usageUpdatedAt == nil ? nil : monitor.cpu, title: AppLanguage.text("المعالج (CPU)", "Processor (CPU)"),
                          detail: AppLanguage.text(AppLanguage.counted(ProcessInfo.processInfo.activeProcessorCount, one: "نواة واحدة", two: "نواتين", few: "أنوية", many: "نواة"), AppLanguage.plural(ProcessInfo.processInfo.activeProcessorCount, "core", "cores")), tint: Pane.monitor.tint)
                UsageRing(value: monitor.memoryTotal > 0 && monitor.memoryUsed > 0 ? Double(monitor.memoryUsed) / Double(monitor.memoryTotal) : nil,
                          title: AppLanguage.text("الذاكرة (RAM)", "Memory (RAM)"),
                          detail: monitor.memoryUsed == 0 ? "…" : AppLanguage.text("\(monitor.memoryUsed.bytes) من \(monitor.memoryTotal.bytes)", "\(monitor.memoryUsed.bytes) of \(monitor.memoryTotal.bytes)"), tint: Pane.duplicates.tint)
                UsageRing(value: monitor.diskTotal > 0 ? Double(monitor.diskTotal - monitor.diskFree) / Double(monitor.diskTotal) : nil,
                          title: AppLanguage.text("الديسك", "Disk"),
                          detail: monitor.diskTotal == 0 ? "…" : AppLanguage.text("\(monitor.diskFree.bytes) فاضي من \(monitor.diskTotal.bytes)", "\(monitor.diskFree.bytes) free of \(monitor.diskTotal.bytes)"), tint: Pane.large.tint)
            }
            NetworkRow(speed: monitor.network)
                .padding(.horizontal, 18).padding(.vertical, 13)
                .glass(radius: 18)
        }
    }
}

/// Download and upload right now, for the monitor screen and the menu bar panel.
struct NetworkRow: View {
    let speed: NetworkSpeed?
    /// The menu bar panel is narrow, so the label gets one word there and never wraps.
    var compact = false

    var body: some View {
        HStack(spacing: compact ? 8 : 14) {
            Label(compact ? AppLanguage.text("النت", "Network") : AppLanguage.text("سرعة النت", "Network speed"), systemImage: "network")
                .foregroundStyle(Theme.secondaryText).lineLimit(1).fixedSize()
            Spacer(minLength: 0)
            reading("arrow.down", AppLanguage.text("تحميل", "Download"), speed?.download)
            reading("arrow.up", AppLanguage.text("رفع", "Upload"), speed?.upload)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    private func reading(_ symbol: String, _ name: String, _ value: Double?) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.caption.weight(.semibold)).foregroundStyle(Theme.accent).accessibilityLabel(name)
            // A fixed width keeps the row still while the numbers change.
            Text(value.map(NetworkSpeed.text) ?? "…").monospacedDigit().lineLimit(1).minimumScaleFactor(0.8).frame(width: 82, alignment: .leading)
        }
        .help(name)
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
    /// Nil until the first complete reading, because zero would be a claim.
    let value: Double?
    let title: String
    let detail: String
    let tint: Color

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().stroke(tint.opacity(0.15), lineWidth: 14)
                Circle()
                    .trim(from: 0, to: min(max(value ?? 0, 0), 1))
                    .stroke(LinearGradient(colors: [tint.opacity(0.6), tint], startPoint: .top, endPoint: .bottom),
                            style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    // Live samples update directly; no repeated 0.6-second render animation.
                Text(value.map { "\(Int(($0 * 100).rounded()))%" } ?? "…")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
            .frame(width: 130, height: 130)
            .environment(\.layoutDirection, .leftToRight)
            Text(AppLanguage.localized(title)).font(.headline)
            Text(AppLanguage.localized(detail)).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .glass(radius: 16)
    }
}
