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
            Text("القراءات بتتحدّث بعد ما توقف التمرير. نسبة 100٪ تعادل نواة منطقية واحدة؛ النسبة ممكن تعدّيها مع استخدام أكتر من نواة. ارتفاع الاستهلاك لوحده مش دليل إن العملية غير مهمة.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error = monitor.processError {
                Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(Theme.warningText)
            } else if monitor.processRows.isEmpty {
                Text(monitor.processUpdatedAt == nil ? "بحدّث قائمة العمليات…" : "مفيش عمليات قابلة للعرض في القراءة دي.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(monitor.processRows) { row in
                let advice = row.snapshot.map { ManualProcessPolicy.guidance($0) }
                VStack(alignment: .leading, spacing: 6) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 12) { identity(row, advice); Spacer(); metrics(row); details(row) }
                        VStack(alignment: .leading, spacing: 8) { identity(row, advice); HStack { metrics(row); Spacer(); details(row) } }
                    }
                    Text(advice?.description ?? "هوية العملية مش مقروءة حاليًا؛ الإغلاق غير متاح لحد تحديث سليم.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 12).fill(Theme.glassFill))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.glassEdge))
                .accessibilityElement(children: .contain)
            }
            if let date = monitor.processUpdatedAt {
                Text("آخر تحديث: " + date.formatted(date: .omitted, time: .standard))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Text("الوصف إرشادي حسب الهوية والمسار المتاحين، ومش حكم إن العملية ملهاش لازمة. راجع شغلك قبل الإغلاق. مفيش إغلاق تلقائي من القائمة دي.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).glass(radius: 16)
        .sheet(item: $selected) { row in
            ProcessControlDetail(row: row, control: control, refresh: { monitor.refreshProcessList() })
        }
    }
    private var title: some View { Text("العمليات الأكثر استهلاكًا").font(.headline) }
    private var tools: some View {
        HStack {
            Picker("الترتيب", selection: $monitor.processSort) {
                Text("المعالج").tag(SystemMonitor.ProcessSort.cpu)
                Text("الذاكرة").tag(SystemMonitor.ProcessSort.memory)
            }.pickerStyle(.segmented).frame(maxWidth: 240)
            Button { monitor.refreshProcessList() } label: { Label("تحديث", systemImage: "arrow.clockwise") }
        }
    }
    private func identity(_ row: ManagedProcessRow, _ advice: ProcessGuidance?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(row.name).font(.callout.weight(.semibold)).lineLimit(2).help(row.name)
            Text("رقم العملية: \(row.usage.id) · " + (advice?.badge ?? "الهوية غير مؤكدة"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    private func metrics(_ row: ManagedProcessRow) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(String(format: "المعالج: %.1f٪", row.usage.cpu)).monospacedDigit()
            Text("الذاكرة: " + row.usage.memory.bytes).font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }.fixedSize(horizontal: true, vertical: false)
    }
    private func details(_ row: ManagedProcessRow) -> some View {
        let advice = row.snapshot.map { ManualProcessPolicy.guidance($0) }
        let title = advice == nil ? "تفاصيل الهوية غير المؤكدة" : advice?.action == .protectedProcess ? "التفاصيل وسبب الحماية" : "راجع واطلب الإغلاق"
        return Button(title) { control.clearResult(); selected = row }
            .disabled(control.actingID != nil)
            .accessibilityLabel("\(title) \(row.name)، رقم \(row.usage.id)")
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
            Text(row.name).font(.title3.bold()).textSelection(.enabled)
            Text("رقم العملية: \(row.usage.id)").font(.callout).monospacedDigit()
            if let p = row.snapshot {
                Text(advice?.badge ?? "راجع العملية").font(.headline)
                Text(advice?.description ?? "الوصف غير متاح.").fixedSize(horizontal: false, vertical: true)
                Text(advice?.impact ?? "راجع شغلك قبل الإغلاق.").font(.callout).foregroundStyle(Theme.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                Text("المسار الفعلي").font(.caption).foregroundStyle(.secondary)
                Text(p.path).font(.caption).textSelection(.enabled).environment(\.layoutDirection, .leftToRight)
                    .fixedSize(horizontal: false, vertical: true)
                Text("العملية الأب: \(p.parentName ?? "غير معروفة") — رقم \(p.parentPID)")
                    .font(.caption).textSelection(.enabled)
                Text(p.uid == getuid() ? "المالك: حسابك" : "المالك: النظام أو مستخدم آخر").font(.caption)
            } else { Text("مقدرناش نقرأ هوية كاملة للعملية؛ حدّث القائمة قبل أي طلب إغلاق.") }
            if let result = control.result {
                Divider()
                Text(result.outcome.title).font(.headline)
                Text(result.detail).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Text("تقدر تراجع نتيجة المحاولة في سجل التنظيف.").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if let advice, advice.action != .protectedProcess {
                    Button(busy ? "بنتحقق من النتيجة…" : advice.action == .quitApplication ? "اطلب إغلاق البرنامج" : "اطلب إغلاق العملية") { confirming = true }
                        .buttonStyle(BrandButtonStyle()).disabled(busy || control.result != nil)
                }
                Spacer()
                Button("تمام") { dismiss() }.disabled(busy)
            }
        }
        .padding(24).frame(minWidth: 650, idealWidth: 720).glassSheet()
        .environment(\.layoutDirection, .rightToLeft)
        .interactiveDismissDisabled(busy)
        .alert("راجع قبل الإغلاق", isPresented: $confirming) {
            Button("اطلب الإغلاق", role: .destructive) {
                guard let target = row.snapshot else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(250))
                    await control.stop(target, cpu: row.usage.cpu)
                    refresh()
                }
            }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("\(row.name) — رقم \(row.usage.id)\n" + (advice?.impact ?? "الإغلاق ممكن يقطع شغل جاري.") + "\nهنعيد التحقق من الهوية قبل طلب عادي واحد. مفيش إغلاق بالقوة أو إغلاق لمجموعة عمليات.")
        }
    }
}
