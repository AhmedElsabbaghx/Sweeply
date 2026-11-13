import SwiftUI
import AppKit

struct AdvisorView: View {
    @EnvironmentObject var model: AppModel
    @State private var evidenceDate = Date()
    private var query: String { model.advisorQuery }
    private var goal: DiagnosisGoal { model.advisorGoal }
    @State private var disk = DiskInfo.current()

    private var plan: DiagnosticPlan {
        let state: DiagnosticEvidence.ScanState
        switch model.junkScan.isRestored || model.junkScan.scopeChanged ? nil : model.junkScan.report?.outcome {
        case .completed: state = .completed
        case .partial: state = .partial
        case .cancelled: state = .cancelled
        case nil: state = .notScanned
        }
        return DiagnosisEngine.plan(goal: goal, evidence: .init(diskTotal: disk.total, diskFree: disk.free,
            cleanupState: state, cleanupBytes: model.junkTotal, scannedAt: model.junkScan.report?.finishedAt,
            performance: model.performance.report), now: evidenceDate)
    }

    private var shown: AdvisorPresentation {
        AdvisorPresentation(plan: plan, scanNotCounted: model.junkScan.report != nil && (model.junkScan.isRestored || model.junkScan.scopeChanged))
    }

    var body: some View {
        let shown = shown
        return VStack(spacing: 0) {
            PaneHeader(pane: .advisor)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    goalSection
                    evidenceSection(shown)
                    nextSection(shown)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
        .onReceive(model.performance.$report) { _ in evidenceDate = Date() }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { evidenceDate = $0 }
    }

    private var goalSection: some View {
        AdvisorCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("إيه اللي عايز تحسّنه؟").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                HStack(spacing: 12) {
                    TextField("مثال: المساحة بتخلص، أو الماك بطيء", text: $model.advisorQuery)
                        .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                        .environment(\.layoutDirection, .leftToRight).onSubmit { analyze() }
                        .accessibilityLabel("اوصف المشكلة")
                    Button("حلّل المشكلة") { analyze() }.buttonStyle(BrandButtonStyle())
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(DiagnosisGoal.allCases.filter { $0 != .unsupported }) { option in
                        Button {
                            model.advisorGoal = option
                            model.advisorQuery = option.title
                            disk = DiskInfo.current()
                        } label: {
                            Label(option.title, systemImage: goal == option ? "checkmark.circle.fill" : "circle")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(GlassButtonStyle(selected: goal == option))
                        .accessibilityAddTraits(goal == option ? .isSelected : [])
                    }
                }
                Text("مساعد محلي بقواعد ومؤشرات واضحة. سؤالك وأسماء ملفاتك مش بتترفع لخادم، ومفيش حذف تلقائي.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func evidenceSection(_ shown: AdvisorPresentation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            AdvisorSectionTitle(title: "الأدلة", detail: shown.evidenceTitle,
                                symbol: shown.evidenceLevel == .available ? "doc.text.magnifyingglass" : "exclamationmark.triangle",
                                warns: shown.evidenceLevel != .available)
            // Sits with the evidence because the scan is evidence; its own margins are cancelled to align the cards.
            ScanStatusView(scan: model.junkScan).padding(.horizontal, -20).padding(.vertical, -12)
            HStack(alignment: .top, spacing: 12) {
                AdvisorCard { evidenceColumn("اللي عندنا عليه بيانات", shown.facts, empty: "مفيش بيانات مقروءة دلوقتي.", symbol: "checkmark.circle", tint: Theme.accent) }
                AdvisorCard { evidenceColumn("اللي لسه محتاج تحقق", shown.limitations, empty: "مفيش حدود مسجلة للبيانات المعروضة.", symbol: "questionmark.circle", tint: Theme.warningText) }
            }
        }
    }

    private func evidenceColumn(_ title: String, _ lines: [String], empty: String, symbol: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            if lines.isEmpty {
                Text(empty).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
                    Text(line).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func nextSection(_ shown: AdvisorPresentation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            AdvisorSectionTitle(title: "الخطوة الجاية", detail: shown.planTitle, symbol: "arrow.forward.circle", warns: false)
            if let step = shown.nextStep {
                AdvisorCard(raised: true) {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(step.action.title).font(.headline)
                            Text(step.reason).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 12)
                        Button(AdvisorPresentation.actionTitle(step.action)) { open(step.action) }
                            .buttonStyle(BrandButtonStyle())
                            .disabled(step.action == .cleanup && model.isScanningJunk)
                            .accessibilityLabel(step.action.title)
                    }
                }
            }
            if goal == .slowdown || goal == .general {
                PerformanceCaptureView(capture: model.performance)
            }
            if !shown.laterSteps.isEmpty {
                Text("بعد كده").font(.headline).padding(.top, 4).accessibilityAddTraits(.isHeader)
                ForEach(Array(shown.laterSteps.enumerated()), id: \.element.id) { index, step in
                    laterStep(step, number: index + 2)
                }
            }
            Text(AdvisorPresentation.caution).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func laterStep(_ step: DiagnosticStep, number: Int) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)").font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 24, height: 24).background(.quaternary, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(step.action.title).font(.body.weight(.semibold))
                Text(step.reason).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button(AdvisorPresentation.actionTitle(step.action)) { open(step.action) }
                .disabled(step.action == .cleanup && model.isScanningJunk)
                .accessibilityLabel(step.action.title)
        }
        .padding(.vertical, 8)
    }

    private func analyze() {
        model.advisorGoal = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .general : DiagnosisEngine.inferGoal(query)
        disk = DiskInfo.current()
    }
    private func open(_ action: DiagnosticAction) {
        switch action {
        case .cleanup: Task { await model.scanJunk(); disk = DiskInfo.current() }
        case .largeFiles: model.pane = .large
        case .folderSizes: model.pane = .spaceLens
        case .monitor: model.pane = .monitor
        case .startup: model.pane = .login
        case .applications: model.pane = .uninstaller
        case .duplicates: model.pane = .duplicates
        case .history: model.pane = .history
        }
    }
}

private struct AdvisorCard<Content: View>: View {
    var raised = false
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass(radius: 20, tint: raised ? Theme.accent : nil)
    }
}

private struct AdvisorSectionTitle: View {
    let title: String
    let detail: String
    let symbol: String
    let warns: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Label(detail, systemImage: symbol).font(.callout)
                .foregroundStyle(warns ? Theme.warningText : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct CleanupHistoryView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var trashPresence: [UUID: JournalTrashPresence] = [:]
    @State private var sessions: [CleanupSessionSummary] = []
    @State private var expandedSessions = Set<UUID>()
    @State private var loadedSessions = false
    @StateObject private var sessionRestore = SessionRestoreController()
    @State private var restoreReview: SessionRestorePlan?
    @State private var acceptedRestoreReview: SessionRestorePlan?
    @State private var selectedSessionID: UUID?
    @State private var preparingSession = false
    @State private var historyVisible = false
    @State private var adminRestoreID: UUID?
    @State private var recoveryFolder: URL?
    @State private var prepareRecoveryID: UUID?
    @State private var selectedEntryID: UUID?
    @State private var serviceRecoveryMessage: String?
    @State private var serviceRecoveryReady = false
    @State private var recoveryCheckID = UUID()
    @State private var processRecords: [ProcessActionRecord] = []
    @State private var listing = JournalListing(entries: [], unreadableCount: 0)
    @State private var loading = false
    @State private var restoring = false
    @State private var loadError: String?
    @State private var message: String?

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .history) {
                Button(expandedSessions.isEmpty ? "افتح التفاصيل" : "اقفل التفاصيل") {
                    if expandedSessions.isEmpty { expandedSessions = Set(sessions.map(\.id)) }
                    else { expandedSessions.removeAll() }
                }.disabled(loading || restoring || sessionRestore.running || sessions.isEmpty)
                Button { Task { await reload() } } label: { Label("تحديث", systemImage: "arrow.clockwise") }
                    .disabled(loading || restoring || sessionRestore.running)
            }
            Text("ده تاريخ عمليات سويبلي، مش محتويات السلة الحالية. خروج ملف من السلة مش بيمسح واقعة نقله من السجل. افتح «سلة المهملات» للمحتويات الحالية. تعارض أسماء الملفات العادية بيحافظ على النسختين؛ ملفات الخدمات لازم ترجع لاسمها الأصلي من غير استبدال.")
                .font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 14)
                .layoutPriority(1)
            if !sessions.isEmpty {
                HStack {
                    Picker("جلسة الاسترجاع", selection: $selectedSessionID) {
                        Text("اختار عملية من السجل").tag(nil as UUID?)
                        ForEach(sessions) { session in
                            Text(session.date.formatted(date: .abbreviated, time: .shortened) + " — " + (session.entries.first?.originalURL.lastPathComponent ?? "عملية تنظيف"))
                                .tag(Optional(session.id))
                        }
                    }.frame(maxWidth: 460)
                    Button(preparingSession ? "بجهّز المراجعة…" : "راجع استرجاع الجلسة") { prepareSessionRestore() }
                        .disabled(selectedSessionID == nil || preparingSession || restoring || sessionRestore.running || loading)
                }.padding(.horizontal, 20).padding(.bottom, 10)
            }
            SessionRestoreActivityView(controller: sessionRestore).padding(.horizontal, 20)
            if let entry = listing.entries.first(where: { $0.id == selectedEntryID }),
               entry.canRestore, !entry.isSystemServiceMove {
                HStack {
                    Text(entry.originalURL.lastPathComponent).font(.callout).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Button("استرجع المحدد بدون استبدال") { Task { await restore(entry.id) } }
                }
                .disabled(loading || restoring || sessionRestore.running || trashPresence[entry.id]?.blocksDirectRestore == true)
                .padding(.horizontal, 20).padding(.bottom, 10)
            }
            if let entry = listing.entries.first(where: { $0.id == selectedEntryID }),
               entry.canRestore, entry.isSystemServiceMove, entry.serviceContentDigest != nil {
                VStack(alignment: .leading, spacing: 8) {
                    Text(entry.originalURL.lastPathComponent)
                        .font(.caption).lineLimit(1).truncationMode(.middle)
                        .environment(\.layoutDirection, .leftToRight)
                    if let serviceRecoveryMessage {
                        Text(serviceRecoveryMessage).font(.callout)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack { serviceRecoveryActions(entry) }
                        VStack(alignment: .leading) { serviceRecoveryActions(entry) }
                    }
                }
                .disabled(restoring || loading || sessionRestore.running)
                .padding(.horizontal, 20).padding(.bottom, 10)
            }
            if !processRecords.isEmpty {
                ScrollView {
                    RunawayHistoryList(records: processRecords)
                        .padding(12)
                }
                .frame(maxHeight: 200)
                .padding(.horizontal, 20)
                Text("سجل الملفات والاسترجاع")
                    .font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
            }
            if listing.unreadableCount > 0 {
                Label("فيه \(listing.unreadableCount) سجل تعذرت قراءته؛ الملفات محفوظة من غير استبدال.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Theme.warningText).padding(.horizontal, 20).padding(.bottom, 10)
            }
            if loading { ScanningView(text: "بقرأ سجل العمليات…") }
            else if let loadError {
                EmptyStateView(symbol: "exclamationmark.triangle", title: "تعذرت قراءة سجل العمليات", message: loadError)
            } else if sessions.isEmpty {
                EmptyStateView(symbol: "clock.arrow.circlepath", title: listing.unreadableCount > 0 ? "مفيش سجلات قابلة للعرض حاليًا" : "لسه مفيش عمليات مسجلة",
                               message: "الفحص لوحده مش بينقل ملفات. لما تنفذ نقل للسلة بعد المراجعة هتظهر نتيجة كل عنصر هنا.")
            } else {
                List(selection: $selectedEntryID) {
                    ForEach(sessions) { session in
                        Button {
                            selectedSessionID = session.id
                            if expandedSessions.contains(session.id) { expandedSessions.remove(session.id) }
                            else { expandedSessions.insert(session.id) }
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: expandedSessions.contains(session.id) ? "chevron.down" : "chevron.left")
                                    .accessibilityHidden(true)
                                sessionHeader(session)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(expandedSessions.contains(session.id) ? "التفاصيل مفتوحة" : "التفاصيل مقفولة")
                        .accessibilityHint("اضغط لعرض أو إخفاء تفاصيل ملفات العملية")
                        .id(session.id)
                        if expandedSessions.contains(session.id) {
                            ForEach(session.entries) { entry in historyEntry(entry) }
                            ForEach(session.unjournaledItems) { item in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(item.url.lastPathComponent).font(.headline)
                                    Text(item.reason ?? "مفيش نتيجة مؤكدة مسجلة؛ راجع العنصر قبل أي محاولة تانية.").font(.callout)
                                    Text(item.url.path).font(.caption).foregroundStyle(.secondary)
                                        .environment(\.layoutDirection, .leftToRight).textSelection(.enabled)
                                        .lineLimit(2).truncationMode(.middle).help(item.url.path)
                                }.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 10).glassRowBackground()
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .disabled(sessionRestore.running)
            }
        }
        .sheet(item: $restoreReview, onDismiss: {
            guard let plan = acceptedRestoreReview else { return }
            acceptedRestoreReview = nil
            Task {
                guard historyVisible else { return }
                await sessionRestore.run(plan)
                await reload()
            }
        }) { plan in
            SessionRestoreReviewView(plan: plan) { acceptedRestoreReview = plan }
        }
        .onAppear { historyVisible = true }
        .onDisappear { historyVisible = false; sessionRestore.cancel() }
        .task { await reload() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && !loading && !restoring && !sessionRestore.running { Task { await reload() } }
        }
        .task(id: selectedEntryID) {
            if let selected = listing.entries.first(where: { $0.id == selectedEntryID }) { selectedSessionID = selected.batchID }
            await refreshServiceRecovery()
        }
        .alert("نتيجة العملية", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil; recoveryFolder = nil } })) {
            if let id = adminRestoreID {
                Button("استرجع بصلاحية المدير") { Task { await restore(id, asAdministrator: true) } }
            }
            if let id = prepareRecoveryID {
                Button("جهّز الاسترجاع بفايندر") {
                    Task { @MainActor in
                        await Task.yield()
                        prepareServiceRecovery(id)
                    }
                }
            }
            if let folder = recoveryFolder {
                Button("افتح مجلد الاسترجاع") { NSWorkspace.shared.open(folder) }
            }
            Button("تمام", role: .cancel) { adminRestoreID = nil; prepareRecoveryID = nil }
        } message: { Text(message ?? "") }
    }

    private func prepareSessionRestore() {
        guard let id = selectedSessionID, !preparingSession, !restoring, !sessionRestore.running else { return }
        preparingSession = true
        Task {
            defer { preparingSession = false }
            do {
                let plan = try await Task.detached {
                    SessionRestorePlan.make(batchID: id, listing: try OperationJournal.shared.listing())
                }.value
                if historyVisible { restoreReview = plan }
            } catch { message = "تعذر تجهيز مراجعة الاسترجاع: " + error.localizedDescription }
        }
    }

    private func sessionHeader(_ session: CleanupSessionSummary) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label(session.title, systemImage: session.needsReview ? "exclamationmark.triangle" : "tray.full")
                    .font(.headline)
                Spacer(minLength: 8)
                Text(session.date, format: .dateTime.year().month().day().hour().minute())
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(session.selectedCount.map { "المحدد للعملية: \($0) عنصر" } ?? "ملخص الاختيار والمتخطّي مش متاح؛ الأرقام تخص السجلات المقروءة بس")
                .font(.callout)
            Text("اتنقل وقت التنفيذ: \(session.count(.moved)) · فشل: \(session.count(.failed)) · محتاج صلاحية: \(session.record == nil ? "غير مسجل" : String(session.count(.needsAdministrator))) · غير محسوم: \(session.count(.uncertain) + session.count(.unresolved))")
                .font(.callout).monospacedDigit()
            if session.record != nil { Text("متخطّي: \(session.count(.skipped)) عنصر").font(.callout) }
            Text("حجم المنقول وقت المراجعة: " + session.movedBytes.bytes + " — ده مش قياس لمساحة فضيت على القرص.")
                .font(.caption).foregroundStyle(.secondary)
            if session.restoredCount > 0 { Text("اترجع من الملفات المسجلة: \(session.restoredCount)").font(.callout) }
            if session.serviceStoppedCount > 0 { Text("إيقاف خدمات مسجل: \(session.serviceStoppedCount). استرجاع الملف مش بيعيد تشغيل الخدمة.").font(.caption) }
            if session.record?.finished == false {
                Text("نهاية العملية مش مسجلة؛ ممكن تكون لسه شغالة أو اتقطعت. راجع تفاصيل الملفات ومكانها قبل إعادة المحاولة.")
                    .font(.caption).foregroundStyle(Theme.warningText)
            }
            if let warnings = session.record?.warnings, !warnings.isEmpty {
                ForEach(Array(warnings.prefix(6).enumerated()), id: \.offset) { _, warning in
                    Text(warning).font(.caption).foregroundStyle(Theme.warningText)
                }
            }
            Text("افتح تفاصيل العملية لنتيجة كل عنصر ومحاولاته ووجهته والاسترجاع المتاح.")
                .font(.caption).foregroundStyle(.secondary)
        }.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
    }

    private func historyEntry(_ entry: JournalEntry) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: entry.status == .restored ? "arrow.uturn.backward.circle.fill" : "clock.arrow.circlepath")
                .foregroundStyle(Theme.accent).font(.title2)
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.originalURL.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                    .help(entry.originalURL.lastPathComponent)
                Text((entry.isServiceAction ? "إيقاف خدمة — " : "") + entry.statusTitle).font(.callout)
                if let presence = trashPresence[entry.id] {
                    Text(presence.message).font(.caption).foregroundStyle(.secondary)
                }
                Text(entry.originalURL.path).font(.caption).foregroundStyle(.secondary)
                    .environment(\.layoutDirection, .leftToRight).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                    .help(entry.originalURL.path)
                if let text = entry.message { Text(text).font(.caption).foregroundStyle(.secondary) }
                recoveryPaths(entry)
                if entry.status == .restored, let restored = entry.restoredURL {
                    Button("اعرض العنصر المسترجع") { NSWorkspace.shared.activateFileViewerSelecting([restored]) }
                        .buttonStyle(.borderless)
                }
            }.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 6) {
                Text(entry.size.bytes).monospacedDigit()
                Text(entry.createdAt, format: .dateTime.year().month().day().hour().minute())
                    .font(.caption).foregroundStyle(.secondary)
                if entry.canRestore {
                    Button(restoring ? "جاري الاسترجاع…" : "استرجع بدون استبدال") {
                        Task { await restore(entry.id, asAdministrator: entry.isSystemServiceMove, serviceEntry: entry.isSystemServiceMove) }
                    }
                    .disabled(restoring || sessionRestore.running || (trashPresence[entry.id]?.blocksDirectRestore == true && !entry.isSystemServiceMove))
                    if entry.isSystemServiceMove {
                        Button("اعرض ملف الخدمة في فايندر") { revealService(entry) }
                            .buttonStyle(.borderless)
                            .disabled(restoring)
                    }
                }
            }.fixedSize(horizontal: true, vertical: false)
        }
        .padding(.vertical, 10)
        .glassRowBackground()
        .tag(entry.id)
        .accessibilityElement(children: .contain)
        .accessibilityActions {
            if entry.canRestore && !restoring && (entry.isSystemServiceMove || trashPresence[entry.id]?.blocksDirectRestore != true) {
                Button("استرجع بدون استبدال") {
                    Task { await restore(entry.id, asAdministrator: entry.isSystemServiceMove, serviceEntry: entry.isSystemServiceMove) }
                }
            }
            if entry.canRestore && entry.isSystemServiceMove && !restoring {
                Button("اعرض ملف الخدمة في فايندر") { revealService(entry) }
            }
        }
    }

    @ViewBuilder private func recoveryPaths(_ entry: JournalEntry) -> some View {
        if entry.status == .restoring {
            Text("النتيجة محتاجة مراجعة؛ مفيش إعادة محاولة تلقائية.").font(.caption).foregroundStyle(Theme.warningText)
            if let source = entry.restoreSourceURL {
                Text("المصدر قبل المحاولة").font(.caption)
                Text(source.path).font(.caption).environment(\.layoutDirection, .leftToRight).textSelection(.enabled)
            }
            if let destination = entry.restoreDestinationURL {
                Text("الوجهة المقصودة قبل المحاولة").font(.caption)
                Text(destination.path).font(.caption).environment(\.layoutDirection, .leftToRight).textSelection(.enabled)
            }
        } else if entry.canRestore, let prepared = entry.serviceRecoveryURL {
            Text("مسار الاسترجاع المجهّز؛ اضغط تحديث للتحقق من مكان الملف").font(.caption)
            Text(prepared.path).font(.caption).environment(\.layoutDirection, .leftToRight).textSelection(.enabled)
    }
    }

    private func prepareServiceRecovery(_ id: UUID) {
        guard !restoring else { return }
        prepareRecoveryID = nil
        restoring = true
        Task {
            defer { restoring = false }
            do {
                let recovery = try await Task.detached {
                    try OperationJournal.shared.prepareServiceRecovery(id)
                }.value
                recoveryFolder = recovery.folder
                NSWorkspace.shared.activateFileViewerSelecting([recovery.file])
                message = "فايندر هيحدد ملف الخدمة. انسخه، وافتح مجلد الاسترجاع، واستخدم ⌥⌘V لنقل الملف نفسه. بعد النقل اضغط «تحقق من نقل الملف» في سجل التنظيف، وبعدين «استرجع الملف المتحقق منه»."
            } catch { message = error.localizedDescription }
            await reload()
        }
    }

    @ViewBuilder private func serviceRecoveryActions(_ entry: JournalEntry) -> some View {
        if !serviceRecoveryReady {
            Button("جهّز الاسترجاع بفايندر") { prepareServiceRecovery(entry.id) }
        }
        if entry.serviceRecoveryURL != nil {
            Button("افتح مجلد الاسترجاع") {
                Task {
                    guard !restoring else { return }
                    restoring = true
                    defer { restoring = false }
                    do {
                        let folder = try await Task.detached {
                            let folder = SystemServiceCapability.recoveryFolder(home: FS.home, id: entry.id)
                            _ = try SystemServiceCapability.recoveryFolderSnapshot(folder, home: FS.home, uid: getuid())
                            return folder
                        }.value
                        NSWorkspace.shared.open(folder)
                    } catch { message = error.localizedDescription }
                }
            }
            Button("تحقق من نقل الملف") { Task { await reload() } }
        }
        Button(serviceRecoveryReady ? "استرجع الملف المتحقق منه" : "جرّب الاسترجاع المباشر") {
            Task { await restore(entry.id, asAdministrator: true, serviceEntry: true) }
        }
    }

    private func refreshServiceRecovery() async {
        let checkID = UUID()
        recoveryCheckID = checkID
        serviceRecoveryReady = false
        serviceRecoveryMessage = nil
        guard let id = selectedEntryID,
              let entry = listing.entries.first(where: { $0.id == id }),
              entry.canRestore, entry.isSystemServiceMove, entry.serviceContentDigest != nil else { return }
        let result = await Task.detached {
            Result { try OperationJournal.shared.hasPreparedServiceRecovery(id) }
        }.value
        guard !Task.isCancelled, recoveryCheckID == checkID, selectedEntryID == id,
              listing.entries.contains(where: { $0.id == id && $0.canRestore }) else { return }
        switch result {
        case .success(true):
            serviceRecoveryReady = true
            serviceRecoveryMessage = "نقل الملف لمجلد الاسترجاع اتأكد بهويته ومحتواه. استرجاعه محتاج تفويض المدير، والخدمة هتفضل متوقفة."
        case .success(false):
            serviceRecoveryMessage = entry.serviceRecoveryURL == nil
                ? "ابدأ بالاسترجاع المباشر. لو الماك منع قراءة السلة، جهّز النقل بفايندر ثم اضغط تحقق من نقل الملف."
                : "مجلد الاسترجاع مجهّز، لكن الملف الأصلي لسه مش متحقق منه جواه. انقل نفس الملف بفايندر ثم اضغط تحقق من نقل الملف."
        case .failure(let error):
            serviceRecoveryMessage = error.localizedDescription
        }
    }

    private func revealService(_ entry: JournalEntry) {
        guard let url = entry.verifiedServiceTrashURL(in: FS.home.appendingPathComponent(".Trash")) else {
            message = "مقدرناش نحدد نفس ملف الخدمة في السلة. ممكن يكون اتنقل أو اتغير."
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func reload() async {
        loading = true
        processRecords = await Task.detached { ProcessActionLog.shared.list() }.value
        do {
            let loaded = try await Task.detached {
                let listing = try OperationJournal.shared.listing()
                let presence = Dictionary(uniqueKeysWithValues: listing.entries.compactMap { entry in
                    JournalTrashPresence.read(entry).map { (entry.id, $0) }
                })
                return (listing, presence, CleanupSessionSummary.groups(listing))
            }.value
            listing = loaded.0
            trashPresence = loaded.1
            sessions = loaded.2
            if !loadedSessions {
                if let first = sessions.first { expandedSessions.insert(first.id); selectedSessionID = first.id }
                loadedSessions = true
            }
            if selectedEntryID == nil {
                selectedEntryID = listing.entries.first { $0.canRestore && $0.isSystemServiceMove && $0.serviceContentDigest != nil }?.id
            }
            if let selected = listing.entries.first(where: { $0.id == selectedEntryID }) {
                expandedSessions.insert(selected.batchID)
            }
            loadError = nil
        } catch { loadError = "مقدرناش نقرا السجل: " + error.localizedDescription }
        await refreshServiceRecovery()
        loading = false
    }
    private func restore(_ id: UUID, asAdministrator: Bool = false, serviceEntry: Bool = false) async {
        guard !restoring, !sessionRestore.running else { return }
        restoring = true
        adminRestoreID = nil
        prepareRecoveryID = nil
        do {
            let result: RestoreResult
            if asAdministrator {
                try? await Task.sleep(for: .milliseconds(400))
                let prepared = serviceEntry ? try await Task.detached {
                    try OperationJournal.shared.hasPreparedServiceRecovery(id)
                }.value : false
                result = try OperationJournal.shared.restoreAsAdministrator(id, fromServiceRecovery: prepared)
            }
            else { result = try await Task.detached { try OperationJournal.shared.restoreResult(id) }.value }
            message = result.message
        } catch {
            message = error.localizedDescription
            if serviceEntry && error.localizedDescription == SystemServiceCapability.unreadableRecoveryFile,
               listing.entries.contains(where: { $0.id == id && $0.serviceContentDigest != nil }) {
                prepareRecoveryID = id
            }
            if !asAdministrator && TrashService.isPermissionError(error as NSError) {
                adminRestoreID = id
                message = error.localizedDescription + "\n\nممكن تطلب من النظام صلاحية مؤقتة للاسترجاع فقط، من غير استبدال أي ملف موجود."
            }
        }
        await reload()
        restoring = false
    }
}
