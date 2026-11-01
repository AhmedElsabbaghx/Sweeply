import SwiftUI

struct PerformanceCaptureView: View {
    @ObservedObject var capture: PerformanceCapture
    @State private var showEvidence = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            content(at: timeline.date, uptime: ProcessInfo.processInfo.systemUptime)
        }
        .padding(18)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
        .sheet(isPresented: $showEvidence) {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                evidenceSheet(at: timeline.date)
            }
        }
    }

    private func content(at date: Date, uptime: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("قياس البطء قبل وبعد", systemImage: "waveform.path.ecg").font(.headline)
            HStack {
                Picker("مدة القياس", selection: $capture.selectedWindow) {
                    ForEach(PerformanceWindow.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 300)
                .disabled(capture.running)
                Spacer(minLength: 8)
                if capture.running {
                    Button("إلغاء القياس") { capture.cancel() }
                } else {
                    Button("ابدأ قياس \(capture.selectedWindow.title)") { capture.start() }
                }
            }
            if capture.running {
                ProgressView(value: capture.progress(at: uptime))
                    .accessibilityLabel("تقدم وقت القياس")
                if capture.waitingForPreviousRead {
                    Text("بنستنى قراءة القياس السابق تخلص؛ القياس الجديد لسه مابدأش.").font(.caption)
                } else {
                    Text("الوقت \(Int(capture.elapsed(at: uptime))) من \(capture.activeWindow.rawValue) ثانية — عينة \(capture.sampleCount) من \(capture.activeWindow.targetSamples)")
                        .font(.caption).monospacedDigit()
                    if capture.progress(at: uptime) >= 1 {
                        Text("الوقت المخطط خلص؛ بنكمّل آخر قراءة قبل عرض النتيجة.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Text("شغّل نفس المهام أثناء القياسين. البيانات محلية ومؤقتة، والقياس بيكمل لو فتحت أداة تانية داخل التطبيق. عينة البداية لتهيئة القياس.")
                .font(.caption).foregroundStyle(.secondary)
            if capture.cancelled {
                Text("القياس اتلغى؛ العينات الجزئية اتستبعدت. قراءة النظام الجارية ممكن تتأخر في الرجوع، وأي نتيجة معروضة تحت لسه بتاريخها.")
                    .font(.caption).foregroundStyle(Theme.warningText)
            }
            if let failure = capture.failureMessage { Text(failure).font(.caption).foregroundStyle(Theme.warningText) }
            if let report = capture.report {
                Divider()
                Text(capture.running ? "نتيجة قياس سابق؛ مش نتيجة القياس الجاري" : "القياس المعروض")
                    .font(.subheadline.bold())
                Text("فترة مقاسة \(Int(report.duration.rounded())) ثانية — تغطية قراءات المعالج \(Int((report.cpuCoverage * 100).rounded())) في المائة")
                    .font(.caption).monospacedDigit()
                Text(report.capturedAt, format: .dateTime.day().month().hour().minute().second())
                    .font(.caption).foregroundStyle(.secondary)
                if !report.isFresh(at: date) {
                    Text("القياس قديم أو توقيته غير صالح؛ أعده قبل تقييم الحمل الحالي أو تثبيته.").font(.caption).foregroundStyle(Theme.warningText)
                }
                Text(report.summary).font(.callout)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), alignment: .leading)], alignment: .leading, spacing: 6) {
                    Text("متوسط المعالج: \(report.isSufficient ? report.averageCPU.map { String(Int(($0 * 100).rounded())) + "٪" } ?? "غير متاح" : "غير متاح")")
                    Text("التبديل: \(bytes(report.samples.last?.swapBytes))")
                    Text("المضغوط: \(bytes(report.samples.last?.compressedBytes))")
                }.font(.caption).monospacedDigit()
                Text("أعلى حالة حرارة من النظام: \(thermalTitle(report.worstThermalState)). التبديل والمضغوط وحدهم مش قياس لضغط الذاكرة.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("أدلة القياس وحدوده") { showEvidence = true }
                    Button("ثبّت القياس المعروض للمقارنة") { capture.keepBaseline(at: date) }
                        .disabled(capture.running || !report.isSufficient || !report.isFresh(at: date))
                }
                if let baseline = capture.baseline {
                    Divider()
                    Text("القياس الأول: \(Int(baseline.duration.rounded())) ثانية").font(.subheadline.bold())
                    Text(baseline.capturedAt, format: .dateTime.day().month().hour().minute().second())
                        .font(.caption).foregroundStyle(.secondary)
                    if baseline.capturedAt == report.capturedAt {
                        Text(date.timeIntervalSince(baseline.capturedAt) > 1800
                             ? "وقت المقارنة فات؛ اعمل قياس أول جديد قبل المقارنة."
                             : "نفّذ خطوة مناسبة ثم أعد القياس بنفس المدة. اختلاف المهام يؤثر على المقارنة.")
                            .font(.callout)
                    } else {
                        Text(PerformanceReport.comparison(before: baseline, after: report, now: date)).font(.callout)
                    }
                    Button("امسح القياس الأول المؤقت") { capture.clearBaseline() }
                }
            }
        }
    }

    private func evidenceSheet(at date: Date) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("أدلة القياس وحدوده").font(.title2.bold())
                Spacer()
                Button("تم") { showEvidence = false }.keyboardShortcut(.cancelAction)
            }
            Divider()
            KeyboardScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let report = capture.report {
                        Text(report.capturedAt, format: .dateTime.day().month().hour().minute().second())
                        if capture.running { Text("دي نتيجة القياس السابق؛ القياس الجديد لسه جاري.").foregroundStyle(Theme.warningText) }
                        if !report.isFresh(at: date) {
                            Text("بيانات تاريخية؛ لا تصف الحمل الحالي.").foregroundStyle(Theme.warningText)
                        }
                        Text("اللي اتقاس").font(.headline)
                        if !report.isSufficient { Text("تغطية المعالج أو التوقيت مش كفاية؛ المتوسط مش متاح للتقييم.").foregroundStyle(Theme.warningText) }
                        ForEach(report.evidenceFacts, id: \.self) { Text($0) }
                        Text("حدود النتيجة").font(.headline)
                        ForEach(report.evidenceLimitations, id: \.self) { Text($0).foregroundStyle(.secondary) }
                    } else { Text("مفيش نتيجة مكتملة للعرض.") }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
        }
        .padding(24)
        .frame(width: 560, height: 420)
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func bytes(_ value: Int64?) -> String {
        guard let value, value >= 0 else { return "غير متاح" }
        return value.bytes
    }

    private func thermalTitle(_ value: Int?) -> String {
        guard let value, (0...3).contains(value) else { return "غير متاحة" }
        return ["طبيعية", "متوسطة", "مرتفعة", "حرجة"][value]
    }
}
