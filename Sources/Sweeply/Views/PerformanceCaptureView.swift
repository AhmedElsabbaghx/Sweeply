import SwiftUI

struct PerformanceCaptureView: View {
    @ObservedObject var capture: PerformanceCapture
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("قياس البطء قبل وبعد", systemImage: "waveform.path.ecg").font(.headline)
                Spacer()
                if capture.running {
                    ProgressView().controlSize(.small)
                    Text("عينة \(capture.sampleCount) من ٧").font(.caption).monospacedDigit()
                    Button("إلغاء") { capture.cancel() }
                } else {
                    Button(capture.report == nil ? "قِس لمدة ١٢ ثانية" : "أعد القياس") { capture.start() }
                }
            }
            Text("شغّل نفس المهام أثناء القياسين. القياس محلي ومؤقت، وبيكمل لو فتحت أداة تانية داخل التطبيق.")
                .font(.caption).foregroundStyle(.secondary)
            if capture.cancelled {
                Text("القياس اتلغى؛ العينات الجزئية اتستبعدت، وأي نتيجة سابقة تحت لسه بتاريخها.").font(.caption).foregroundStyle(.orange)
            }
            if let report = capture.report {
                Text(report.summary).fixedSize(horizontal: false, vertical: true)
                if !report.isFresh(at: Date()) {
                    Text("القياس قديم؛ أعده قبل تقييم الحمل الحالي.").font(.caption).foregroundStyle(.orange)
                }
                Text(report.capturedAt, format: .dateTime.hour().minute().second()).font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 20) {
                    Text("متوسط المعالج: \(report.averageCPU.map { String(Int(($0 * 100).rounded())) + "٪" } ?? "غير متاح")")
                    Text("التبديل: \(report.samples.last?.swapBytes.map { $0.bytes } ?? "غير متاح")")
                    Text("المضغوط: \(report.samples.last?.compressedBytes.map { $0.bytes } ?? "غير متاح")")
                }.font(.caption).monospacedDigit()
                let thermal = report.samples.compactMap(\.thermal).max()
                Text("حالة الحرارة أثناء القياس: \(thermal.map { ["طبيعية", "متوسطة", "مرتفعة", "حرجة"][$0] } ?? "غير متاحة"). كمية التبديل والذاكرة المضغوطة وحدها مش تشخيص لضغط الذاكرة.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("ثبّت القياس للمقارنة") { capture.keepBaseline() }.disabled(capture.running || !report.isSufficient)
                if let baseline = capture.baseline {
                    if baseline.capturedAt == report.capturedAt {
                        Text("القياس الأول محفوظ مؤقتًا. نفّذ خطوة مناسبة ثم ارجع وأعد القياس.").font(.callout)
                    } else { Text(PerformanceReport.comparison(before: baseline, after: report)).font(.callout) }
                }
            }
        }
        .padding(18).background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
    }
}
