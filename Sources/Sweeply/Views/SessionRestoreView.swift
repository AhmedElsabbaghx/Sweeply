// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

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
            Text(AppLanguage.text("راجع استرجاع الجلسة", "Review session restore")).font(.title2.bold())
            Text(AppLanguage.text("متاح للمحاولة: \(AppLanguage.items(plan.targets.count)) · مش متاح للمحاولة: \(plan.omitted.count)", "Available to attempt: \(AppLanguage.items(plan.targets.count)) · Unavailable: \(plan.omitted.count)"))
            Text(AppLanguage.text("هنراجع سجل وهوية كل ملف وقت التنفيذ. لو الاسم موجود، الملف العادي يرجع باسم مختلف من غير استبدال. رجوع ملف خدمة مش بيشغّلها تاني. تقدر توقف بدء الملفات التالية؛ الملف الجاري ممكن يكمّل.", "Each file's journal and identity are checked at execution. Ordinary files get a different name if the destination exists. Restoring a service file does not start the service. You can stop subsequent files; the current file may finish."))
                .font(.callout).foregroundStyle(.secondary)
            if plan.unreadableRecords > 0 {
                Text(AppLanguage.text("فيه سجلات تعذرت قراءتها. المراجعة دي تخص العناصر المقروءة بس، ومش تأكيد إنها كل ملفات العملية.", "Some records could not be read. This review covers readable records and may not include every file from the operation."))
                    .font(.callout).foregroundStyle(Theme.warningText)
            }
            List {
                Section(AppLanguage.text("العناصر اللي هنجرب نرجعها", "Files to attempt restoring")) {
                    ForEach(plan.targets) { target in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(target.url.lastPathComponent).font(.headline).ownDirection(target.url.lastPathComponent)
                            Text(target.url.path).font(.caption).environment(\.layoutDirection, .leftToRight)
                                .lineLimit(2).truncationMode(.middle).help(target.url.path)
                        }
                    }
                }
                if !plan.omitted.isEmpty {
                    Section(AppLanguage.text("مش هتتحرك بالمحاولة الجماعية", "Excluded from batch restore")) {
                        ForEach(plan.omitted) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.url.lastPathComponent).font(.headline).ownDirection(item.url.lastPathComponent)
                                Text(AppLanguage.localized(item.reason)).font(.callout)
                            }
                        }
                    }
                }
            }.listStyle(.inset).frame(minHeight: 220, idealHeight: 320, maxHeight: 420)
            Text(AppLanguage.text("طلبات المدير والخدمات المحمية بتتكمل من الاسترجاع الفردي وخطواته الموجودة؛ مش هنفتح صلاحيات أو نعيد تسجيل خدمات تلقائيًا.", "Administrator requests and protected services use the existing individual recovery flow. No authorization or service registration happens automatically."))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(AppLanguage.text("استرجع العناصر المتاحة", "Restore available items")) { onConfirm(); dismiss() }
                    .buttonStyle(BrandButtonStyle()).disabled(plan.targets.isEmpty)
                Spacer()
                Button(AppLanguage.text("إلغاء", "Cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(24).frame(minWidth: 620, idealWidth: 720).glassSheet()
            .environment(\.layoutDirection, AppLanguage.layoutDirection)
    }
}

struct SessionRestoreActivityView: View {
    @ObservedObject var controller: SessionRestoreController
    @State private var showingReport = false
    var body: some View {
        Group {
            if controller.running {
                VStack(alignment: .leading, spacing: 8) {
                    Text(AppLanguage.text("استرجاع الجلسة: \(controller.completed) من \(controller.total)", "Restoring session: \(controller.completed) of \(controller.total)")).font(.headline)
                    ProgressView(value: Double(controller.completed), total: Double(max(1, controller.total)))
                    Text(controller.currentName).font(.callout).lineLimit(1).truncationMode(.middle)
                    Button(controller.cancellationRequested ? AppLanguage.text("هنوقف بعد العنصر الجاري", "Stopping after the current item") : AppLanguage.text("أوقف بعد العنصر الجاري", "Stop after current item")) { controller.cancel() }
                        .disabled(controller.cancellationRequested)
                }
            } else if let report = controller.report {
                VStack(alignment: .leading, spacing: 6) {
                    Text(AppLanguage.text("نتيجة استرجاع الجلسة — اترجع: \(report.restoredCount) · مترجعش: \(report.failedCount) · غير مؤكد: \(report.uncertainCount)", "Session restore — restored: \(report.restoredCount) · Not restored: \(report.failedCount) · Uncertain: \(report.uncertainCount)"))
                        .font(.callout)
                    HStack {
                        Button(AppLanguage.text("تفاصيل نتيجة الاسترجاع", "Restore outcome details")) { showingReport = true }
                        Button(AppLanguage.text("اخفي نتيجة الاسترجاع", "Hide restore outcome")) { controller.clearReport() }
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
            Text(AppLanguage.text("نتيجة استرجاع الجلسة", "Session restore result")).font(.title2.bold())
            Text(AppLanguage.text("اترجع: \(report.restoredCount) · مترجعش: \(report.failedCount) · غير مؤكد: \(report.uncertainCount) · محتاج إجراء فردي: \(report.individualCount)", "Restored: \(report.restoredCount) · Not restored: \(report.failedCount) · Uncertain: \(report.uncertainCount) · Needs individual action: \(report.individualCount)")).font(.callout)
            Text(AppLanguage.text("متجربش بسبب الإلغاء: \(report.cancelledCount) · وقف لحماية المجلد الأب: \(report.dependentCount) · غير متاح من المراجعة: \(report.omitted.count)", "Not attempted after cancellation: \(report.cancelledCount) · Parent-folder protection: \(report.dependentCount) · Unavailable at review: \(report.omitted.count)")).font(.caption)
            List {
                ForEach(report.outcomes) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(AppLanguage.isolated(item.url.lastPathComponent) + " — " + item.title).font(.headline)
                        Text(AppLanguage.localized(item.message)).font(.callout).textSelection(.enabled)
                        if let destination = item.destination {
                            Text(destination.path).font(.caption).environment(\.layoutDirection, .leftToRight)
                                .textSelection(.enabled).lineLimit(2).truncationMode(.middle).help(destination.path)
                        }
                    }
                }
                ForEach(report.omitted) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.url.lastPathComponent).font(.headline).ownDirection(item.url.lastPathComponent)
                        Text(AppLanguage.localized(item.reason)).font(.callout)
                    }
                }
            }.listStyle(.inset).frame(minHeight: 220, idealHeight: 320, maxHeight: 420)
            Button(AppLanguage.text("تمام", "OK")) { dismiss() }.keyboardShortcut(.cancelAction)
        }.padding(24).frame(minWidth: 620, idealWidth: 720).glassSheet()
            .environment(\.layoutDirection, AppLanguage.layoutDirection)
    }
}
