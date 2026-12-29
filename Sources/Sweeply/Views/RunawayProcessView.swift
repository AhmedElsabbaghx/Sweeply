// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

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
                Text(process.name).ownDirection(process.name)
                    .font(.callout.weight(.semibold))
                    .lineLimit(2).truncationMode(.middle)
                    .help(process.path ?? process.name)
                Text(AppLanguage.localized(process.description)).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { facts }
                VStack(alignment: .leading, spacing: 4) { facts }
            }
            Text(AppLanguage.localized(process.reason)).font(.caption).fixedSize(horizontal: false, vertical: true)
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
            Text(RunawayText.t("الاستهلاك العالي ممكن يكون شغل طبيعي. هنبعت طلب إيقاف عادي (SIGTERM)، وده ممكن يقطع مزامنة أو فهرسة جارية. النظام ممكن يرجّعها عند الحاجة؛ رجوعها مش مضمون. Sweeply مش بينقل أو يمسح ملفات في العملية دي.",
                               "High CPU can be legitimate work. SIGTERM may interrupt syncing or indexing. macOS may relaunch the helper when needed; a relaunch is not guaranteed. Sweeply does not move or delete files in this action."))
        }
    }

    @ViewBuilder private var facts: some View {
        fact(RunawayText.t("المعالج", "CPU"), "\(Int((process.share * 100).rounded()))%")
        fact(RunawayText.t("مشغولة من", "Busy for"), RunawayText.duration(process.duration))
        fact(RunawayText.t("وقت المعالج الكلي", "Total CPU time"), RunawayText.cpuTime(process.totalCPUSeconds))
    }

    private func fact(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(AppLanguage.localized(title)).font(.caption2).foregroundStyle(.secondary)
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
                Button(RunawayText.t("اطلب إيقاف العملية", "Request process stop")) { confirming = true }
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
                Label(reason.localized(), systemImage: "lock").font(.caption).fixedSize(horizontal: false, vertical: true)
                Text(advice.localized()).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(RunawayText.t("افتح Activity Monitor", "Open Activity Monitor")) {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") {
                        NSWorkspace.shared.openApplication(at: url, configuration: .init())
                    }
                }
            }
        }
    }
}

struct RunawayHistoryList: View {
    let records: [ProcessActionRecord]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(RunawayText.t("آخر الإيقافات", "Recent stops")).font(.subheadline.weight(.semibold))
            Text(AppLanguage.text("دي نتائج وقت المحاولة، مش حالة العمليات دلوقتي.",
                                  "Historical outcomes at the time of each attempt, not current process states."))
                .font(.caption).foregroundStyle(.secondary)
            ForEach(records) { record in
                DisclosureGroup {
                    Text(AppLanguage.localized(record.detail)).font(.caption).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(record.path).font(.caption2).textSelection(.enabled)
                        .environment(\.layoutDirection, .leftToRight)
                        .fixedSize(horizontal: false, vertical: true)
                } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(record.name).lineLimit(1).truncationMode(.middle).ownDirection(record.name)
                    Text(AppLanguage.localized(record.outcome.title)).foregroundStyle(.secondary).lineLimit(1)
                    if record.automatic {
                        Text(RunawayText.t("تلقائي", "Auto")).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Text(record.date, format: .dateTime.month().day().hour().minute().locale(AppLanguage.locale))
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                .font(.caption)
                .help(AppLanguage.localized(record.detail))
                .accessibilityElement(children: .combine)
                }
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
                    Text(RunawayText.t("عملية عالقة: \(AppLanguage.isolated(first.name))", "Stuck process: \(first.name)"))
                        .font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    Text(AppLanguage.text("\(Int((first.share * 100).rounded()))% · ", "\(Int((first.share * 100).rounded()))% · ") + RunawayText.duration(first.duration))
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
        Text(RunawayText.t("مقفول من الأول. بيشتغل مع متابعة حالة الجهاز على القائمة المسموح بيها فقط، وبيبعت تنبيه بنتيجة كل محاولة. الاستهلاك العالي مش دليل أكيد على التعليق؛ الإيقاف ممكن يقطع مزامنة أو فهرسة جارية.",
                           "Off by default. Requires health watch, uses only the allowlist, and notifies after each attempt. High CPU is not proof of a hang; stopping can interrupt syncing or indexing."))
            .font(.caption).foregroundStyle(.secondary)
    }
}

/// Health names only select already-reviewed detector records; requests always use a captured identity.
struct HealthProcessStopControl: View {
    let processName: String
    @ObservedObject var monitor: RunawayMonitor
    let english: Bool
    @State private var reviewing: RunawayProcess?
    @State private var attemptedID: String?

    private func text(_ arabic: String, _ english: String) -> String { self.english ? english : arabic }

    private var candidates: [RunawayProcess] {
        monitor.processes.filter { $0.name == processName }
    }

    private var unavailableReason: String {
        if RunawayCatalog.entry(named: processName) == nil {
            return text("العملية دي مش ضمن العمليات اللي Sweeply بيسمح بإيقافها.",
                        "Sweeply does not support stopping this process.")
        }
        return text("لسه مفيش قراءة بتأكد إن العملية مؤهلة للإيقاف.",
                    "Sweeply has no verified reading that allows this process to be stopped.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(candidates) { process in
                VStack(alignment: .leading, spacing: 5) {
                    Text(text("رقم العملية: \(process.pid)", "Process ID: \(process.pid)")).font(.caption).monospacedDigit()
                    switch process.action {
                    case .stoppable:
                        Button(text("اطلب إيقاف \(process.name)", "Request stop for \(process.name)")) { reviewing = process }
                            .disabled(!monitor.stopping.isEmpty)
                            .accessibilityHint(text("بيفتح تأكيد فيه تأثير الإيقاف قبل أي تنفيذ", "Shows what stopping the process could interrupt before you confirm"))
                    case .explainOnly(let reason, let advice):
                        Label(reason.localized(english: english), systemImage: "lock").font(.caption)
                        Text(advice.localized(english: english)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let attemptedID, monitor.stopping.contains(attemptedID) {
                ProgressView(text("بنتحقق من نتيجة الإيقاف…", "Checking the stop result…")).controlSize(.small)
            } else if let attemptedID, let result = monitor.results[attemptedID] {
                Text(AppLanguage.localized(result.outcome.title)).font(.callout.weight(.semibold))
                Text(result.copy.localized(english: english)).font(.caption).foregroundStyle(.secondary)
            } else if candidates.isEmpty {
                Label(text("الإيقاف غير متاح", "Stop unavailable"), systemImage: "lock")
                    .font(.caption)
                Text(unavailableReason)
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .alert(text("راجع قبل إيقاف العملية", "Review before stopping"), isPresented: Binding(
            get: { reviewing != nil },
            set: { if !$0 { reviewing = nil } }
        )) {
            if let target = reviewing {
                Button(text("اطلب الإيقاف", "Request stop"), role: .destructive) {
                    attemptedID = target.id
                    reviewing = nil
                    Task { await monitor.stop(target) }
                }
            }
            Button(text("إلغاء", "Cancel"), role: .cancel) { reviewing = nil }
        } message: {
            if let target = reviewing {
                Text(text(
                    AppLanguage.text("\(target.name) — رقم \(target.pid)\nالإيقاف ممكن يقطع تحديث أو تنزيل أو مزامنة جارية. هنراجع الهوية والمسار والمالك قبل طلب إيقاف عادي واحد. النظام ممكن يشغّل الخدمة من جديد عند الحاجة.", "\(target.name) — process ID \(target.pid)\nStopping may interrupt an update, download, or sync. Identity, path, and owner are checked before sending one normal quit request. macOS may restart the service when needed."),
                    "\(target.name) — process ID \(target.pid)\nStopping may interrupt an update, download, or sync. Sweeply checks the identity, path, and owner before sending one request to quit. macOS may restart the service when needed."
                ))
            }
        }
    }
}
