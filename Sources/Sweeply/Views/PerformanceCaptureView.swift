// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct PerformanceCaptureView: View {
    @ObservedObject var capture: PerformanceCapture
    @State private var showEvidence = false
    @State private var visible = false

    var body: some View {
        TimelineView(PausableSecondSchedule(paused: !visible)) { timeline in
            content(at: timeline.date, uptime: ProcessInfo.processInfo.systemUptime)
        }
        .padding(18)
        .glass(radius: 14)
        .onWindowVisibilityChange { visible = $0 }
        .sheet(isPresented: $showEvidence) {
            TimelineView(PausableSecondSchedule(paused: !visible)) { timeline in
                evidenceSheet(at: timeline.date)
            }
        }
    }

    private func content(at date: Date, uptime: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(AppLanguage.text("قياس البطء قبل وبعد", "Measure performance before and after"), systemImage: "waveform.path.ecg").font(.headline)
            HStack {
                Picker(AppLanguage.text("مدة القياس", "Measurement duration"), selection: $capture.selectedWindow) {
                    ForEach(PerformanceWindow.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .disabled(capture.running)
                Spacer(minLength: 8)
                if capture.running {
                    Button(AppLanguage.text("إلغاء القياس", "Cancel measurement")) { capture.cancel() }
                } else {
                    Button(AppLanguage.text("ابدأ قياس \(capture.selectedWindow.title)", "Start \(capture.selectedWindow.rawValue)-second measurement")) { capture.start() }
                }
            }
            if capture.running {
                ProgressView(value: capture.progress(at: uptime))
                    .accessibilityLabel(AppLanguage.text("تقدم وقت القياس", "Measurement progress"))
                if capture.waitingForPreviousRead {
                    Text(AppLanguage.text("بنستنى قراءة القياس السابق تخلص؛ القياس الجديد لسه مابدأش.", "Waiting for the previous reading to finish. The new measurement has not started.")).font(.caption)
                } else {
                    Text(AppLanguage.text("الوقت \(Int(capture.elapsed(at: uptime))) من \(capture.activeWindow.rawValue) ثانية — عينة \(capture.sampleCount) من \(capture.activeWindow.targetSamples)", "\(Int(capture.elapsed(at: uptime))) of \(capture.activeWindow.rawValue) seconds — sample \(capture.sampleCount) of \(capture.activeWindow.targetSamples)"))
                        .font(.caption).monospacedDigit()
                    if capture.progress(at: uptime) >= 1 {
                        Text(AppLanguage.text("الوقت المخطط خلص؛ بنكمّل آخر قراءة قبل عرض النتيجة.", "The planned time has elapsed. Finishing the last reading before showing results.")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Text(AppLanguage.text("شغّل نفس المهام أثناء القياسين. البيانات محلية ومؤقتة، والقياس بيكمل لو فتحت أداة تانية داخل التطبيق. عينة البداية لتهيئة القياس.", "Run the same tasks during both measurements. Readings are temporary and local. Measurement continues when you open another tool. The first sample initializes the measurement."))
                .font(.caption).foregroundStyle(.secondary)
            if capture.cancelled {
                Text(AppLanguage.text("القياس اتلغى؛ العينات الجزئية اتستبعدت. قراءة النظام الجارية ممكن تتأخر في الرجوع، وأي نتيجة معروضة تحت لسه بتاريخها.", "Measurement cancelled. Partial samples were discarded. An in-progress system reading may take time to return. Any result below retains its original date."))
                    .font(.caption).foregroundStyle(Theme.warningText)
            }
            if let failure = capture.failureMessage { Text(AppLanguage.localized(failure)).font(.caption).foregroundStyle(Theme.warningText) }
            if let report = capture.report {
                Divider()
                Text(capture.running ? AppLanguage.text("نتيجة قياس سابق؛ مش نتيجة القياس الجاري", "Previous measurement, separate from the active measurement") : AppLanguage.text("القياس المعروض", "Displayed measurement"))
                    .font(.subheadline.bold())
                Text(AppLanguage.text("فترة مقاسة \(Int(report.duration.rounded())) ثانية — تغطية قراءات المعالج \(Int((report.cpuCoverage * 100).rounded())) في المائة", "Measured for \(Int(report.duration.rounded())) seconds — CPU reading coverage \(Int((report.cpuCoverage * 100).rounded())) percent"))
                    .font(.caption).monospacedDigit()
                Text(report.capturedAt, format: .dateTime.day().month().hour().minute().second().locale(AppLanguage.locale))
                    .font(.caption).foregroundStyle(.secondary)
                if !report.isFresh(at: date) {
                    Text(AppLanguage.text("القياس قديم أو توقيته غير صالح؛ أعده قبل تقييم الحمل الحالي أو تثبيته.", "This measurement is old or its timing is invalid. Measure again before assessing current load or saving a baseline.")).font(.caption).foregroundStyle(Theme.warningText)
                }
                Text(report.summary).font(.callout)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), alignment: .leading)], alignment: .leading, spacing: 6) {
                    Text(AppLanguage.text("متوسط المعالج: \(report.isSufficient ? report.averageCPU.map { String(Int(($0 * 100).rounded())) + "%" } ?? "غير متاح" : "غير متاح")", "Average CPU: \(report.isSufficient ? report.averageCPU.map { String(Int(($0 * 100).rounded())) + "%" } ?? "not available" : "not available")"))
                    Text(AppLanguage.text("التبديل: \(bytes(report.samples.last?.swapBytes))", "Swap: \(bytes(report.samples.last?.swapBytes))"))
                    Text(AppLanguage.text("المضغوط: \(bytes(report.samples.last?.compressedBytes))", "Compressed: \(bytes(report.samples.last?.compressedBytes))"))
                }.font(.caption).monospacedDigit()
                Text(AppLanguage.text("أعلى حالة حرارة من النظام: \(thermalTitle(report.worstThermalState)). التبديل والمضغوط وحدهم مش قياس لضغط الذاكرة.", "Highest system thermal state: \(thermalTitle(report.worstThermalState)). Swap and compressed memory alone do not measure memory pressure."))
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button(AppLanguage.text("أدلة القياس وحدوده", "Measurement evidence and limits")) { showEvidence = true }
                    Button(AppLanguage.text("ثبّت القياس المعروض للمقارنة", "Use this measurement as the comparison baseline")) { capture.keepBaseline(at: date) }
                        .disabled(capture.running || !report.isSufficient || !report.isFresh(at: date))
                }
                if let baseline = capture.baseline {
                    Divider()
                    Text(AppLanguage.text("القياس الأول: \(Int(baseline.duration.rounded())) ثانية", "Baseline: \(Int(baseline.duration.rounded())) seconds")).font(.subheadline.bold())
                    Text(baseline.capturedAt, format: .dateTime.day().month().hour().minute().second().locale(AppLanguage.locale))
                        .font(.caption).foregroundStyle(.secondary)
                    if baseline.capturedAt == report.capturedAt {
                        Text(date.timeIntervalSince(baseline.capturedAt) > 1800
                             ? AppLanguage.text("وقت المقارنة فات؛ اعمل قياس أول جديد قبل المقارنة.", "The comparison window expired. Take a new baseline measurement.")
                             : AppLanguage.text("نفّذ خطوة مناسبة ثم أعد القياس بنفس المدة. اختلاف المهام يؤثر على المقارنة.", "Make a relevant change, then measure again for the same duration. Different tasks affect the comparison."))
                            .font(.callout)
                    } else {
                        Text(PerformanceReport.comparison(before: baseline, after: report, now: date)).font(.callout)
                    }
                    Button(AppLanguage.text("امسح القياس الأول المؤقت", "Clear temporary baseline")) { capture.clearBaseline() }
                }
            }
        }
    }

    private func evidenceSheet(at date: Date) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(AppLanguage.text("أدلة القياس وحدوده", "Measurement evidence and limits")).font(.title2.bold())
                Spacer()
                Button(AppLanguage.text("تم", "Done")) { showEvidence = false }.keyboardShortcut(.cancelAction)
            }
            Divider()
            KeyboardScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let report = capture.report {
                        Text(report.capturedAt, format: .dateTime.day().month().hour().minute().second().locale(AppLanguage.locale))
                        if capture.running { Text(AppLanguage.text("دي نتيجة القياس السابق؛ القياس الجديد لسه جاري.", "This is the previous result. A new measurement is still running.")).foregroundStyle(Theme.warningText) }
                        if !report.isFresh(at: date) {
                            Text(AppLanguage.text("بيانات تاريخية؛ لا تصف الحمل الحالي.", "Historical readings do not describe the current load.")).foregroundStyle(Theme.warningText)
                        }
                        Text(AppLanguage.text("اللي اتقاس", "What was measured")).font(.headline)
                        if !report.isSufficient { Text(AppLanguage.text("تغطية المعالج أو التوقيت مش كفاية؛ المتوسط مش متاح للتقييم.", "CPU coverage or timing is insufficient to evaluate the average.")).foregroundStyle(Theme.warningText) }
                        ForEach(report.evidenceFacts, id: \.self) { Text(AppLanguage.localized($0)) }
                        Text(AppLanguage.text("حدود النتيجة", "Result limits")).font(.headline)
                        ForEach(report.evidenceLimitations, id: \.self) { Text(AppLanguage.localized($0)).foregroundStyle(.secondary) }
                    } else { Text(AppLanguage.text("مفيش نتيجة مكتملة للعرض.", "No completed measurement to show.")) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
        }
        .padding(24)
        .frame(width: 560, height: 420)
        .glassSheet()
        .environment(\.layoutDirection, AppLanguage.layoutDirection)
    }

    private func bytes(_ value: Int64?) -> String {
        guard let value, value >= 0 else { return AppLanguage.text("غير متاح", "Unavailable") }
        return value.bytes
    }

    private func thermalTitle(_ value: Int?) -> String {
        guard let value, (0...3).contains(value) else { return AppLanguage.text("غير متاحة", "Unavailable") }
        return [AppLanguage.text("طبيعية", "Normal"), AppLanguage.text("متوسطة", "Moderate"), AppLanguage.text("مرتفعة", "High"), AppLanguage.text("حرجة", "Critical")][value]
    }
}
