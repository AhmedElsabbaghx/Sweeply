// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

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
            Text(AppLanguage.text("مراجعة تغييرات الاتصال", "Review connectivity changes")).font(.title2.bold())
            Text(AppLanguage.text("اختار نسختين محفوظتين من ملف أسماء المضيفين، واحدة قبل تثبيت \(appName) وواحدة بعده. المقارنة بتعرض فرق السطور، ومين عمل التغيير محتاج دليل مستقل. المراجعة للقراءة فقط.", "Choose two saved hosts files, one from before installing \(appName) and one from after. The comparison shows changed lines. Identifying who made the changes requires separate evidence. This review is read-only."))
                .foregroundStyle(.secondary)
            snapshotButton(AppLanguage.text("اختار نسخة قبل التثبيت", "Choose before-installation copy"), selection: $before)
            snapshotButton(AppLanguage.text("اختار نسخة بعد التثبيت", "Choose after-installation copy"), selection: $after)
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Theme.warningText)
            }
            if let report {
                if report.added.count == 0 && report.removed.count == 0 {
                    Text(AppLanguage.text("مفيش سطور اتضافت أو اتشالت بين النسختين.", "No lines were added or removed between these copies."))
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            changes(AppLanguage.text("سطور اتضافت في النسخة الأحدث", "Lines added in the newer copy"), report.added)
                            changes(AppLanguage.text("سطور اتشالت في النسخة الأحدث", "Lines removed in the newer copy"), report.removed)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 260)
                }
            }
            HStack {
                Button(AppLanguage.text("اقفل", "Close")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if comparing { ProgressView().controlSize(.small) }
                Button(AppLanguage.text("قارن النسختين", "Compare copies"), action: compare)
                    .keyboardShortcut(.defaultAction)
                    .disabled(comparing || before == nil || after == nil || before == after)
            }
        }
        .padding(24)
        .frame(width: 540)
        .environment(\.layoutDirection, AppLanguage.layoutDirection)
    }

    private func snapshotButton(_ title: String, selection: Binding<URL?>) -> some View {
        HStack {
            Button(title) {
                let panel = NSOpenPanel()
                panel.prompt = AppLanguage.text("اختار", "Choose")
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
                    Text(AppLanguage.text("معروض أول \(changes.preview.count) سطر من المجموعة.", "Showing the first \(changes.preview.count) lines in this group."))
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
                errorMessage = AppLanguage.text("حجم إحدى النسختين أكبر من الحد المسموح للمقارنة (64 كيلوبايت).", "A copy exceeds the comparison limit of 64 KB.")
            } catch HostsComparison.ReadError.invalidText {
                errorMessage = AppLanguage.text("إحدى النسختين فيها بيانات غير نصية أو ترميز غير مدعوم.", "A copy contains non-text data or an unsupported encoding.")
            } catch {
                errorMessage = AppLanguage.text("مقدرناش نقرا إحدى النسختين. اختار ملفًا عاديًا وثابتًا وجرّب تاني.", "Could not read a copy. Choose a stable regular file and try again.")
            }
        }
    }
}
