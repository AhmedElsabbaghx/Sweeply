import SwiftUI
import AppKit

struct ScanStatusView<Value>: View {
    @ObservedObject var scan: ScanCoordinator<Value>
    @ObservedObject private var exclusions = ScanExclusions.shared
    @State private var showIssues = false

    var body: some View {
        if scan.isRunning || scan.report != nil || scan.persistenceMessage != nil {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    if scan.isRunning { ProgressView().controlSize(.small) }
                    else { Image(systemName: symbol).foregroundStyle(tint) }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.headline)
                        Text(subtitle).font(.callout).foregroundStyle(.secondary)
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
                    Text("نتيجة محفوظة للمراجعة فقط؛ الاختيارات متصفّرة والتنظيف متوقف لحد فحص جديد.")
                        .font(.callout).foregroundStyle(.orange)
                }
                if scan.scopeChanged {
                    Text("الاستثناءات اتغيّرت بعد الفحص؛ افحص تاني قبل التنفيذ.").font(.callout).foregroundStyle(.orange)
                }
                if let message = scan.persistenceMessage { Text(message).font(.caption).foregroundStyle(.orange) }
                if scan.progress.issueCount > 0 {
                    DisclosureGroup(isExpanded: $showIssues) {
                        ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(scan.progress.issues) { issue in
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: issue.kind == .permission ? "lock.fill" : "exclamationmark.circle")
                                        .foregroundStyle(.secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(issue.title).font(.callout).help(issue.message)
                                        Text(issue.url.path).font(.caption).foregroundStyle(.secondary)
                                            .environment(\.layoutDirection, .leftToRight)
                                            .textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                                    }
                                }
                            }
                            if scan.progress.issueCount > scan.progress.issues.count {
                                Text("بنعرض أول \(scan.progress.issues.count) مشكلة من \(scan.progress.issueCount).")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if scan.progress.issues.contains(where: { $0.kind == .permission }) {
                            Button("افتح إعدادات صلاحيات القراءة") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            }
                        }
                        .padding(.top, 8)
                        }
                        .frame(height: min(220, CGFloat(scan.progress.issues.count * 65 + 56)))
                    } label: {
                        Text("تفاصيل \(scan.progress.issueCount) مشكلة أثناء الفحص").font(.callout)
                    }
                }
            }
            .padding(16)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(tint.opacity(0.25)))
            .padding(.horizontal, 20).padding(.vertical, 12)
            // Fills before sibling lists without a fixed height, which inflates the split view's fitting size.
            .layoutPriority(1)
        }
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
