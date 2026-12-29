// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import AppKit

/// Manual review of known browser cache folders, through the shared Trash route.
struct BrowserCacheView: View {
    @StateObject private var scanJob = ScanCoordinator<BrowserCacheReport>()
    @ObservedObject private var exclusions = ScanExclusions.shared
    @State private var report: BrowserCacheReport?
    @State private var selected: Set<String> = []
    @State private var focusedID: String?
    @State private var runningIDs = BrowserCacheView.currentRunningIDs()
    /// Only the latest load may apply its result.
    @State private var loadToken = 0
    @State private var loadTask: Task<Void, Never>?
    @State private var detail: BrowserDetail?
    @FocusState private var listFocused: Bool

    private static func currentRunningIDs() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    private var browsers: [BrowserCoverage] { report?.browsers ?? [] }
    private var visibleBrowsers: [BrowserCoverage] { browsers.filter { $0.status != .notFound } }
    /// A cancelled, changed-scope or superseded result is for reading only.
    private var reviewLock: BrowserReviewLock? {
        .current(isRunning: scanJob.isRunning, hasResult: report != nil, outcome: scanJob.report?.outcome, scopeChanged: scanJob.scopeChanged)
    }
    private var reviewLocked: Bool { reviewLock != nil }
    private var summary: BrowserResultSummary {
        BrowserResultSummary(report: report, outcome: scanJob.report?.outcome, lock: reviewLock, runningBundleIDs: runningIDs)
    }

    private func isRunning(_ browser: BrowserDefinition) -> Bool { runningIDs.contains(browser.bundleID) }

    private func presentation(_ location: BrowserCacheLocation, in browser: BrowserCoverage) -> BrowserRowPresentation {
        BrowserRowPresentation(location: location, browserRunning: isRunning(browser.browser), lock: reviewLock)
    }

    private func selectable(_ location: BrowserCacheLocation, in browser: BrowserCoverage) -> Bool {
        presentation(location, in: browser).canSelect
    }

    private var selectableLocations: [BrowserCacheLocation] {
        browsers.flatMap { browser in browser.locations.filter { selectable($0, in: browser) } }
    }
    private var selectableIDs: Set<String> { Set(selectableLocations.map(\.id)) }

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .browserCache) {
                Button { load() } label: { Label(AppLanguage.text("تحديث", "Refresh"), systemImage: "arrow.clockwise") }.disabled(scanJob.isRunning)
            }
            ScanExclusionsView()
            ScanStatusView(scan: scanJob, coverageNotes: scanJob.report?.value.workLimitReached == true
                           ? [AppLanguage.text("الفحص وصل لحد القراءة. العناصر اللي ما اتقاستش مش متاحة للمراجعة.", "The scan reached its reading limit. Unmeasured items cannot be selected for review.")] : [])
            if scanJob.isRunning {
                ScanningView(text: AppLanguage.text("بحسب كاش المتصفحات؛ تقدر تلغي الفحص من فوق…", "Measuring browser cache. You can cancel above…"))
            } else if visibleBrowsers.isEmpty {
                EmptyStateView(symbol: "globe", title: summary.title, message: summary.detail)
            } else {
                list
            }
            TrashActionBar(items: selectableLocations.filter { selected.contains($0.id) }.compactMap(\.item),
                           validate: validateSelection,
                           onDone: { _ in load() },
                           selectableCount: selectableLocations.count,
                           onSelectAll: { on in selected = on ? Set(selectableLocations.map(\.id)) : [] })
                .disabled(reviewLocked)
        }
        .onAppear(perform: load)
        .onDisappear { loadToken += 1; scanJob.cancel() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in refreshRunning() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in refreshRunning() }
        // Clearing at once means a lock that later lifts can never bring an old selection back.
        .onChange(of: selectableIDs) { _, ids in selected = BrowserSelection.pruned(selected, selectable: ids) }
        .sheet(item: $detail, onDismiss: { listFocused = true }) { BrowserDetailSheet(detail: $0) }
    }

    private var list: some View {
        List(selection: $focusedID) {
            Section {
                summaryRow
                    .selectionDisabled()
                    .listRowSeparator(.hidden)
            }
            // Plain rows instead of section headers: a pinned header painted over the rows sliding under it.
            ForEach(visibleBrowsers) { browser in
                Section {
                    browserHeader(browser)
                        .selectionDisabled()
                        .listRowSeparator(.hidden)
                    browserRows(browser)
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .tint(Theme.accent)
        .focused($listFocused)
        // Down only, so holding a key cannot flip a checkbox repeatedly. Modified keys stay with VoiceOver and the system.
        .onKeyPress(keys: [.space, .return], phases: .down) { press in
            guard press.modifiers.intersection([.control, .option, .command]).isEmpty, let focusedID else { return .ignored }
            if press.key == .return {
                guard let found = detail(forRow: focusedID) else { return .ignored }
                detail = found
                return .handled
            }
            guard selectableIDs.contains(focusedID) else { return .ignored }
            toggle(focusedID)
            return .handled
        }
    }

    private var summaryRow: some View {
        let summary = summary
        return VStack(alignment: .leading, spacing: 8) {
            Label(summary.title, systemImage: summarySymbol(summary.kind)).font(.headline)
                .foregroundStyle(summary.kind == .complete ? Color.primary : Theme.warningText)
            Text(AppLanguage.localized(summary.detail)).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !summary.counts.isEmpty {
                Text(summary.counts.joined(separator: "  ·  ")).font(.callout.weight(.medium)).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            if report?.workLimitReached == true {
                Label(AppLanguage.text("وصلنا لحد الفحص قبل قياس كل حاجة؛ العناصر اللي ماتقاستش مش متاحة للمراجعة.", "The scan limit was reached before everything was measured. Unmeasured items cannot be selected."), systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Theme.warningText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Label(AppLanguage.text("كلمات السر والكوكيز والسجل والجلسات والعلامات المرجعية والإضافات وقواعد البيانات مش بتتعرض هنا ومش بتتنقل.", "Passwords, cookies, history, sessions, bookmarks, extensions, and databases are excluded from this view and its file moves."), systemImage: "lock.shield")
                Label(AppLanguage.text("الحجم مقاس وقت الفحص، والمتصفح بيبني الكاش تاني وقت التصفح، فده مش وعد بمساحة دايمة.", "Size was measured during the scan. Browsers rebuild cache as you browse, so this does not promise permanent freed space."), systemImage: "info.circle")
            }
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 14)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func summarySymbol(_ kind: BrowserResultSummary.Kind) -> String {
        switch kind {
        case .complete: "checkmark.circle"
        case .partial: "exclamationmark.triangle"
        case .readOnly: "lock"
        case .noBrowsers: "questionmark.circle"
        }
    }

    private func detail(forRow id: String) -> BrowserDetail? {
        for browser in visibleBrowsers {
            if id == BrowserDetail.rowID(browser: browser) { return browserDetail(browser) }
            for profile in browser.profiles {
                if id == BrowserDetail.rowID(profile: profile) { return .profile(profile, browser: browser) }
                if let location = profile.locations.first(where: { $0.id == id }) {
                    return .location(location, profile: profile, browser: browser, browserRunning: isRunning(browser.browser), lock: reviewLock)
                }
            }
        }
        return nil
    }

    private func browserDetail(_ browser: BrowserCoverage) -> BrowserDetail {
        .browser(browser, status: statusTitle(browser), running: isRunning(browser.browser))
    }

    private func detailButton(_ name: String, _ make: @escaping () -> BrowserDetail) -> some View {
        Button { detail = make() } label: { Image(systemName: "info.circle") }
            .buttonStyle(.borderless)
            .help(AppLanguage.text("اقرأ التفاصيل كاملة", "Read full details"))
            .accessibilityLabel(AppLanguage.text("تفاصيل ", "Details ") + name)
    }

    private func browserHeader(_ browser: BrowserCoverage) -> some View {
        HStack(spacing: 8) {
            Text(browser.browser.name).font(.headline)
            badge(statusTitle(browser), browser.status == .covered ? .ready : .warning,
                  symbol: browser.status == .covered ? "checkmark" : "exclamationmark.triangle")
            if isRunning(browser.browser) { badge(AppLanguage.text("شغال — اقفله الأول", "Running — quit it first"), .warning, symbol: "lock.fill") }
            Spacer()
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func statusTitle(_ browser: BrowserCoverage) -> String {
        switch browser.status {
        case .covered: AppLanguage.text("التغطية كاملة للمسارات المدعومة", "Full coverage of supported locations")
        case .partial: AppLanguage.text("تغطية جزئية", "Partial coverage")
        case .unsupported: AppLanguage.text("مش مدعوم", "Unsupported")
        case .notFound: AppLanguage.text("مش موجود", "Missing")
        }
    }

    @ViewBuilder private func browserRows(_ browser: BrowserCoverage) -> some View {
        if !browser.notes.isEmpty || !browser.unknownFolders.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(browser.notes, id: \.self) { note in
                        Label(note, systemImage: "info.circle").foregroundStyle(Theme.warningText).lineLimit(2).truncationMode(.tail)
                    }
                    if !browser.unknownFolders.isEmpty {
                        Label(AppLanguage.text("فولدرات كاش مش مربوطة بملف شخصي معروف، ومش بنعرضها للنقل: ", "Cache folders not linked to a known profile and unavailable to move: ") + browser.unknownFolders.joined(separator: AppLanguage.text("، ", ", ")),
                              systemImage: "questionmark.folder").foregroundStyle(.secondary).lineLimit(2).truncationMode(.tail)
                    }
                }
                .font(.caption)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                detailButton(AppLanguage.text("ملاحظات \(browser.browser.name)", "\(browser.browser.name) notes")) { browserDetail(browser) }
            }
            .tag(BrowserDetail.rowID(browser: browser))
            .listRowSeparator(.hidden)
        }
        if browser.status != .unsupported, browser.profiles.isEmpty {
            Text(AppLanguage.text("مفيش ملفات شخصية قدرنا نتعرف عليها.", "No profiles could be identified.")).font(.caption).foregroundStyle(.secondary).listRowSeparator(.hidden).selectionDisabled()
        }
        ForEach(browser.profiles) { profile in
            profileHeader(profile, in: browser).tag(BrowserDetail.rowID(profile: profile)).listRowSeparator(.hidden)
            ForEach(profile.locations.filter { $0.state != .missing }) { location in
                row(location, in: browser).tag(location.id)
            }
        }
    }

    private func profileHeader(_ profile: BrowserProfile, in browser: BrowserCoverage) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(profile.displayName).font(.subheadline.bold()).lineLimit(1).truncationMode(.middle).help(profile.displayName)
                if !profile.keptPersonalData.isEmpty {
                    Text(AppLanguage.text("محفوظ ومش هيتلمس: ", "Preserved and untouched: ") + profile.keptPersonalData.joined(separator: AppLanguage.text("، ", ", ")))
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                        .help(profile.keptPersonalData.joined(separator: AppLanguage.text("، ", ", ")))
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            detailButton(AppLanguage.text("الملف الشخصي \(profile.displayName)", "Profile \(profile.displayName)")) { .profile(profile, browser: browser) }
        }
    }

    private func row(_ location: BrowserCacheLocation, in browser: BrowserCoverage) -> some View {
        let state = presentation(location, in: browser)
        let makeDetail = { [self] in
            detail(forRow: location.id) ?? BrowserDetail(id: location.id, title: location.name, sections: [])
        }
        return HStack(spacing: 10) {
            if state.canSelect {
                Toggle("", isOn: Binding(get: { selected.contains(location.id) }, set: { _ in toggle(location.id) }))
                    .toggleStyle(.checkbox).labelsHidden()
                    .accessibilityLabel(AppLanguage.text("ضيف \(location.name) لمراجعة النقل للسلة", "Add \(location.name) to Trash review"))
            } else {
                Image(systemName: "lock.fill").foregroundStyle(.secondary).frame(width: 14)
                    .help(state.lockReasons.joined(separator: "\n"))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(location.name).lineLimit(1).truncationMode(.middle).help(location.name).ownDirection(location.name)
                Text(location.url.path).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(location.url.path)
                    .environment(\.layoutDirection, .leftToRight)
                if let reason = state.lockReasons.first {
                    Text(AppLanguage.localized(reason)).font(.caption).foregroundStyle(Theme.warningText).lineLimit(1).truncationMode(.tail)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(state.spokenSummary(name: location.name))
            .accessibilityValue(location.url.path)
            Spacer(minLength: 8)
            if state.tone != .ready {
                badge(state.statusTitle, state.tone,
                      symbol: state.tone == .warning ? "exclamationmark.triangle" : "minus.circle")
                    .accessibilityHidden(true)
            }
            Text(state.sizeText).font(.callout).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                .accessibilityHidden(true)
            detailButton(location.name, makeDetail)
            Button { NSWorkspace.shared.activateFileViewerSelecting([location.url]) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless)
                .help(AppLanguage.text("اعرضه في Finder", "Show in Finder"))
                .accessibilityLabel(AppLanguage.text("اعرض \(location.name) في Finder", "Show \(location.name) in Finder"))
        }
        .accessibilityElement(children: .contain)
        .glassRowBackground(selected: selected.contains(location.id) || focusedID == location.id)
    }

    private func badge(_ text: String, _ tone: BrowserRowPresentation.Tone, symbol: String) -> some View {
        // Small text stays at readable contrast on the pale fill; the accent only colors the symbol.
        let fill: Color = tone == .ready ? Theme.accent : tone == .warning ? Theme.warningText : Color.secondary
        let ink: Color = tone == .ready ? .primary : tone == .warning ? Theme.warningText : .secondary
        return Label {
            Text(AppLanguage.localized(text)).foregroundStyle(ink)
        } icon: {
            Image(systemName: symbol).foregroundStyle(tone == .ready ? Theme.accent : ink)
        }
        .font(.caption.weight(.semibold)).lineLimit(1)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(fill.opacity(0.14), in: Capsule())
    }

    private func toggle(_ id: String) {
        selected = BrowserSelection.toggled(selected, id: id, selectable: selectableIDs)
    }

    /// Selection built while a browser was closed must not survive it opening again.
    private func refreshRunning() {
        runningIDs = Self.currentRunningIDs()
        selected = BrowserSelection.pruned(selected, selectable: selectableIDs)
    }

    private func validateSelection() -> String? {
        BrowserSelection.blockMessage(lock: reviewLock,
                                      selectedBrowsers: browsers.filter { $0.locations.contains { selected.contains($0.id) } },
                                      liveBundleIDs: Self.currentRunningIDs())
    }

    private func load() {
        loadToken += 1
        let token = loadToken
        selected = []
        focusedID = nil
        detail = nil
        report = nil
        scanJob.cancel()
        let previous = loadTask
        loadTask = Task {
            await previous?.value
            guard token == loadToken else { return }
            runningIDs = Self.currentRunningIDs()
            let result = await scanJob.run { BrowserCacheScanner.scan(context: $0) }
            guard token == loadToken else { return }
            report = result.value
        }
    }
}

/// Bounded, scrollable, copyable full text for one row. Escape closes it.
private struct BrowserDetailSheet: View {
    let detail: BrowserDetail
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(detail.title).font(.title3.bold()).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
            Text(AppLanguage.text("التفاصيل لقطة وقت فتح النافذة؛ الحالة ممكن تتغيّر. الاختيار والنقل من القائمة بعد إغلاقها.", "Details reflect the moment this window opened and may change. Select and move items from the list after closing it."))
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            KeyboardScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(detail.sections) { section in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(section.heading).font(.caption.bold()).foregroundStyle(.secondary)
                            Text(section.body).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: section.isPath ? .trailing : .leading)
                                .multilineTextAlignment(section.isPath ? .leading : .trailing)
                                .environment(\.layoutDirection, section.isPath ? .leftToRight : AppLanguage.layoutDirection)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 12)
            }
            Divider()
            HStack {
                Button(copied ? AppLanguage.text("اتنسخ", "Copied") : AppLanguage.text("انسخ التفاصيل", "Copy details")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(detail.copyText, forType: .string)
                    copied = true
                }
                Spacer()
                Button(AppLanguage.text("إغلاق", "Close")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 560, height: 420)
        .glassSheet()
        .environment(\.layoutDirection, AppLanguage.layoutDirection)
    }
}
