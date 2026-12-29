// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import AppKit

struct AdvisorView: View {
    @EnvironmentObject var model: AppModel
    @State private var evidenceDate = Date()
    @State private var windowVisible = false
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
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { if windowVisible { evidenceDate = $0 } }
        .onWindowVisibilityChange { visible in
            windowVisible = visible
            if visible { evidenceDate = Date() }
        }
    }

    private var goalSection: some View {
        AdvisorCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(AppLanguage.text("إيه اللي عايز تحسّنه؟", "What would you like to improve?")).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                HStack(spacing: 12) {
                    TextField(AppLanguage.text("مثال: المساحة بتخلص، أو الماك بطيء", "For example: running out of space, or a slow Mac"), text: $model.advisorQuery)
                        .textFieldStyle(.roundedBorder).multilineTextAlignment(AppLanguage.english ? .leading : .trailing)
                        .environment(\.layoutDirection, .leftToRight).onSubmit { analyze() }
                        .accessibilityLabel(AppLanguage.text("اوصف المشكلة", "Describe the problem"))
                    Button(AppLanguage.text("حلّل المشكلة", "Analyze problem")) { analyze() }.buttonStyle(BrandButtonStyle())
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
                Text(AppLanguage.text("مساعد محلي بقواعد ومؤشرات واضحة. سؤالك وأسماء ملفاتك مش بتترفع لخادم، ومفيش حذف تلقائي.", "A local assistant using explicit rules and evidence. Questions and filenames are not uploaded. Nothing is deleted automatically."))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func evidenceSection(_ shown: AdvisorPresentation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            AdvisorSectionTitle(title: AppLanguage.text("الأدلة", "Evidence"), detail: shown.evidenceTitle,
                                symbol: shown.evidenceLevel == .available ? "doc.text.magnifyingglass" : "exclamationmark.triangle",
                                warns: shown.evidenceLevel != .available)
            // Sits with the evidence because the scan is evidence; its own margins are cancelled to align the cards.
            ScanStatusView(scan: model.junkScan).padding(.horizontal, -20).padding(.vertical, -12)
            HStack(alignment: .top, spacing: 12) {
                AdvisorCard { evidenceColumn(AppLanguage.text("اللي عندنا عليه بيانات", "Available readings"), shown.facts, empty: AppLanguage.text("مفيش بيانات مقروءة دلوقتي.", "No readable evidence right now."), symbol: "checkmark.circle", tint: Theme.accent) }
                AdvisorCard { evidenceColumn(AppLanguage.text("اللي لسه محتاج تحقق", "Still needs verification"), shown.limitations, empty: AppLanguage.text("مفيش حدود مسجلة للبيانات المعروضة.", "No limits recorded for the displayed evidence."), symbol: "questionmark.circle", tint: Theme.warningText) }
            }
        }
    }

    private func evidenceColumn(_ title: String, _ lines: [String], empty: String, symbol: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(AppLanguage.localized(title)).font(.headline).accessibilityAddTraits(.isHeader)
            if lines.isEmpty {
                Text(empty).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
                    Text(AppLanguage.localized(line)).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func nextSection(_ shown: AdvisorPresentation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            AdvisorSectionTitle(title: AppLanguage.text("الخطوة الجاية", "Next step"), detail: shown.planTitle, symbol: "arrow.forward.circle", warns: false)
            if let step = shown.nextStep {
                AdvisorCard(raised: true) {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(AppLanguage.localized(step.action.title)).font(.headline)
                            Text(AppLanguage.localized(step.reason)).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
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
                Text(AppLanguage.text("بعد كده", "Then")).font(.headline).padding(.top, 4).accessibilityAddTraits(.isHeader)
                ForEach(Array(shown.laterSteps.enumerated()), id: \.element.id) { index, step in
                    laterStep(step, number: index + 2)
                }
            }
            Text(AppLanguage.localized(AdvisorPresentation.caution)).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func laterStep(_ step: DiagnosticStep, number: Int) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)").font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 24, height: 24).background(.quaternary, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(AppLanguage.localized(step.action.title)).font(.body.weight(.semibold))
                Text(AppLanguage.localized(step.reason)).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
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
        case .care: model.pane = .care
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
            Text(AppLanguage.localized(title)).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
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
                Button(expandedSessions.isEmpty ? AppLanguage.text("افتح التفاصيل", "Open details") : AppLanguage.text("اقفل التفاصيل", "Close details")) {
                    if expandedSessions.isEmpty { expandedSessions = Set(sessions.map(\.id)) }
                    else { expandedSessions.removeAll() }
                }.disabled(loading || restoring || sessionRestore.running || sessions.isEmpty)
                Button { Task { await reload() } } label: { Label(AppLanguage.text("تحديث", "Refresh"), systemImage: "arrow.clockwise") }
                    .disabled(loading || restoring || sessionRestore.running)
            }
            Text(AppLanguage.text("ده تاريخ عمليات Sweeply، مش محتويات السلة الحالية. خروج ملف من السلة مش بيمسح واقعة نقله من السجل. افتح «سلة المهملات» للمحتويات الحالية. تعارض أسماء الملفات العادية بيحافظ على النسختين؛ ملفات الخدمات لازم ترجع لاسمها الأصلي من غير استبدال.", "This records Sweeply operations, not the current contents of Trash. Moving a file out of Trash does not remove its historical transfer event. Open Trash to view its current contents. Ordinary filename conflicts preserve both copies. Service files must return to their original names without replacement."))
                .font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 14)
                .layoutPriority(1)
            if !sessions.isEmpty {
                HStack {
                    Picker(AppLanguage.text("جلسة الاسترجاع", "Restore session"), selection: $selectedSessionID) {
                        Text(AppLanguage.text("اختار عملية من السجل", "Choose an operation from History")).tag(nil as UUID?)
                        ForEach(sessions) { session in
                            Text(session.date.formatted(.dateTime.year().month().day().hour().minute().locale(AppLanguage.locale)) + " — " + (session.entries.first.map { AppLanguage.isolated($0.originalURL.lastPathComponent) } ?? AppLanguage.text("عملية تنظيف", "Cleanup operation")))
                                .tag(Optional(session.id))
                        }
                    }.frame(maxWidth: 460)
                    Button(preparingSession ? AppLanguage.text("بجهّز المراجعة…", "Preparing review…") : AppLanguage.text("راجع استرجاع الجلسة", "Review session restore")) { prepareSessionRestore() }
                        .disabled(selectedSessionID == nil || preparingSession || restoring || sessionRestore.running || loading)
                }.padding(.horizontal, 20).padding(.bottom, 10)
            }
            SessionRestoreActivityView(controller: sessionRestore).padding(.horizontal, 20)
            if let entry = listing.entries.first(where: { $0.id == selectedEntryID }),
               entry.canRestore, !entry.isSystemServiceMove {
                HStack {
                    Text(entry.originalURL.lastPathComponent).font(.callout).lineLimit(1).truncationMode(.middle).ownDirection(entry.originalURL.lastPathComponent)
                    Spacer(minLength: 8)
                    Button(AppLanguage.text("استرجع المحدد بدون استبدال", "Restore selected without replacement")) { Task { await restore(entry.id) } }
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
                Text(AppLanguage.text("سجل الملفات والاسترجاع", "File history and recovery"))
                    .font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 8)
            }
            if listing.unreadableCount > 0 {
                Label(AppLanguage.text("سجلات تعذرت قراءتها: \(AppLanguage.number(listing.unreadableCount)). الملفات محفوظة من غير استبدال.", "Records that could not be read: \(AppLanguage.number(listing.unreadableCount)). Files are preserved without replacement."), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Theme.warningText).padding(.horizontal, 20).padding(.bottom, 10)
            }
            if loading { ScanningView(text: AppLanguage.text("بقرأ سجل العمليات…", "Reading operation history…")) }
            else if let loadError {
                EmptyStateView(symbol: "exclamationmark.triangle", title: AppLanguage.text("تعذرت قراءة سجل العمليات", "Could not read operation history"), message: loadError)
            } else if sessions.isEmpty {
                EmptyStateView(symbol: "clock.arrow.circlepath", title: listing.unreadableCount > 0 ? AppLanguage.text("مفيش سجلات قابلة للعرض حاليًا", "No records available to display") : AppLanguage.text("لسه مفيش عمليات مسجلة", "No operations recorded yet"),
                               message: AppLanguage.text("الفحص لوحده مش بينقل ملفات. لما تنفذ نقل للسلة بعد المراجعة هتظهر نتيجة كل عنصر هنا.", "Scanning alone does not move files. Once you review and move items to Trash, each outcome appears here."))
            } else {
                List(selection: $selectedEntryID) {
                    ForEach(sessions) { session in
                        Button {
                            selectedSessionID = session.id
                            if expandedSessions.contains(session.id) { expandedSessions.remove(session.id) }
                            else { expandedSessions.insert(session.id) }
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: expandedSessions.contains(session.id) ? "chevron.down" : "chevron.forward")
                                    .accessibilityHidden(true)
                                sessionHeader(session)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(expandedSessions.contains(session.id) ? AppLanguage.text("التفاصيل مفتوحة", "Details expanded") : AppLanguage.text("التفاصيل مقفولة", "Details collapsed"))
                        .accessibilityHint(AppLanguage.text("اضغط لعرض أو إخفاء تفاصيل ملفات العملية", "Show or hide operation file details"))
                        .id(session.id)
                        if expandedSessions.contains(session.id) {
                            ForEach(session.entries) { entry in historyEntry(entry) }
                            ForEach(session.unjournaledItems) { item in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(item.url.lastPathComponent).font(.headline).ownDirection(item.url.lastPathComponent)
                                    Text(AppLanguage.localized(item.reason ?? AppLanguage.text("مفيش نتيجة مؤكدة مسجلة؛ راجع العنصر قبل أي محاولة تانية.", "No confirmed outcome recorded. Review the item before another attempt."))).font(.callout)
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
        .alert(AppLanguage.text("نتيجة العملية", "Operation outcome"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil; recoveryFolder = nil } })) {
            if let id = adminRestoreID {
                Button(AppLanguage.text("استرجع بصلاحية المدير", "Restore with administrator authorization")) { Task { await restore(id, asAdministrator: true) } }
            }
            if let id = prepareRecoveryID {
                Button(AppLanguage.text("جهّز الاسترجاع بفايندر", "Prepare recovery with Finder")) {
                    Task { @MainActor in
                        await Task.yield()
                        prepareServiceRecovery(id)
                    }
                }
            }
            if let folder = recoveryFolder {
                Button(AppLanguage.text("افتح مجلد الاسترجاع", "Open recovery folder")) { NSWorkspace.shared.open(folder) }
            }
            Button(AppLanguage.text("تمام", "OK"), role: .cancel) { adminRestoreID = nil; prepareRecoveryID = nil }
        } message: { Text(AppLanguage.localized(message ?? "")) }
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
            } catch { message = AppLanguage.text("تعذر تجهيز مراجعة الاسترجاع: ", "Could not prepare recovery review: ") + error.localizedDescription }
        }
    }

    private func sessionHeader(_ session: CleanupSessionSummary) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label { Text(session.title) } icon: {
                    Image(systemName: session.needsReview ? "exclamationmark.triangle" : "tray.full")
                        .foregroundStyle(session.needsReview ? Theme.warningText : Theme.accent)
                }
                .font(.headline)
                Spacer(minLength: 8)
                Text(session.date, format: .dateTime.year().month().day().hour().minute().locale(AppLanguage.locale))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(session.selectedCount.map { AppLanguage.text("المحدد للعملية: ", "Selected for this operation: ") + AppLanguage.items($0) } ?? AppLanguage.text("ملخص الاختيار والمتخطّي مش متاح؛ الأرقام تخص السجلات المقروءة بس", "Selection and skip summary unavailable. Counts cover readable records only."))
                .font(.callout)
            Text(AppLanguage.text("اتنقل وقت التنفيذ: \(session.count(.moved)) · فشل: \(session.count(.failed)) · محتاج صلاحية: \(session.record == nil ? "غير مسجل" : String(session.count(.needsAdministrator))) · غير محسوم: \(session.count(.uncertain) + session.count(.unresolved))", "Moved at execution: \(session.count(.moved)) · Failed: \(session.count(.failed)) · Needs permission: \(session.record == nil ? "not recorded" : String(session.count(.needsAdministrator))) · Uncertain: \(session.count(.uncertain) + session.count(.unresolved))"))
                .font(.callout).monospacedDigit()
            if session.record != nil { Text(AppLanguage.text("متخطّي: ", "Skipped: ") + AppLanguage.items(session.count(.skipped))).font(.callout) }
            Text(AppLanguage.text("حجم المنقول وقت المراجعة: ", "Size recorded when reviewed: ") + session.movedBytes.bytes + AppLanguage.text(" — ده مش قياس لمساحة فضيت على القرص.", " — this does not measure freed disk space."))
                .font(.caption).foregroundStyle(.secondary)
            if session.restoredCount > 0 { Text(AppLanguage.text("اترجع من الملفات المسجلة: \(session.restoredCount)", "Recorded files restored: \(session.restoredCount)")).font(.callout) }
            if session.serviceStoppedCount > 0 { Text(AppLanguage.text("إيقاف خدمات مسجل: \(session.serviceStoppedCount). استرجاع الملف مش بيعيد تشغيل الخدمة.", "Recorded service stops: \(session.serviceStoppedCount). Restoring a file does not restart its service.")).font(.caption) }
            if session.record?.finished == false {
                Text(AppLanguage.text("نهاية العملية مش مسجلة؛ ممكن تكون لسه شغالة أو اتقطعت. راجع تفاصيل الملفات ومكانها قبل إعادة المحاولة.", "No completion checkpoint recorded. The operation may still be running or may have been interrupted. Review file details and locations before retrying."))
                    .font(.caption).foregroundStyle(Theme.warningText)
            }
            if let warnings = session.record?.warnings, !warnings.isEmpty {
                ForEach(Array(warnings.prefix(6).enumerated()), id: \.offset) { _, warning in
                    Text(warning).font(.caption).foregroundStyle(Theme.warningText)
                }
            }
            Text(AppLanguage.text("افتح تفاصيل العملية لنتيجة كل عنصر ومحاولاته ووجهته والاسترجاع المتاح.", "Open operation details for each item's attempts, destination, and available recovery."))
                .font(.caption).foregroundStyle(.secondary)
        }.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
    }

    private func historyEntry(_ entry: JournalEntry) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: entry.status == .restored ? "arrow.uturn.backward.circle.fill" : "clock.arrow.circlepath")
                .foregroundStyle(Theme.accent).font(.title2)
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.originalURL.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle).ownDirection(entry.originalURL.lastPathComponent)
                    .help(entry.originalURL.lastPathComponent)
                Text((entry.isServiceAction ? AppLanguage.text("إيقاف خدمة — ", "Service stop — ") : "") + entry.statusTitle).font(.callout)
                if let presence = trashPresence[entry.id] {
                    Text(AppLanguage.localized(presence.message)).font(.caption).foregroundStyle(.secondary)
                }
                Text(entry.originalURL.path).font(.caption).foregroundStyle(.secondary)
                    .environment(\.layoutDirection, .leftToRight).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                    .help(entry.originalURL.path)
                if let text = entry.message { Text(AppLanguage.localized(text)).font(.caption).foregroundStyle(.secondary) }
                recoveryPaths(entry)
                if entry.status == .restored, let restored = entry.restoredURL {
                    Button(AppLanguage.text("اعرض العنصر المسترجع", "Show restored item")) { NSWorkspace.shared.activateFileViewerSelecting([restored]) }
                        .buttonStyle(.borderless)
                }
            }.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 6) {
                Text(entry.size.bytes).monospacedDigit()
                Text(entry.createdAt, format: .dateTime.year().month().day().hour().minute().locale(AppLanguage.locale))
                    .font(.caption).foregroundStyle(.secondary)
                if entry.canRestore {
                    Button(restoring ? AppLanguage.text("جاري الاسترجاع…", "Restoring…") : AppLanguage.text("استرجع بدون استبدال", "Restore without replacement")) {
                        Task { await restore(entry.id, asAdministrator: entry.isSystemServiceMove, serviceEntry: entry.isSystemServiceMove) }
                    }
                    .disabled(restoring || sessionRestore.running || (trashPresence[entry.id]?.blocksDirectRestore == true && !entry.isSystemServiceMove))
                    if entry.isSystemServiceMove {
                        Button(AppLanguage.text("اعرض ملف الخدمة في فايندر", "Show service file in Finder")) { revealService(entry) }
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
                Button(AppLanguage.text("استرجع بدون استبدال", "Restore without replacement")) {
                    Task { await restore(entry.id, asAdministrator: entry.isSystemServiceMove, serviceEntry: entry.isSystemServiceMove) }
                }
            }
            if entry.canRestore && entry.isSystemServiceMove && !restoring {
                Button(AppLanguage.text("اعرض ملف الخدمة في فايندر", "Show service file in Finder")) { revealService(entry) }
            }
        }
    }

    @ViewBuilder private func recoveryPaths(_ entry: JournalEntry) -> some View {
        if entry.status == .restoring {
            Text(AppLanguage.text("النتيجة محتاجة مراجعة؛ مفيش إعادة محاولة تلقائية.", "The outcome needs review. Automatic retry is unavailable.")).font(.caption).foregroundStyle(Theme.warningText)
            if let source = entry.restoreSourceURL {
                Text(AppLanguage.text("المصدر قبل المحاولة", "Source before attempt")).font(.caption)
                Text(source.path).font(.caption).environment(\.layoutDirection, .leftToRight).textSelection(.enabled)
            }
            if let destination = entry.restoreDestinationURL {
                Text(AppLanguage.text("الوجهة المقصودة قبل المحاولة", "Intended destination before attempt")).font(.caption)
                Text(destination.path).font(.caption).environment(\.layoutDirection, .leftToRight).textSelection(.enabled)
            }
        } else if entry.canRestore, let prepared = entry.serviceRecoveryURL {
            Text(AppLanguage.text("مسار الاسترجاع المجهّز؛ اضغط تحديث للتحقق من مكان الملف", "Prepared recovery path. Refresh to verify file location")).font(.caption)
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
                message = AppLanguage.text("فايندر هيحدد ملف الخدمة. انسخه، وافتح مجلد الاسترجاع، واستخدم ⌥⌘V لنقل الملف نفسه. بعد النقل اضغط «تحقق من نقل الملف» في سجل التنظيف، وبعدين «استرجع الملف المتحقق منه».", "Finder will select the service file. Copy it, open the recovery folder, and use Option-Command-V to move the original file. Then choose Verify file move in Cleanup History, followed by Restore verified file.")
            } catch { message = error.localizedDescription }
            await reload()
        }
    }

    @ViewBuilder private func serviceRecoveryActions(_ entry: JournalEntry) -> some View {
        if !serviceRecoveryReady {
            Button(AppLanguage.text("جهّز الاسترجاع بفايندر", "Prepare recovery with Finder")) { prepareServiceRecovery(entry.id) }
        }
        if entry.serviceRecoveryURL != nil {
            Button(AppLanguage.text("افتح مجلد الاسترجاع", "Open recovery folder")) {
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
            Button(AppLanguage.text("تحقق من نقل الملف", "Verify file move")) { Task { await reload() } }
        }
        Button(serviceRecoveryReady ? AppLanguage.text("استرجع الملف المتحقق منه", "Restore verified file") : AppLanguage.text("جرّب الاسترجاع المباشر", "Try direct restore")) {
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
            serviceRecoveryMessage = AppLanguage.text("نقل الملف لمجلد الاسترجاع اتأكد بهويته ومحتواه. استرجاعه محتاج تفويض المدير، والخدمة هتفضل متوقفة.", "File identity and contents confirm the move to the recovery folder. Restoring requires administrator authorization. The service stays stopped.")
        case .success(false):
            serviceRecoveryMessage = entry.serviceRecoveryURL == nil
                ? AppLanguage.text("ابدأ بالاسترجاع المباشر. لو الماك منع قراءة السلة، جهّز النقل بفايندر ثم اضغط تحقق من نقل الملف.", "Try direct restore first. If macOS blocks Trash access, prepare the Finder move, then choose Verify file move.")
                : AppLanguage.text("مجلد الاسترجاع مجهّز، لكن الملف الأصلي لسه مش متحقق منه جواه. انقل نفس الملف بفايندر ثم اضغط تحقق من نقل الملف.", "The recovery folder is ready, but the original file is not verified inside it. Move the original with Finder, then choose Verify file move.")
        case .failure(let error):
            serviceRecoveryMessage = error.localizedDescription
        }
    }

    private func revealService(_ entry: JournalEntry) {
        guard let url = entry.verifiedServiceTrashURL(in: FS.home.appendingPathComponent(".Trash")) else {
            message = AppLanguage.text("مقدرناش نحدد نفس ملف الخدمة في السلة. ممكن يكون اتنقل أو اتغير.", "Could not identify the original service file in Trash. It may have moved or changed.")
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
        } catch { loadError = AppLanguage.text("مقدرناش نقرا السجل: ", "Could not read the record: ") + error.localizedDescription }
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
                message = error.localizedDescription + AppLanguage.text("\n\nممكن تطلب من النظام صلاحية مؤقتة للاسترجاع فقط، من غير استبدال أي ملف موجود.", "\n\nYou can request temporary system authorization to restore without replacing any existing file.")
            }
        }
        await reload()
        restoring = false
    }
}
