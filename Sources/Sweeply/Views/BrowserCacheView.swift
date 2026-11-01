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
                Button { load() } label: { Label("تحديث", systemImage: "arrow.clockwise") }.disabled(scanJob.isRunning)
            }
            ScanExclusionsView()
            ScanStatusView(scan: scanJob)
            Divider()
            if scanJob.isRunning {
                ScanningView(text: "بحسب كاش المتصفحات؛ تقدر تلغي الفحص من فوق…")
            } else if visibleBrowsers.isEmpty {
                EmptyStateView(symbol: "globe", title: summary.title, message: summary.detail)
            } else {
                list
            }
            Divider()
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
            Text(summary.detail).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !summary.counts.isEmpty {
                Text(summary.counts.joined(separator: "  ·  ")).font(.callout.weight(.medium)).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            if report?.workLimitReached == true {
                Label("وصلنا لحد الفحص قبل قياس كل حاجة؛ العناصر اللي ماتقاستش مش متاحة للمراجعة.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Theme.warningText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Label("كلمات السر والكوكيز والسجل والجلسات والعلامات المرجعية والإضافات وقواعد البيانات مش بتتعرض هنا ومش بتتنقل.", systemImage: "lock.shield")
                Label("الحجم مقاس وقت الفحص، والمتصفح بيبني الكاش تاني وقت التصفح، فده مش وعد بمساحة دايمة.", systemImage: "info.circle")
            }
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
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
            .help("اقرأ التفاصيل كاملة")
            .accessibilityLabel("تفاصيل " + name)
    }

    private func browserHeader(_ browser: BrowserCoverage) -> some View {
        HStack(spacing: 8) {
            Text(browser.browser.name).font(.headline)
            badge(statusTitle(browser), browser.status == .covered ? .ready : .warning,
                  symbol: browser.status == .covered ? "checkmark" : "exclamationmark.triangle")
            if isRunning(browser.browser) { badge("شغال — اقفله الأول", .warning, symbol: "lock.fill") }
            Spacer()
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func statusTitle(_ browser: BrowserCoverage) -> String {
        switch browser.status {
        case .covered: "التغطية كاملة للمسارات المدعومة"
        case .partial: "تغطية جزئية"
        case .unsupported: "مش مدعوم"
        case .notFound: "مش موجود"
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
                        Label("فولدرات كاش مش مربوطة بملف شخصي معروف، ومش بنعرضها للنقل: " + browser.unknownFolders.joined(separator: "، "),
                              systemImage: "questionmark.folder").foregroundStyle(.secondary).lineLimit(2).truncationMode(.tail)
                    }
                }
                .font(.caption)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                detailButton("ملاحظات \(browser.browser.name)") { browserDetail(browser) }
            }
            .tag(BrowserDetail.rowID(browser: browser))
        }
        if browser.status != .unsupported, browser.profiles.isEmpty {
            Text("مفيش ملفات شخصية قدرنا نتعرف عليها.").font(.caption).foregroundStyle(.secondary).selectionDisabled()
        }
        ForEach(browser.profiles) { profile in
            profileHeader(profile, in: browser).tag(BrowserDetail.rowID(profile: profile))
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
                    Text("محفوظ ومش هيتلمس: " + profile.keptPersonalData.joined(separator: "، "))
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                        .help(profile.keptPersonalData.joined(separator: "، "))
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            detailButton("الملف الشخصي \(profile.displayName)") { .profile(profile, browser: browser) }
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
                    .accessibilityLabel("ضيف \(location.name) لمراجعة النقل للسلة")
            } else {
                Image(systemName: "lock.fill").foregroundStyle(.secondary).frame(width: 14)
                    .help(state.lockReasons.joined(separator: "\n"))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(location.name).lineLimit(1).truncationMode(.middle)
                Text(location.url.path).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(location.url.path)
                    .environment(\.layoutDirection, .leftToRight)
                if let reason = state.lockReasons.first {
                    Text(reason).font(.caption).foregroundStyle(Theme.warningText).lineLimit(1).truncationMode(.tail)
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
                .help("اعرضه في Finder")
                .accessibilityLabel("اعرض \(location.name) في Finder")
        }
        .accessibilityElement(children: .contain)
    }

    private func badge(_ text: String, _ tone: BrowserRowPresentation.Tone, symbol: String) -> some View {
        // Small text stays at readable contrast on the pale fill; the accent only colors the symbol.
        let fill: Color = tone == .ready ? Theme.accent : tone == .warning ? Theme.warningText : Color.secondary
        let ink: Color = tone == .ready ? .primary : tone == .warning ? Theme.warningText : .secondary
        return Label {
            Text(text).foregroundStyle(ink)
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
    @StateObject private var scrolling = BrowserDetailScrolling()
    @FocusState private var scrollFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(detail.title).font(.title3.bold()).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
            Text("التفاصيل لقطة وقت فتح النافذة؛ الحالة ممكن تتغيّر. الاختيار والنقل من القائمة بعد إغلاقها.")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(detail.sections) { section in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(section.heading).font(.caption.bold()).foregroundStyle(.secondary)
                            Text(section.body).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: section.isPath ? .trailing : .leading)
                                .multilineTextAlignment(section.isPath ? .leading : .trailing)
                                .environment(\.layoutDirection, section.isPath ? .leftToRight : .rightToLeft)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 12)
                .background(BrowserDetailScrollLocator(scrolling: scrolling).accessibilityHidden(true))
            }
            .focusable()
            .focusEffectDisabled()
            .focused($scrollFocused)
            .onKeyPress(keys: [.upArrow, .downArrow, .pageUp, .pageDown], phases: [.down, .repeat]) { press in
                guard press.modifiers.intersection([.control, .option, .command]).isEmpty else { return .ignored }
                return scrolling.move(forward: press.key == .downArrow || press.key == .pageDown,
                                      page: press.key == .pageUp || press.key == .pageDown) ? .handled : .ignored
            }
            Divider()
            HStack {
                Button(copied ? "اتنسخ" : "انسخ التفاصيل") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(detail.copyText, forType: .string)
                    copied = true
                }
                Spacer()
                Button("إغلاق") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 560, height: 420)
        .environment(\.layoutDirection, .rightToLeft)
        .onAppear { scrollFocused = true }
    }
}

/// Scroll by visible distance, so a single section longer than the viewport remains keyboard-readable.
@MainActor
private final class BrowserDetailScrolling: ObservableObject {
    weak var scrollView: NSScrollView?

    func move(forward: Bool, page: Bool) -> Bool {
        guard let scrollView, let document = scrollView.documentView else { return false }
        let clip = scrollView.contentView
        let line = max(1, scrollView.verticalLineScroll)
        let distance = page ? max(line, clip.bounds.height - scrollView.verticalPageScroll) : line
        let minimum = document.bounds.minY
        let maximum = max(minimum, document.bounds.maxY - clip.bounds.height)
        var origin = clip.bounds.origin
        origin.y = min(max(origin.y + (forward == document.isFlipped ? distance : -distance), minimum), maximum)
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
        return true
    }
}

/// Locates this sheet's own enclosing native scroller; it installs no window/global event monitor.
private struct BrowserDetailScrollLocator: NSViewRepresentable {
    let scrolling: BrowserDetailScrolling
    func makeNSView(context: Context) -> Locator {
        let view = Locator(); view.scrolling = scrolling; return view
    }
    func updateNSView(_ view: Locator, context: Context) { view.scrolling = scrolling; view.connect() }

    final class Locator: NSView {
        weak var scrolling: BrowserDetailScrolling?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); connect() }
        override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); connect() }
        func connect() {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scrolling?.scrollView = self.enclosingScrollView
            }
        }
    }
}
