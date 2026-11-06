import SwiftUI
import AppKit

/// Stuck background processes and the log of past stops. Shown in the system monitor.
struct RunawayProcessView: View {
    @ObservedObject var monitor: RunawayMonitor
    @AppStorage(RunawayRules.autoStopKey) private var autoStop = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(RunawayText.t("العمليات العالقة", "Stuck processes")).font(.headline)
                Spacer()
                if autoStop {
                    Label(RunawayText.t("الإيقاف التلقائي شغال", "Auto-stop on"), systemImage: "bolt.badge.automatic")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if monitor.processes.isEmpty {
                Text(RunawayText.t("مفيش عملية في الخلفية فضلت مشغولة أكتر من \(Int(RunawayRules.minimumDuration / 60)) دقايق. بنراجع كل 5 دقايق طول ما متابعة حالة الجهاز شغالة.",
                                   "No background process has stayed busy for over \(Int(RunawayRules.minimumDuration / 60)) minutes. Checked every 5 minutes while health watch is on."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(monitor.processes) { process in
                    RunawayCard(process: process, monitor: monitor)
                }
            }
            if !monitor.history.isEmpty {
                RunawayHistoryList(records: Array(monitor.history.prefix(5)))
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 16)
        .task { await monitor.loadHistory() }
    }
}

private struct RunawayCard: View {
    let process: RunawayProcess
    @ObservedObject var monitor: RunawayMonitor
    @State private var confirming = false

    private var busy: Bool { monitor.stopping.contains(process.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(process.name)
                    .font(.callout.weight(.semibold))
                    .lineLimit(2).truncationMode(.middle)
                    .help(process.path ?? process.name)
                Text(process.description).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { facts }
                VStack(alignment: .leading, spacing: 4) { facts }
            }
            Text(process.reason).font(.caption).fixedSize(horizontal: false, vertical: true)
            actionArea
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 14, tint: Theme.warningText)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(RunawayText.t("عملية عالقة: \(process.name)", "Stuck process: \(process.name)"))
        .confirmationDialog(RunawayText.t("توقف \(process.name) وتسيب macOS يشغّلها من جديد؟", "Stop \(process.name) and let macOS start it fresh?"),
                            isPresented: $confirming, titleVisibility: .visible) {
            Button(RunawayText.t("أوقفها", "Stop it")) { Task { await monitor.stop(process) } }
            Button(RunawayText.t("إلغاء", "Cancel"), role: .cancel) {}
        } message: {
            Text(RunawayText.t("بنبعتلها طلب قفل عادي (SIGTERM) زي ما النظام بيعمل، وmacOS بيشغّلها تاني لوحده. ملفاتك مش بتتلمس.",
                               "It gets a normal quit request (SIGTERM), as macOS itself sends, and macOS starts it again. Your files are not touched."))
        }
    }

    @ViewBuilder private var facts: some View {
        fact(RunawayText.t("المعالج", "CPU"), "\(Int((process.share * 100).rounded()))٪")
        fact(RunawayText.t("مشغولة من", "Busy for"), RunawayText.duration(process.duration))
        fact(RunawayText.t("وقت المعالج الكلي", "Total CPU time"), RunawayText.cpuTime(process.totalCPUSeconds))
    }

    private func fact(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.medium)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var actionArea: some View {
        if let result = monitor.results[process.id] {
            Label(result.outcome.title + ". " + result.detail,
                  systemImage: result.outcome == .calm || result.outcome == .gone ? "checkmark.circle" : "exclamationmark.triangle")
                .font(.caption).fixedSize(horizontal: false, vertical: true)
        }
        switch process.action {
        case .stoppable:
            HStack(spacing: 10) {
                Button(RunawayText.t("إيقاف وإعادة تشغيل نضيفة", "Stop and restart cleanly")) { confirming = true }
                    .buttonStyle(BrandButtonStyle())
                    .disabled(busy)
                    .accessibilityHint(RunawayText.t("بيطلب تأكيد الأول", "Asks for confirmation first"))
                if busy {
                    ProgressView().controlSize(.small)
                    Text(RunawayText.t("بنوقفها ونستنى ترجع… حوالي نص دقيقة", "Stopping and waiting for it to return… about half a minute"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        case let .explainOnly(reason, advice):
            VStack(alignment: .leading, spacing: 6) {
                Label(reason, systemImage: "lock").font(.caption).fixedSize(horizontal: false, vertical: true)
                Text(advice).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(RunawayText.t("افتح Activity Monitor", "Open Activity Monitor")) {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") {
                        NSWorkspace.shared.openApplication(at: url, configuration: .init())
                    }
                }
            }
        }
    }
}

private struct RunawayHistoryList: View {
    let records: [ProcessActionRecord]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(RunawayText.t("آخر الإيقافات", "Recent stops")).font(.subheadline.weight(.semibold))
            ForEach(records) { record in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(record.name).lineLimit(1).truncationMode(.middle)
                    Text(record.outcome.title).foregroundStyle(.secondary).lineLimit(1)
                    if record.automatic {
                        Text(RunawayText.t("تلقائي", "Auto")).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Text(record.date, format: .dateTime.month().day().hour().minute())
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                .font(.caption)
                .help(record.detail)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// One line in the menu bar panel; the details live in the system monitor.
struct RunawayPanelRow: View {
    @ObservedObject var monitor: RunawayMonitor
    let open: () -> Void

    var body: some View {
        if let first = monitor.processes.first {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(RunawayText.t("عملية عالقة: \(first.name)", "Stuck process: \(first.name)"))
                        .font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    Text("\(Int((first.share * 100).rounded()))٪ · " + RunawayText.duration(first.duration))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button(RunawayText.t("شوف", "View"), action: open)
            }
            .padding(10)
            .glass(radius: 14, tint: Theme.warningText)
        }
    }
}

/// The opt-in automatic stop, for the Settings form.
struct RunawayAutoStopSetting: View {
    @AppStorage(RunawayRules.autoStopKey) private var autoStop = false

    var body: some View {
        Toggle(RunawayText.t("أوقف العمليات المسموح بيها تلقائيًا لو فضلت عالقة أكتر من \(Int(RunawayRules.autoStopAfter / 60)) دقيقة",
                             "Stop allowed processes automatically if stuck for over \(Int(RunawayRules.autoStopAfter / 60)) minutes"),
               isOn: $autoStop)
        Text(RunawayText.t("مقفول من الأول. بيشتغل بس على عمليات خلفية معروفة إن macOS بيرجّعها لوحده، وبيبعتلك تنبيه بعد كل إيقاف.",
                           "Off by default. Only for background helpers macOS relaunches on its own; you get a notification after each stop."))
            .font(.caption).foregroundStyle(.secondary)
    }
}
