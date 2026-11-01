import SwiftUI
import AppKit

struct AdvisorView: View {
    @EnvironmentObject var model: AppModel
    @State private var evidenceExpanded = false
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

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .advisor)
            ScanStatusView(scan: model.junkScan)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("إيه اللي عايز تحسّنه؟").font(.title2.bold())
                        HStack {
                            TextField("مثال: المساحة بتخلص، أو الماك بطيء", text: $model.advisorQuery)
                                .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                                .environment(\.layoutDirection, .leftToRight).onSubmit { analyze() }
                            Button("حلّل المشكلة") { analyze() }.buttonStyle(BrandButtonStyle())
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160))], alignment: .leading, spacing: 10) {
                            ForEach(DiagnosisGoal.allCases.filter { $0 != .unsupported }) { option in
                                Button {
                                    model.advisorGoal = option
                                    model.advisorQuery = option.title
                                    disk = DiskInfo.current()
                                } label: {
                                    Label(option.title, systemImage: goal == option ? "checkmark.circle.fill" : "circle")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        Text("مساعد محلي بقواعد ومؤشرات واضحة. سؤالك وأسماء ملفاتك مش بتترفع لخادم، ومفيش حذف تلقائي.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(20).background(Theme.card, in: RoundedRectangle(cornerRadius: 16))

                    Text(plan.title).font(.title2.bold())
                    if goal == .slowdown || goal == .general {
                        PerformanceCaptureView(capture: model.performance)
                    }
                    if let limitation = plan.limitations.first {
                        Label(limitation, systemImage: "info.circle")
                            .font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    DisclosureGroup(isExpanded: $evidenceExpanded) {
                        VStack(alignment: .leading, spacing: 10) {
                            if !plan.facts.isEmpty {
                                Text("اللي عندنا عليه بيانات").font(.headline)
                                ForEach(plan.facts, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
                            }
                            if !plan.limitations.isEmpty {
                                Text("اللي لسه محتاج تحقق").font(.headline)
                                ForEach(plan.limitations, id: \.self) { Text($0).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                            }
                        }.padding(.top, 12)
                    } label: {
                        Label("بيانات التشخيص وحدوده", systemImage: "list.bullet.rectangle")
                    }
                    .padding(14).background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                    Text("الخطوات المقترحة بالترتيب").font(.title3.bold())
                    ForEach(Array(plan.steps.enumerated()), id: \.element.id) { index, step in
                        HStack(alignment: .top, spacing: 14) {
                            Text("\(index + 1)").font(.headline).foregroundStyle(Theme.accent)
                                .frame(width: 28, height: 28).background(Theme.accent.opacity(0.12), in: Circle())
                            VStack(alignment: .leading, spacing: 6) {
                                Text(step.action.title).font(.headline)
                                Text(step.reason).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Button(step.action == .cleanup ? "ابدأ الفحص" : "افتح الأداة") { open(step.action) }
                                .disabled(step.action == .cleanup && model.isScanningJunk)
                        }
                        .padding(18).background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
                    }
                }
                .padding(24)
            }
        }
        .onReceive(model.performance.$report) { _ in evidenceDate = Date() }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { evidenceDate = $0 }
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

struct CleanupHistoryView: View {
    @State private var listing = JournalListing(entries: [], unreadableCount: 0)
    @State private var loading = false
    @State private var restoring = false
    @State private var loadError: String?
    @State private var message: String?

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .history) {
                Button { Task { await reload() } } label: { Label("تحديث", systemImage: "arrow.clockwise") }
                    .disabled(loading || restoring)
            }
            Text("السجل بيعرض عمليات التطبيق من وقت تفعيل الميزة. الاسترجاع للعناصر المؤكدة اللي لسه في السلة؛ لو الاسم موجود هنحافظ على النسختين باسم مختلف.")
                .font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 14)
                .layoutPriority(1)
            if listing.unreadableCount > 0 {
                Label("فيه \(listing.unreadableCount) سجل تعذرت قراءته؛ الملفات محفوظة من غير استبدال.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).padding(.horizontal, 20).padding(.bottom, 10)
            }
            Divider()
            if loading { ScanningView(text: "بقرأ سجل العمليات…") }
            else if let loadError {
                EmptyStateView(symbol: "exclamationmark.triangle", title: "تعذرت قراءة سجل العمليات", message: loadError)
            } else if listing.entries.isEmpty {
                EmptyStateView(symbol: "clock.arrow.circlepath", title: listing.unreadableCount > 0 ? "مفيش سجلات قابلة للعرض حاليًا" : "لسه مفيش عمليات مسجلة",
                               message: "الفحص لوحده مش بينقل ملفات. لما تنفذ نقل للسلة بعد المراجعة هتظهر نتيجة كل عنصر هنا.")
            } else {
                List(listing.entries) { entry in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: entry.status == .restored ? "arrow.uturn.backward.circle.fill" : "clock.arrow.circlepath")
                            .foregroundStyle(Theme.accent).font(.title2)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(entry.originalURL.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                            Text(entry.statusTitle).font(.callout)
                            Text(entry.originalURL.path).font(.caption).foregroundStyle(.secondary)
                                .environment(\.layoutDirection, .leftToRight).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                            if let text = entry.message { Text(text).font(.caption).foregroundStyle(.secondary) }
                            if let restored = entry.restoredURL {
                                Button("اعرض العنصر المسترجع") { NSWorkspace.shared.activateFileViewerSelecting([restored]) }
                                    .buttonStyle(.borderless)
                            }
                        }
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 6) {
                            Text(entry.size.bytes).monospacedDigit()
                            Text(entry.createdAt, format: .dateTime.year().month().day().hour().minute())
                                .font(.caption).foregroundStyle(.secondary)
                            if entry.canRestore {
                                Button(restoring ? "جاري الاسترجاع…" : "استرجع بدون استبدال") {
                                    Task { await restore(entry.id) }
                                }
                                .disabled(restoring)
                            }
                        }
                    }
                    .padding(.vertical, 10)
                }
                .listStyle(.inset)
            }
        }
        .task { await reload() }
        .alert("نتيجة العملية", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("تمام", role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    private func reload() async {
        loading = true
        do {
            listing = try await Task.detached { try OperationJournal.shared.listing() }.value
            loadError = nil
        } catch { loadError = "مقدرناش نقرا السجل: " + error.localizedDescription }
        loading = false
    }
    private func restore(_ id: UUID) async {
        guard !restoring else { return }
        restoring = true
        do {
            let destination = try await Task.detached { try OperationJournal.shared.restore(id) }.value
            message = "اترجع العنصر باسم: " + destination.lastPathComponent
        } catch { message = error.localizedDescription }
        await reload()
        restoring = false
    }
}
