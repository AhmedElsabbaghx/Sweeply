import AppKit
import SwiftUI

struct HostsComparisonView: View {
    let appName: String
    @Environment(\.dismiss) private var dismiss
    @State private var before: URL?
    @State private var after: URL?
    @State private var report: HostsComparison?
    @State private var errorMessage: String?
    @State private var comparing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("مراجعة تغييرات الاتصال").font(.title2.bold())
            Text("اختار نسختين محفوظتين من ملف أسماء المضيفين، واحدة قبل تثبيت \(appName) وواحدة بعده. المقارنة بتعرض فرق السطور، ومين عمل التغيير محتاج دليل مستقل. المراجعة للقراءة فقط.")
                .foregroundStyle(.secondary)
            snapshotButton("اختار نسخة قبل التثبيت", selection: $before)
            snapshotButton("اختار نسخة بعد التثبيت", selection: $after)
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Theme.warningText)
            }
            if let report {
                if report.added.count == 0 && report.removed.count == 0 {
                    Text("مفيش سطور اتضافت أو اتشالت بين النسختين.")
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            changes("سطور اتضافت في النسخة الأحدث", report.added)
                            changes("سطور اتشالت في النسخة الأحدث", report.removed)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 260)
                }
            }
            HStack {
                Button("اقفل") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if comparing { ProgressView().controlSize(.small) }
                Button("قارن النسختين", action: compare)
                    .keyboardShortcut(.defaultAction)
                    .disabled(comparing || before == nil || after == nil || before == after)
            }
        }
        .padding(24)
        .frame(width: 540)
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func snapshotButton(_ title: String, selection: Binding<URL?>) -> some View {
        HStack {
            Button(title) {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = false
                panel.resolvesAliases = false
                if panel.runModal() == .OK, let url = panel.url {
                    selection.wrappedValue = url.standardizedFileURL
                    report = nil
                    errorMessage = nil
                }
            }
            .disabled(comparing)
            if let url = selection.wrappedValue {
                Text(url.path).lineLimit(1).truncationMode(.middle)
                    .environment(\.layoutDirection, .leftToRight)
                    .help(url.path)
            }
        }
    }

    @ViewBuilder
    private func changes(_ title: String, _ changes: HostsComparison.Changes) -> some View {
        if changes.count > 0 {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(title) (\(changes.count))").font(.headline)
                ForEach(changes.preview.indices, id: \.self) { index in
                    Text(verbatim: changes.preview[index])
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(2)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .environment(\.layoutDirection, .leftToRight)
                }
                if changes.count > changes.preview.count {
                    Text("معروض أول \(changes.preview.count) سطر من المجموعة.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func compare() {
        guard let before, let after, before != after, !comparing else { return }
        comparing = true
        report = nil
        errorMessage = nil
        Task {
            defer { comparing = false }
            do {
                report = try await Task.detached(priority: .userInitiated) {
                    try HostsComparison.compare(before: before, after: after)
                }.value
            } catch HostsComparison.ReadError.tooLarge {
                errorMessage = "حجم إحدى النسختين أكبر من الحد المسموح للمقارنة (٦٤ كيلوبايت)."
            } catch HostsComparison.ReadError.invalidText {
                errorMessage = "إحدى النسختين فيها بيانات غير نصية أو ترميز غير مدعوم."
            } catch {
                errorMessage = "مقدرناش نقرا إحدى النسختين. اختار ملفًا عاديًا وثابتًا وجرّب تاني."
            }
        }
    }
}
