// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import AppKit

extension DiskAccess {
    @MainActor static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
    }
}

struct ScanStatusView<Value>: View {
    @ObservedObject var scan: ScanCoordinator<Value>
    /// Names what was scanned when a pane shows more than one status.
    var scope: String? = nil
    /// Drops the explanation so a secondary status doesn't squeeze the list at small sizes.
    var compact = false
    var coverageNotes: [String] = []
    @ObservedObject private var exclusions = ScanExclusions.shared
    @State private var showCoverage = false

    var body: some View {
        if scan.isRunning || scan.report != nil || scan.persistenceMessage != nil {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    if scan.isRunning { ProgressView().controlSize(.small) }
                    else { Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true) }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(scope.map { AppLanguage.localized($0) + ": " + title } ?? title).font(.headline)
                        if !compact { Text(AppLanguage.localized(subtitle)).font(.callout).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 12)
                    if scan.isRunning {
                        Button(scan.isCancelling ? AppLanguage.text("بوقف الفحص…", "Cancelling scan…") : AppLanguage.text("إلغاء الفحص", "Cancel scan")) { scan.cancel() }
                            .disabled(scan.isCancelling)
                    } else if let date = scan.report?.finishedAt {
                        Text(date, format: .dateTime.year().month().day().hour().minute().locale(AppLanguage.locale)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if scan.isRestored {
                    Text(AppLanguage.text("الاختيار مقفول لأن دي نتيجة محفوظة والملفات ممكن تكون اتغيّرت. اضغط «افحص من جديد عشان تختار»؛ الفحص وحده مش بينقل أي ملف.", "These saved results may no longer match the files. Choose Scan again to select. Scanning alone does not move files."))
                        .font(.callout).foregroundStyle(Theme.warningText)
                }
                if scan.scopeChanged {
                    Text(AppLanguage.text("الاستثناءات اتغيّرت بعد الفحص؛ افحص تاني قبل التنفيذ.", "Exclusions changed after scanning. Scan again before taking action.")).font(.callout).foregroundStyle(Theme.warningText)
                }
                if let message = scan.persistenceMessage { Text(AppLanguage.localized(message)).font(.caption).foregroundStyle(Theme.warningText) }
                if scan.isRunning || scan.report != nil {
                    HStack(spacing: 18) {
                        Button { showCoverage = true } label: {
                            Label(AppLanguage.text("حدود الفحص", "Scan Limits"), systemImage: "list.bullet.rectangle").font(.callout)
                        }
                        // The one step that turns a partial scan into a complete one.
                        if !compact, scan.report?.outcome == .partial, scan.progress.hasPermissionIssues, !DiskAccess.full {
                            Button { DiskAccess.openSettings() } label: {
                                Label(AppLanguage.text("خلّي Sweeply يقرا كل الأماكن", "Let Sweeply read every location"), systemImage: "lock.open").font(.callout)
                            }
                            .help(AppLanguage.text("هيفتح صفحة Full Disk Access في إعدادات النظام. فعّل Sweeply هناك وبعدين افحص تاني.", "Opens Full Disk Access in System Settings. Turn Sweeply on there, then scan again."))
                        }
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(16)
            .glass(radius: 16, tint: scan.report?.outcome == .partial ? tint : nil)
            .padding(.horizontal, 20).padding(.vertical, 12)
            // Fills before sibling lists without a fixed height, which inflates the split view's fitting size.
            .layoutPriority(1)
            .sheet(isPresented: $showCoverage) { coverageSheet }
        }
    }

    private var coverageSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(AppLanguage.text("حدود الفحص", "Scan Limits"), systemImage: "list.bullet.rectangle")
                    .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(AppLanguage.text("تم", "Done")) { showCoverage = false }.keyboardShortcut(.cancelAction)
            }
            Divider()
            KeyboardScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        heading(AppLanguage.text("نطاق الفحص", "Scan scope"))
                        Text(scope.map { AppLanguage.localized($0) + ": " + title } ?? title).font(.callout)
                        if let date = scan.report?.finishedAt {
                            Text(date, format: .dateTime.year().month().day().hour().minute().locale(AppLanguage.locale))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let recorded = scan.progress.coverageScope {
                            Text(AppLanguage.localized(recorded.description)).font(.callout)
                            if !recorded.paths.isEmpty { Text(AppLanguage.text("المسارات المحددة للفحص", "Locations selected for scanning")).font(.caption.bold()) }
                            ForEach(Array(recorded.paths.enumerated()), id: \.offset) { _, path in
                                pathLabel(path)
                            }
                            if recorded.totalPaths > recorded.paths.count {
                                Text(AppLanguage.text("ظاهر \(recorded.paths.count) من \(recorded.totalPaths) مسار.", "Showing \(recorded.paths.count) of \(recorded.totalPaths) paths.")).font(.caption)
                            }
                        } else {
                            Text(scan.isRunning
                                 ? AppLanguage.text("تفاصيل النطاق هتظهر أول ما الفحص يبدأ القراءة.", "Scope details appear once reading starts.")
                                 : AppLanguage.text("تفاصيل النطاق مش متسجلة للنتيجة دي. افحص من جديد عشان تشوفها.", "Scope details were not recorded for this result. Scan again to see them."))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Text(AppLanguage.text("عناصر راجعها الفحص: \(AppLanguage.number(scan.progress.inspected))", "Items inspected: \(AppLanguage.number(scan.progress.inspected))")).font(.callout)
                        if let policy = scan.coverageExclusions, !policy.paths.isEmpty {
                            DisclosureGroup(AppLanguage.text("المسارات المستثناة وقت الفحص", "Paths excluded when scanned")) {
                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(policy.paths.prefix(20), id: \.self) { pathLabel($0) }
                                    if policy.paths.count > 20 { Text(AppLanguage.text("ظاهر أول 20 مسار من الاستثناءات.", "Showing the first 20 excluded paths.")).font(.caption) }
                                }
                            }.font(.callout)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        heading(AppLanguage.text("تأثير الحدود على النتيجة", "How limits affect the result"))
                        Text(impact).font(.callout)
                        ForEach(coverageNotes, id: \.self) { note in
                            Text(AppLanguage.localized(note)).font(.callout).foregroundStyle(Theme.warningText)
                        }
                        if scan.scopeChanged {
                            Text(AppLanguage.text("الاستثناءات اتغيّرت بعد الفحص. اعمل فحص جديد قبل التنفيذ.", "Exclusions changed after scanning. Scan again before taking action."))
                                .font(.callout).foregroundStyle(Theme.warningText)
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        heading(AppLanguage.text("مشاكل القراءة المسجّلة", "Recorded reading problems"))
                        Text(scan.progress.issueCount == 0 ? AppLanguage.text("مفيش مشاكل قراءة اتسجلت.", "No reading problems recorded.") : AppLanguage.text("عدد المشاكل المسجّلة: \(scan.progress.issueCount)", "Recorded problems: \(scan.progress.issueCount)"))
                            .font(.callout)
                        if scan.progress.hasPermissionIssues {
                            Text(scan.progress.permissionIssueCount.map { AppLanguage.text("مشاكل متعلقة بإذن القراءة: \($0)", "Reading-permission problems: \($0)") }
                                 ?? AppLanguage.text("فيه مشاكل متعلقة بإذن القراءة ضمن التفاصيل الظاهرة.", "The displayed details include reading-permission problems."))
                                .font(.callout)
                            Text(AppLanguage.text("الوصول الكامل للقرص اختياري. ممكن يساعد في قراءة بعض الأماكن اللي النظام بيحميها. لو اخترت تفعّله، اعمل فحص جديد عشان تظهر نتيجة محدثة. بعض المشاكل ليها أسباب تانية.", "Full Disk Access is optional and may help read some protected locations. If you enable it, scan again to refresh results. Some problems have other causes."))
                                .font(.callout).foregroundStyle(.secondary)
                            Button(AppLanguage.text("افتح إعدادات صلاحيات القراءة", "Open read-access settings")) {
                                DiskAccess.openSettings()
                            }
                        }
                        ForEach(scan.progress.issues) { issue in
                            VStack(alignment: .leading, spacing: 3) {
                                Label(issue.title, systemImage: issue.kind == .permission ? "lock.fill" : "exclamationmark.circle")
                                    .font(.callout.bold())
                                pathLabel(issue.url.path)
                                Text(AppLanguage.localized(issue.message)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            }.accessibilityElement(children: .combine)
                        }
                        if scan.progress.issueCount > scan.progress.issues.count {
                            Text(AppLanguage.text("ظاهر أول \(scan.progress.issues.count) مشكلة من \(scan.progress.issueCount).", "Showing the first \(scan.progress.issues.count) of \(scan.progress.issueCount) problems."))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(24).frame(width: 600, height: 460)
        .glassSheet()
        .environment(\.layoutDirection, AppLanguage.layoutDirection)
    }

    private func heading(_ title: String) -> some View {
        Text(AppLanguage.localized(title)).font(.headline).accessibilityAddTraits(.isHeader)
    }

    private func pathLabel(_ path: String) -> some View {
        Text(path).font(.caption).foregroundStyle(.secondary)
            .environment(\.layoutDirection, .leftToRight)
            .textSelection(.enabled).lineLimit(2).truncationMode(.middle).help(path)
    }

    private var impact: String {
        if scan.isRunning { return AppLanguage.text("الفحص لسه شغّال. الأرقام مؤقتة لحد ما يخلص.", "The scan is running. Counts are provisional until it finishes.") }
        if scan.report?.outcome == .cancelled { return AppLanguage.text("الفحص اتوقف قبل ما يكمل. النتيجة دي مش متاحة للتنظيف.", "The scan stopped early. These results cannot be used for cleanup.") }
        let coverage = scan.report?.outcome == .partial
            ? AppLanguage.text("النتيجة بتغطي الجزء اللي اتقرا بس. ممكن تكون فيه ملفات أو أحجام إضافية في الأماكن اللي تعذّر قراءتها.", "Results cover only what was readable. Additional files or sizes may exist in unreadable locations.")
            : AppLanguage.text("النتيجة تخص الأماكن وقواعد البحث دي. الاستثناءات والأماكن خارج النطاق مش داخلة في الأرقام.", "Results apply to these locations and search rules. Exclusions and locations outside this scope are not included.")
        return scan.isRestored ? AppLanguage.text("دي نتيجة محفوظة من فحص سابق. اعمل فحص جديد قبل اختيار ملفات للتنظيف. ", "Saved result from an earlier scan. Scan again before selecting files to clean. ") + coverage : coverage
    }

    private var title: String {
        if scan.isRestored { return AppLanguage.text("آخر نتيجة محفوظة — مش قراءة حالية", "Last saved result — not a current reading") }
        if scan.isCancelling { return AppLanguage.text("بنوقف الفحص بأمان", "Stopping scan safely") }
        if scan.isRunning { return AppLanguage.localized(scan.progress.phase) }
        switch scan.report?.outcome {
        case .completed: return AppLanguage.text("الفحص اكتمل في الأماكن المحددة", "Scan complete within selected locations")
        case .partial: return AppLanguage.text("الفحص جزئي — فيه أماكن مقدرناش نقراها", "Partial scan — some locations could not be read")
        case .cancelled: return AppLanguage.text("الفحص اتلغى", "Scan cancelled")
        case nil: return AppLanguage.text("جاهز للفحص", "Ready to scan")
        }
    }

    private var subtitle: String {
        if scan.isCancelling { return AppLanguage.text("مستنيين عملية القراءة الحالية تقف؛ مفيش ملفات بتتشال.", "Waiting for the current read to stop. No files are being removed.") }
        if scan.isRunning { return AppLanguage.text("راجعنا \(AppLanguage.items(scan.progress.inspected)) حتى الآن. المدة بتعتمد على عدد الملفات وسرعة الديسك.", "\(AppLanguage.items(scan.progress.inspected)) inspected so far. Duration depends on file count and disk speed.") }
        switch scan.report?.outcome {
        case .cancelled: return AppLanguage.text("النتائج غير المكتملة مش متاحة للتنظيف. تقدر تبدأ فحص جديد.", "Incomplete results cannot be used for cleanup. You can start a new scan.")
        case .partial: return AppLanguage.text("النتائج بتغطي اللي اتقرا بس. مفيش عناصر مختارة تلقائيًا؛ راجع التفاصيل قبل الاختيار.", "Results cover only what was readable. Nothing is selected automatically. Review details before choosing.")
        default: return AppLanguage.text("راجعنا \(AppLanguage.items(scan.progress.inspected)). النتيجة تخص النطاق اللي اتفحص؛ راجع التفاصيل قبل اتخاذ قرار.", "Inspected \(AppLanguage.items(scan.progress.inspected)) within the scanned scope. Review details before deciding.")
        }
    }

    private var symbol: String {
        switch scan.report?.outcome {
        case .partial: "exclamationmark.triangle.fill"
        case .cancelled: "stop.circle"
        default: "checkmark.circle.fill"
        }
    }
    private var tint: Color { scan.report?.outcome == .partial ? .orange : Theme.accent }
}
