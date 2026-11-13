import SwiftUI
import AppKit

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
                        Text(scope.map { "\($0): \(title)" } ?? title).font(.headline)
                        if !compact { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 12)
                    if scan.isRunning {
                        Button(scan.isCancelling ? "بوقف الفحص…" : "إلغاء الفحص") { scan.cancel() }
                            .disabled(scan.isCancelling)
                    } else if let date = scan.report?.finishedAt {
                        Text(date, format: .dateTime.year().month().day().hour().minute()).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if scan.isRestored {
                    Text("الاختيار مقفول لأن دي نتيجة محفوظة والملفات ممكن تكون اتغيّرت. اضغط «افحص من جديد عشان تختار»؛ الفحص وحده مش بينقل أي ملف.")
                        .font(.callout).foregroundStyle(Theme.warningText)
                }
                if scan.scopeChanged {
                    Text("الاستثناءات اتغيّرت بعد الفحص؛ افحص تاني قبل التنفيذ.").font(.callout).foregroundStyle(Theme.warningText)
                }
                if let message = scan.persistenceMessage { Text(message).font(.caption).foregroundStyle(Theme.warningText) }
                if scan.isRunning || scan.report != nil {
                    Button { showCoverage = true } label: {
                        Label("حدود الفحص", systemImage: "list.bullet.rectangle").font(.callout)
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
                Label("حدود الفحص", systemImage: "list.bullet.rectangle")
                    .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("تم") { showCoverage = false }.keyboardShortcut(.cancelAction)
            }
            Divider()
            KeyboardScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        heading("نطاق الفحص")
                        Text(scope.map { "\($0): \(title)" } ?? title).font(.callout)
                        if let date = scan.report?.finishedAt {
                            Text(date, format: .dateTime.year().month().day().hour().minute())
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let recorded = scan.progress.coverageScope {
                            Text(recorded.description).font(.callout)
                            if !recorded.paths.isEmpty { Text("المسارات المحددة للفحص").font(.caption.bold()) }
                            ForEach(Array(recorded.paths.enumerated()), id: \.offset) { _, path in
                                pathLabel(path)
                            }
                            if recorded.totalPaths > recorded.paths.count {
                                Text("ظاهر \(recorded.paths.count) من \(recorded.totalPaths) مسار.").font(.caption)
                            }
                        } else {
                            Text(scan.isRunning
                                 ? "تفاصيل النطاق هتظهر أول ما الفحص يبدأ القراءة."
                                 : "تفاصيل النطاق مش متسجلة للنتيجة دي. افحص من جديد عشان تشوفها.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Text("عناصر راجعها الفحص: \(scan.progress.inspected)").font(.callout)
                        if let policy = scan.coverageExclusions, !policy.paths.isEmpty {
                            DisclosureGroup("المسارات المستثناة وقت الفحص") {
                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(policy.paths.prefix(20), id: \.self) { pathLabel($0) }
                                    if policy.paths.count > 20 { Text("ظاهر أول ٢٠ مسار من الاستثناءات.").font(.caption) }
                                }
                            }.font(.callout)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        heading("تأثير الحدود على النتيجة")
                        Text(impact).font(.callout)
                        ForEach(coverageNotes, id: \.self) { note in
                            Text(note).font(.callout).foregroundStyle(Theme.warningText)
                        }
                        if scan.scopeChanged {
                            Text("الاستثناءات اتغيّرت بعد الفحص. اعمل فحص جديد قبل التنفيذ.")
                                .font(.callout).foregroundStyle(Theme.warningText)
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        heading("مشاكل القراءة المسجّلة")
                        Text(scan.progress.issueCount == 0 ? "مفيش مشاكل قراءة اتسجلت." : "عدد المشاكل المسجّلة: \(scan.progress.issueCount)")
                            .font(.callout)
                        if scan.progress.hasPermissionIssues {
                            Text(scan.progress.permissionIssueCount.map { "مشاكل متعلقة بإذن القراءة: \($0)" }
                                 ?? "فيه مشاكل متعلقة بإذن القراءة ضمن التفاصيل الظاهرة.")
                                .font(.callout)
                            Text("الوصول الكامل للقرص اختياري. ممكن يساعد في قراءة بعض الأماكن اللي النظام بيحميها. لو اخترت تفعّله، اعمل فحص جديد عشان تظهر نتيجة محدثة. بعض المشاكل ليها أسباب تانية.")
                                .font(.callout).foregroundStyle(.secondary)
                            Button("افتح إعدادات صلاحيات القراءة") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                        }
                        ForEach(scan.progress.issues) { issue in
                            VStack(alignment: .leading, spacing: 3) {
                                Label(issue.title, systemImage: issue.kind == .permission ? "lock.fill" : "exclamationmark.circle")
                                    .font(.callout.bold())
                                pathLabel(issue.url.path)
                                Text(issue.message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            }.accessibilityElement(children: .combine)
                        }
                        if scan.progress.issueCount > scan.progress.issues.count {
                            Text("ظاهر أول \(scan.progress.issues.count) مشكلة من \(scan.progress.issueCount).")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(24).frame(width: 600, height: 460)
        .glassSheet()
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.headline).accessibilityAddTraits(.isHeader)
    }

    private func pathLabel(_ path: String) -> some View {
        Text(path).font(.caption).foregroundStyle(.secondary)
            .environment(\.layoutDirection, .leftToRight)
            .textSelection(.enabled).lineLimit(2).truncationMode(.middle).help(path)
    }

    private var impact: String {
        if scan.isRunning { return "الفحص لسه شغّال. الأرقام مؤقتة لحد ما يخلص." }
        if scan.report?.outcome == .cancelled { return "الفحص اتوقف قبل ما يكمل. النتيجة دي مش متاحة للتنظيف." }
        let coverage = scan.report?.outcome == .partial
            ? "النتيجة بتغطي الجزء اللي اتقرا بس. ممكن تكون فيه ملفات أو أحجام إضافية في الأماكن اللي تعذّر قراءتها."
            : "النتيجة تخص الأماكن وقواعد البحث دي. الاستثناءات والأماكن خارج النطاق مش داخلة في الأرقام."
        return scan.isRestored ? "دي نتيجة محفوظة من فحص سابق. اعمل فحص جديد قبل اختيار ملفات للتنظيف. " + coverage : coverage
    }

    private var title: String {
        if scan.isRestored { return "آخر نتيجة محفوظة — مش قراءة حالية" }
        if scan.isCancelling { return "بنوقف الفحص بأمان" }
        if scan.isRunning { return scan.progress.phase }
        switch scan.report?.outcome {
        case .completed: return "الفحص اكتمل في الأماكن المحددة"
        case .partial: return "الفحص جزئي — فيه أماكن مقدرناش نقراها"
        case .cancelled: return "الفحص اتلغى"
        case nil: return "جاهز للفحص"
        }
    }

    private var subtitle: String {
        if scan.isCancelling { return "مستنيين عملية القراءة الحالية تقف؛ مفيش ملفات بتتشال." }
        if scan.isRunning { return "راجعنا \(scan.progress.inspected) عنصر حتى الآن. المدة بتعتمد على عدد الملفات وسرعة الديسك." }
        switch scan.report?.outcome {
        case .cancelled: return "النتائج غير المكتملة مش متاحة للتنظيف. تقدر تبدأ فحص جديد."
        case .partial: return "النتائج بتغطي اللي اتقرا بس. مفيش عناصر مختارة تلقائيًا؛ راجع التفاصيل قبل الاختيار."
        default: return "راجعنا \(scan.progress.inspected) عنصر. النتيجة تخص النطاق اللي اتفحص؛ راجع التفاصيل قبل اتخاذ قرار."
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
