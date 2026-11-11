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
                    Label(scan.report == nil ? "افحص الكاش" : "افحص تاني", systemImage: "magnifyingglass")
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
            Label("المجلد اللي هنفحصه", systemImage: "folder")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text("~/Library/Application Support/Adobe/Common/Media Cache Files")
                .font(.callout.monospaced())
                .environment(\.layoutDirection, .leftToRight)
                .textSelection(.enabled)
            Text("أدوبي ممكن تشارك الكاش ده بين أكتر من برنامج. لو غيّرت مكانه، راجع مكانه الحالي من إعدادات كاش الوسائط في بريمير.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("الفحص بيقيس ملفات الكاش المعروفة. لو شلتها من إعدادات بريمير، البرنامج هيعيد بناء اللي يحتاجه وقت فتح المشروع.")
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
                Text(report.outcome == .partial ? "حجم الكاش اللي اتقرا" : "حجم الكاش المقاس على الديسك")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(summary.allocatedBytes.bytes)
                    .font(.system(size: 30, weight: .semibold))
                    .monospacedDigit()
                Text("عدد ملفات الكاش اللي ظهرت في الفحص: \(summary.files)")
                if let date = summary.latestModification {
                    Text("أحدث تعديل بين الملفات: \(date.formatted(date: .abbreviated, time: .shortened))")
                }
                if report.outcome == .partial {
                    Text("الرقم مش إجمالي المجلد. راجع تفاصيل الفحص فوق.")
                        .foregroundStyle(Theme.warningText)
                }
            case .missing:
                Text("ملقيناش مجلد الكاش الافتراضي.")
            case .excluded:
                Text("مجلد الكاش مستثنى من الفحص.")
            case .unavailable:
                Text("مقدرناش نقيس المجلد. راجع تفاصيل الفحص فوق.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glass(radius: 16)
    }
}
