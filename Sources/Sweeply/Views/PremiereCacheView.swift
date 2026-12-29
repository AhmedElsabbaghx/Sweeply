// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct PremiereCacheView: View {
    @StateObject private var scan = ScanCoordinator<PremiereCacheScanner.Summary>()
    @ObservedObject private var exclusions = ScanExclusions.shared

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .premiereCache) {
                Button {
                    Task { await scan.run { PremiereCacheScanner.scan(context: $0) } }
                } label: {
                    Label(scan.report == nil ? AppLanguage.text("افحص الكاش", "Scan cache") : AppLanguage.text("افحص تاني", "Scan again"), systemImage: "magnifyingglass")
                }
                .disabled(scan.isRunning)
            }
            ScanExclusionsView()
            ScanStatusView(scan: scan, compact: true)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    explanation
                    if !scan.scopeChanged, let report = scan.report, report.outcome != .cancelled {
                        result(report)
                    }
                }
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
            }
        }
        .onDisappear { scan.cancel() }
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(AppLanguage.text("المجلد اللي هنفحصه", "Folder to scan"), systemImage: "folder")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text("~/Library/Application Support/Adobe/Common/Media Cache Files")
                .font(.callout.monospaced())
                .environment(\.layoutDirection, .leftToRight)
                .textSelection(.enabled)
            Text(AppLanguage.text("أدوبي ممكن تشارك الكاش ده بين أكتر من برنامج. لو غيّرت مكانه، راجع مكانه الحالي من إعدادات كاش الوسائط في بريمير.", "Adobe may share this cache across apps. If you changed its location, check the current path in Premiere's Media Cache settings."))
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(AppLanguage.text("الفحص بيقيس ملفات الكاش المعروفة. لو شلتها من إعدادات بريمير، البرنامج هيعيد بناء اللي يحتاجه وقت فتح المشروع.", "The scan measures known cache files. When you remove them through Premiere settings, Premiere rebuilds what it needs as projects open."))
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glass(radius: 16)
    }

    private func result(_ report: ScanReport<PremiereCacheScanner.Summary>) -> some View {
        let summary = report.value
        return VStack(alignment: .leading, spacing: 8) {
            switch summary.location {
            case .found:
                Text(report.outcome == .partial ? AppLanguage.text("حجم الكاش اللي اتقرا", "Readable cache size") : AppLanguage.text("حجم الكاش المقاس على الديسك", "Cache size measured on disk"))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(summary.allocatedBytes.bytes)
                    .font(.system(size: 30, weight: .semibold))
                    .monospacedDigit()
                Text(AppLanguage.text("عدد ملفات الكاش اللي ظهرت في الفحص: \(summary.files)", "Cache files found: \(summary.files)"))
                if let date = summary.latestModification {
                    Text(AppLanguage.text("أحدث تعديل بين الملفات: \(date.formatted(.dateTime.year().month().day().hour().minute().locale(AppLanguage.locale)))", "Latest file modification: \(date.formatted(.dateTime.year().month().day().hour().minute().locale(AppLanguage.locale)))"))
                }
                if report.outcome == .partial {
                    Text(AppLanguage.text("الرقم مش إجمالي المجلد. راجع تفاصيل الفحص فوق.", "This is not the entire folder size. Review scan details above."))
                        .foregroundStyle(Theme.warningText)
                }
            case .missing:
                Text(AppLanguage.text("ملقيناش مجلد الكاش الافتراضي.", "Default cache folder not found."))
            case .excluded:
                Text(AppLanguage.text("مجلد الكاش مستثنى من الفحص.", "Cache folder is excluded from scanning."))
            case .unavailable:
                Text(AppLanguage.text("مقدرناش نقيس المجلد. راجع تفاصيل الفحص فوق.", "Could not measure the folder. Review scan details above."))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glass(radius: 16)
    }
}
