// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import AppKit

struct ProcessControlView: View {
    @ObservedObject var monitor: SystemMonitor
    @StateObject private var control = ManualProcessController()
    @State private var selected: ManagedProcessRow?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack { title; Spacer(); tools }
                VStack(alignment: .leading) { title; tools }
            }
            Text(AppLanguage.text("القراءات بتتحدّث بعد ما توقف التمرير. نسبة 100% تعادل نواة منطقية واحدة؛ النسبة ممكن تعدّيها مع استخدام أكتر من نواة. ارتفاع الاستهلاك لوحده مش دليل إن العملية غير مهمة.", "Readings update when scrolling stops. 100% equals one logical CPU core. Usage may exceed it across multiple cores. High usage alone does not show that a process is unnecessary."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error = monitor.processError {
                Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(Theme.warningText)
            } else if monitor.processRows.isEmpty {
                Text(monitor.processUpdatedAt == nil ? AppLanguage.text("بحدّث قائمة العمليات…", "Refreshing processes…") : AppLanguage.text("مفيش عمليات قابلة للعرض في القراءة دي.", "No processes available in this reading."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(monitor.processRows) { row in
                let advice = row.snapshot.map { ManualProcessPolicy.guidance($0) }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: 12) {
                        identity(row, advice).frame(maxWidth: .infinity, alignment: .leading)
                        metrics(row)
                    }
                    Text(advice?.description ?? AppLanguage.text("هوية العملية مش مقروءة حاليًا؛ الإغلاق غير متاح لحد تحديث سليم.", "Process identity is unreadable. Closing is unavailable until a valid refresh."))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    details(row)
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 12).fill(Theme.glassFill))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.glassEdge))
                .accessibilityElement(children: .contain)
            }
            if let date = monitor.processUpdatedAt {
                Text(AppLanguage.text("آخر تحديث: ", "Last updated: ") + date.formatted(.dateTime.hour().minute().second().locale(AppLanguage.locale)))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Text(AppLanguage.text("الوصف إرشادي حسب الهوية والمسار المتاحين، ومش حكم إن العملية ملهاش لازمة. راجع شغلك قبل الإغلاق. مفيش إغلاق تلقائي من القائمة دي.", "Descriptions are guidance based on available identity and path. They do not classify a process as unnecessary. Review your work before closing it. This list never closes processes automatically."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).glass(radius: 16)
        .sheet(item: $selected) { row in
            ProcessControlDetail(row: row, control: control, refresh: { monitor.refreshProcessList() })
        }
    }
    private var title: some View { Text(AppLanguage.text("العمليات الأكثر استهلاكًا", "Processes using the most resources")).font(.headline) }
    private var tools: some View {
        HStack {
            Picker(AppLanguage.text("الترتيب", "Sort by"), selection: $monitor.processSort) {
                Text(AppLanguage.text("المعالج", "CPU")).tag(SystemMonitor.ProcessSort.cpu)
                Text(AppLanguage.text("الذاكرة", "Memory")).tag(SystemMonitor.ProcessSort.memory)
            }.pickerStyle(.segmented).frame(maxWidth: 240)
            Button { monitor.refreshProcessList() } label: { Label(AppLanguage.text("تحديث", "Refresh"), systemImage: "arrow.clockwise") }
        }
    }
    private func identity(_ row: ManagedProcessRow, _ advice: ProcessGuidance?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(row.name).font(.callout.weight(.semibold)).lineLimit(2).help(row.name).ownDirection(row.name)
            Text(AppLanguage.text("رقم العملية: \(row.usage.id) · ", "Process ID: \(row.usage.id) · ") + (advice?.badge ?? AppLanguage.text("الهوية غير مؤكدة", "Identity unverified")))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    private func metrics(_ row: ManagedProcessRow) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(String(format: AppLanguage.text("المعالج: %.1f%%", "CPU: %.1f%%"), row.usage.cpu)).monospacedDigit()
            Text(AppLanguage.text("الذاكرة: ", "Memory: ") + row.usage.memory.bytes).font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }.fixedSize(horizontal: true, vertical: false)
    }
    private func details(_ row: ManagedProcessRow) -> some View {
        let advice = row.snapshot.map { ManualProcessPolicy.guidance($0) }
        let title = advice == nil ? AppLanguage.text("تفاصيل الهوية غير المؤكدة", "Unverified identity details") : advice?.action == .protectedProcess ? AppLanguage.text("التفاصيل وسبب الحماية", "Details and protection reason") : AppLanguage.text("راجع واطلب الإغلاق", "Review and request quit")
        return Button(title) { control.clearResult(); selected = row }
            .disabled(control.actingID != nil)
            .accessibilityLabel(AppLanguage.text("\(title) \(row.name)، رقم \(row.usage.id)", "\(title) \(row.name), process ID \(row.usage.id)"))
    }
}

struct ProcessControlDetail: View {
    let row: ManagedProcessRow
    @ObservedObject var control: ManualProcessController
    let refresh: () -> Void
    @State private var confirming = false
    @Environment(\.dismiss) private var dismiss
    private var advice: ProcessGuidance? { row.snapshot.map { ManualProcessPolicy.guidance($0) } }
    private var busy: Bool { control.actingID != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(row.name).font(.title3.bold()).textSelection(.enabled).ownDirection(row.name)
            Text(AppLanguage.text("رقم العملية: \(row.usage.id)", "Process ID: \(row.usage.id)")).font(.callout).monospacedDigit()
            if let p = row.snapshot {
                Text(advice?.badge ?? AppLanguage.text("راجع العملية", "Review process")).font(.headline)
                Text(advice?.description ?? AppLanguage.text("الوصف غير متاح.", "Description unavailable.")).fixedSize(horizontal: false, vertical: true)
                Text(advice?.impact ?? AppLanguage.text("راجع شغلك قبل الإغلاق.", "Review your work before closing.")).font(.callout).foregroundStyle(Theme.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                Text(AppLanguage.text("المسار الفعلي", "Executable path")).font(.caption).foregroundStyle(.secondary)
                Text(p.path).font(.caption).textSelection(.enabled).environment(\.layoutDirection, .leftToRight)
                    .fixedSize(horizontal: false, vertical: true)
                Text(AppLanguage.text("العملية الأب: \(p.parentName.map(AppLanguage.isolated) ?? "غير معروفة") — رقم \(p.parentPID)", "Parent process: \(p.parentName ?? "unknown") — process ID \(p.parentPID)"))
                    .font(.caption).textSelection(.enabled)
                Text(p.uid == getuid() ? AppLanguage.text("المالك: حسابك", "Owner: your account") : AppLanguage.text("المالك: النظام أو مستخدم آخر", "Owner: system or another user")).font(.caption)
            } else { Text(AppLanguage.text("مقدرناش نقرأ هوية كاملة للعملية؛ حدّث القائمة قبل أي طلب إغلاق.", "Could not read a complete process identity. Refresh before requesting a quit.")) }
            if let result = control.result {
                Divider()
                Text(AppLanguage.localized(result.outcome.title)).font(.headline)
                Text(AppLanguage.localized(result.detail)).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Text(AppLanguage.text("تقدر تراجع نتيجة المحاولة في سجل التنظيف.", "Review the attempt in Cleanup History.")).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if let advice, advice.action != .protectedProcess {
                    Button(busy ? AppLanguage.text("بنتحقق من النتيجة…", "Checking the outcome…") : advice.action == .quitApplication ? AppLanguage.text("اطلب إغلاق البرنامج", "Request app quit") : AppLanguage.text("اطلب إغلاق العملية", "Request process quit")) { confirming = true }
                        .buttonStyle(BrandButtonStyle()).disabled(busy || control.result != nil)
                }
                Spacer()
                Button(AppLanguage.text("تمام", "OK")) { dismiss() }.disabled(busy)
            }
        }
        .padding(24).frame(minWidth: 650, idealWidth: 720).glassSheet()
        .environment(\.layoutDirection, AppLanguage.layoutDirection)
        .interactiveDismissDisabled(busy)
        .alert(AppLanguage.text("راجع قبل الإغلاق", "Review before closing"), isPresented: $confirming) {
            Button(AppLanguage.text("اطلب الإغلاق", "Request quit"), role: .destructive) {
                guard let target = row.snapshot else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(250))
                    await control.stop(target, cpu: row.usage.cpu)
                    refresh()
                }
            }
            Button(AppLanguage.text("إلغاء", "Cancel"), role: .cancel) {}
        } message: {
            Text(AppLanguage.text("العملية \(AppLanguage.isolated(row.name))، رقم \(row.usage.id)\n", "\(row.name) — process ID \(row.usage.id)\n") + (advice?.impact ?? AppLanguage.text("الإغلاق ممكن يقطع شغل جاري.", "Quitting may interrupt work in progress.")) + AppLanguage.text("\nهنعيد التحقق من الهوية قبل طلب عادي واحد. مفيش إغلاق بالقوة أو إغلاق لمجموعة عمليات.", "\nIdentity is checked again before one normal quit request. No forced quit or process-group quit is sent."))
        }
    }
}
