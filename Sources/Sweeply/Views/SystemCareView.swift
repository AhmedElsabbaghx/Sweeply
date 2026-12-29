// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// What protects this Mac, and a few repairs for named problems.
struct SystemCareView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("upkeepLastRun.v1") private var lastRunData = Data()
    @State private var running: UpkeepTask?
    @State private var outcomes: [UpkeepTask: UpkeepTask.Outcome] = [:]
    @State private var confirming: UpkeepTask?

    private var checks: [ProtectionCheck] { model.overview.protection }
    private var lastRun: [String: Date] { (try? JSONDecoder().decode([String: Date].self, from: lastRunData)) ?? [:] }

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .care) {
                Button { Task { await model.overview.readProtection() } } label: {
                    Label(AppLanguage.text("راجع تاني", "Check again"), systemImage: "arrow.clockwise")
                }
                .disabled(model.overview.isReadingProtection)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    protection
                    upkeep
                }
                .padding(.horizontal, 24).padding(.top, 4).padding(.bottom, 24)
            }
        }
        .task { await model.overview.readProtection() }
        .confirmationDialog(confirming?.title ?? "", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), presenting: confirming) { task in
            Button(AppLanguage.text("نفّذ", "Run")) { start(task) }
            Button(AppLanguage.text("إلغاء", "Cancel"), role: .cancel) {}
        } message: { Text($0.warning ?? "") }
    }

    private var protection: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading(AppLanguage.text("حماية الماك", "Mac protection"), summary)
            VStack(spacing: 0) {
                if checks.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(AppLanguage.text("بقرأ الحالة…", "Reading status…")).foregroundStyle(Theme.secondaryText)
                    }
                    .frame(maxWidth: .infinity).padding(24)
                }
                // Anything that needs a look comes first.
                ForEach(Array(checks.sorted { rank($0) < rank($1) }.enumerated()), id: \.element.id) { index, check in
                    if index > 0 { Divider().opacity(0.4).padding(.horizontal, 14) }
                    row(check)
                }
            }
            .glass(radius: 18)
            Text(AppLanguage.text("البرنامج بيقرا الحالة بس، ومش بيغيّر أي إعداد. ومش بديل لبرنامج بيدوّر على الفيروسات.", "Sweeply only reads these settings and never changes them. It is not a virus scanner."))
                .font(.caption).foregroundStyle(Theme.secondaryText)
        }
    }

    private var summary: String {
        guard !checks.isEmpty else { return "" }
        let attention = checks.filter { $0.state == .attention }.count
        guard attention > 0 else { return AppLanguage.text("مفيش مشاكل ظاهرة", "No problems found") }
        return AppLanguage.text(AppLanguage.counted(attention, one: "حاجة واحدة محتاجة مراجعة", two: "حاجتين محتاجين مراجعة", few: "حاجات محتاجة مراجعة", many: "حاجة محتاجة مراجعة"), "\(attention) to review")
    }

    private func rank(_ check: ProtectionCheck) -> Int {
        let order = ProtectionCheck.Kind.allCases.firstIndex(of: check.kind) ?? 0
        return check.state == .attention ? order : check.state == .unknown ? 100 + order : 200 + order
    }

    private func row(_ check: ProtectionCheck) -> some View {
        HStack(spacing: 14) {
            Image(systemName: check.symbol).font(.system(size: 17)).foregroundStyle(Theme.secondaryText).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(check.title).fontWeight(.medium)
                Text(check.detail).font(.callout).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 12)
            if check.state != .good, let settings = check.settings {
                Button(AppLanguage.text("افتح الإعدادات", "Open Settings")) { NSWorkspace.shared.open(settings) }
                    .accessibilityLabel(AppLanguage.text("افتح إعدادات \(check.title)", "Open \(check.title) settings"))
            }
            Image(systemName: check.state == .good ? "checkmark.circle.fill" : check.state == .attention ? "exclamationmark.triangle.fill" : "questionmark.circle")
                .foregroundStyle(check.state == .good ? Theme.accent : check.state == .attention ? Theme.warningText : Theme.secondaryText)
                .frame(width: 22)
                .accessibilityLabel(check.state == .good ? AppLanguage.text("تمام", "OK") : check.state == .attention ? AppLanguage.text("محتاج مراجعة", "Needs review") : AppLanguage.text("غير معروف", "Unknown"))
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
    }

    private var upkeep: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading(AppLanguage.text("صيانة عند الحاجة", "Upkeep when needed"), AppLanguage.text("كل أمر لمشكلة محددة", "Each one is for a specific problem"))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                ForEach(UpkeepTask.allCases) { card($0) }
            }
        }
    }

    private func card(_ task: UpkeepTask) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: task.symbol).font(.system(size: 16)).foregroundStyle(Theme.accent).frame(width: 24).accessibilityHidden(true)
                Text(task.title).fontWeight(.medium)
                Spacer(minLength: 0)
            }
            Text(task.purpose).font(.callout).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                status(task)
                Spacer(minLength: 8)
                if running == task { ProgressView().controlSize(.small) }
                Button(AppLanguage.text("نفّذ", "Run")) {
                    if task.warning == nil { start(task) } else { confirming = task }
                }
                .disabled(running != nil)
                .accessibilityLabel(AppLanguage.text("نفّذ ", "Run ") + task.title)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
        .glass(radius: 18)
    }

    @ViewBuilder private func status(_ task: UpkeepTask) -> some View {
        Group {
            switch outcomes[task] {
            case .done: Label(AppLanguage.text("تم", "Done"), systemImage: "checkmark").foregroundStyle(Theme.accent)
            case .cancelled: Text(AppLanguage.text("اتلغى قبل التنفيذ", "Cancelled before running")).foregroundStyle(Theme.secondaryText)
            case .failed(let reason): Label(reason.isEmpty ? AppLanguage.text("الأمر ما اشتغلش.", "The command could not run.") : reason, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warningText).help(reason)
            case nil:
                if let date = lastRun[task.rawValue] {
                    Text(AppLanguage.text("آخر مرة: ", "Last run: ") + date.formatted(.dateTime.day().month().hour().minute().locale(AppLanguage.locale))).foregroundStyle(Theme.secondaryText)
                } else if task.needsAdministrator {
                    Label(AppLanguage.text("هيطلب باسورد الماك", "Asks for your Mac password"), systemImage: "lock").foregroundStyle(Theme.secondaryText)
                }
            }
        }
        .font(.caption).lineLimit(2)
    }

    private func heading(_ title: String, _ note: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            Text(note).font(.callout).foregroundStyle(Theme.secondaryText)
        }
    }

    private func start(_ task: UpkeepTask) {
        guard running == nil else { return }
        running = task
        outcomes[task] = nil
        Task {
            // Let the button and spinner draw before macOS shows its password window.
            try? await Task.sleep(for: .milliseconds(80))
            let outcome = await task.run()
            outcomes[task] = outcome
            running = nil
            guard outcome == .done else { return }
            var runs = lastRun
            runs[task.rawValue] = Date()
            lastRunData = (try? JSONEncoder().encode(runs)) ?? lastRunData
        }
    }
}
