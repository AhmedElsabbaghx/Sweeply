import SwiftUI

@MainActor
final class SessionRestoreController: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var cancellationRequested = false
    @Published private(set) var completed = 0
    @Published private(set) var total = 0
    @Published private(set) var currentName = ""
    @Published private(set) var report: SessionRestoreReport?

    func cancel() { cancellationRequested = true }
    func clearReport() { if !running { report = nil } }

    func run(_ plan: SessionRestorePlan, journal: OperationJournal = .shared,
             trashRoot: URL = FS.home.appendingPathComponent(".Trash")) async {
        guard !running else { return }
        running = true; cancellationRequested = false; completed = 0; total = plan.targets.count; report = nil
        let result = await SessionRestoreExecutor.run(plan, restore: { target in
            try await Task.detached(priority: .utility) { try journal.restoreReviewed(target, trashRoot: trashRoot) }.value
        }, shouldCancel: { [weak self] in
            await self?.cancellationRequested ?? true
        }, progress: { [weak self] done, count, name in
            await self?.update(done: done, count: count, name: name)
        })
        report = result; currentName = ""; running = false
    }

    private func update(done: Int, count: Int, name: String) {
        completed = done; total = count; currentName = name
    }
}

struct SessionRestoreReviewView: View {
    let plan: SessionRestorePlan
    let onConfirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("راجع استرجاع الجلسة").font(.title2.bold())
            Text("متاح للمحاولة: \(plan.targets.count) عنصر · مش متاح للمحاولة: \(plan.omitted.count)")
            Text("هنراجع سجل وهوية كل ملف وقت التنفيذ. لو الاسم موجود، الملف العادي يرجع باسم مختلف من غير استبدال. رجوع ملف خدمة مش بيشغّلها تاني. تقدر توقف بدء الملفات التالية؛ الملف الجاري ممكن يكمّل.")
                .font(.callout).foregroundStyle(.secondary)
            if plan.unreadableRecords > 0 {
                Text("فيه سجلات تعذرت قراءتها. المراجعة دي تخص العناصر المقروءة بس، ومش تأكيد إنها كل ملفات العملية.")
                    .font(.callout).foregroundStyle(Theme.warningText)
            }
            List {
                Section("العناصر اللي هنجرب نرجعها") {
                    ForEach(plan.targets) { target in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(target.url.lastPathComponent).font(.headline)
                            Text(target.url.path).font(.caption).environment(\.layoutDirection, .leftToRight)
                                .lineLimit(2).truncationMode(.middle).help(target.url.path)
                        }
                    }
                }
                if !plan.omitted.isEmpty {
                    Section("مش هتتحرك بالمحاولة الجماعية") {
                        ForEach(plan.omitted) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.url.lastPathComponent).font(.headline)
                                Text(item.reason).font(.callout)
                            }
                        }
                    }
                }
            }.listStyle(.inset).frame(minHeight: 220, idealHeight: 320, maxHeight: 420)
            Text("طلبات المدير والخدمات المحمية بتتكمل من الاسترجاع الفردي وخطواته الموجودة؛ مش هنفتح صلاحيات أو نعيد تسجيل خدمات تلقائيًا.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("استرجع العناصر المتاحة") { onConfirm(); dismiss() }
                    .buttonStyle(BrandButtonStyle()).disabled(plan.targets.isEmpty)
                Spacer()
                Button("إلغاء", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(24).frame(minWidth: 620, idealWidth: 720).glassSheet()
            .environment(\.layoutDirection, .rightToLeft)
    }
}

struct SessionRestoreActivityView: View {
    @ObservedObject var controller: SessionRestoreController
    @State private var showingReport = false
    var body: some View {
        Group {
            if controller.running {
                VStack(alignment: .leading, spacing: 8) {
                    Text("استرجاع الجلسة: \(controller.completed) من \(controller.total)").font(.headline)
                    ProgressView(value: Double(controller.completed), total: Double(max(1, controller.total)))
                    Text(controller.currentName).font(.callout).lineLimit(1).truncationMode(.middle)
                    Button(controller.cancellationRequested ? "هنوقف بعد العنصر الجاري" : "أوقف بعد العنصر الجاري") { controller.cancel() }
                        .disabled(controller.cancellationRequested)
                }
            } else if let report = controller.report {
                VStack(alignment: .leading, spacing: 6) {
                    Text("نتيجة استرجاع الجلسة — اترجع: \(report.restoredCount) · مترجعش: \(report.failedCount) · غير مؤكد: \(report.uncertainCount)")
                        .font(.callout)
                    HStack {
                        Button("تفاصيل نتيجة الاسترجاع") { showingReport = true }
                        Button("اخفي نتيجة الاسترجاع") { controller.clearReport() }
                    }
                }
            }
        }.sheet(isPresented: $showingReport) {
            if let report = controller.report { SessionRestoreReportView(report: report) }
        }
    }
}

private struct SessionRestoreReportView: View {
    let report: SessionRestoreReport
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("نتيجة استرجاع الجلسة").font(.title2.bold())
            Text("اترجع: \(report.restoredCount) · مترجعش: \(report.failedCount) · غير مؤكد: \(report.uncertainCount) · محتاج إجراء فردي: \(report.individualCount)").font(.callout)
            Text("متجربش بسبب الإلغاء: \(report.cancelledCount) · وقف لحماية المجلد الأب: \(report.dependentCount) · غير متاح من المراجعة: \(report.omitted.count)").font(.caption)
            List {
                ForEach(report.outcomes) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.url.lastPathComponent + " — " + item.title).font(.headline)
                        Text(item.message).font(.callout).textSelection(.enabled)
                        if let destination = item.destination {
                            Text(destination.path).font(.caption).environment(\.layoutDirection, .leftToRight)
                                .textSelection(.enabled).lineLimit(2).truncationMode(.middle).help(destination.path)
                        }
                    }
                }
                ForEach(report.omitted) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.url.lastPathComponent).font(.headline)
                        Text(item.reason).font(.callout)
                    }
                }
            }.listStyle(.inset).frame(minHeight: 220, idealHeight: 320, maxHeight: 420)
            Button("تمام") { dismiss() }.keyboardShortcut(.cancelAction)
        }.padding(24).frame(minWidth: 620, idealWidth: 720).glassSheet()
            .environment(\.layoutDirection, .rightToLeft)
    }
}
