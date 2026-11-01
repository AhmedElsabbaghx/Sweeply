import SwiftUI
import AppKit

/// Manual review of known browser cache folders, through the shared Trash route.
struct BrowserCacheView: View {
    private static let tint = Color(red: 0.25, green: 0.60, blue: 0.90)

    @StateObject private var scanJob = ScanCoordinator<BrowserCacheReport>()
    @ObservedObject private var exclusions = ScanExclusions.shared
    @State private var report: BrowserCacheReport?
    @State private var selected: Set<String> = []
    @State private var focusedID: String?
    @State private var runningIDs = BrowserCacheView.currentRunningIDs()
    /// Only the latest load may apply its result.
    @State private var loadToken = 0
    @State private var loadTask: Task<Void, Never>?
    @FocusState private var listFocused: Bool

    private static func currentRunningIDs() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    private var browsers: [BrowserCoverage] { report?.browsers ?? [] }
    private var visibleBrowsers: [BrowserCoverage] { browsers.filter { $0.status != .notFound } }
    /// A cancelled, changed-scope or superseded result is for reading only.
    private var reviewLocked: Bool {
        scanJob.isRunning || scanJob.scopeChanged || scanJob.report?.outcome == .cancelled || report == nil
    }

    private func isRunning(_ browser: BrowserDefinition) -> Bool { runningIDs.contains(browser.bundleID) }

    private func selectable(_ location: BrowserCacheLocation, in browser: BrowserCoverage) -> Bool {
        !reviewLocked && location.item != nil && !isRunning(browser.browser)
    }

    private var selectableLocations: [BrowserCacheLocation] {
        browsers.flatMap { browser in browser.locations.filter { selectable($0, in: browser) } }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScanExclusionsView()
            ScanStatusView(scan: scanJob)
            Divider()
            if scanJob.isRunning {
                ScanningView(text: "بحسب كاش المتصفحات؛ تقدر تلغي الفحص من فوق…")
            } else if visibleBrowsers.isEmpty {
                EmptyStateView(symbol: "globe", title: scanJob.report?.outcome == .cancelled ? "الفحص اتلغى" : "مفيش متصفحات مدعومة ظاهرة",
                               message: "النتيجة تخص المسارات المدعومة بس؛ راجع حالة الفحص ومشاكل القراءة فوق.")
            } else {
                list
            }
            Divider()
            TrashActionBar(items: selectableLocations.filter { selected.contains($0.id) }.compactMap(\.item),
                           validate: validateRunning,
                           onDone: { _ in load() },
                           selectableCount: selectableLocations.count,
                           onSelectAll: { on in selected = on ? Set(selectableLocations.map(\.id)) : [] })
                .disabled(reviewLocked)
        }
        .onAppear(perform: load)
        .onDisappear { loadToken += 1; scanJob.cancel() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in refreshRunning() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in refreshRunning() }
    }

    private var header: some View {
        HStack(spacing: 14) {
            IconTile(symbol: "globe", tint: Self.tint, size: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text("كاش المتصفحات").font(.title2.bold())
                Text("مسارات كاش معروفة لكل متصفح وملف شخصي، بمراجعتك اليدوية").foregroundStyle(.secondary)
            }
            Spacer()
            Button { load() } label: { Label("تحديث", systemImage: "arrow.clockwise") }.disabled(scanJob.isRunning)
        }
        .padding(20)
    }

    private var list: some View {
        List(selection: $focusedID) {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Label("كلمات السر والكوكيز والسجل والجلسات والعلامات المرجعية والإضافات وقواعد البيانات مش بتتعرض هنا ومش بتتنقل.", systemImage: "lock.shield")
                    Label("الحجم مقاس وقت الفحص، والمتصفح بيبني الكاش تاني وقت التصفح، فده مش وعد بمساحة دايمة.", systemImage: "info.circle")
                }
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .selectionDisabled()
                if report?.workLimitReached == true {
                    Label("وصلنا لحد الفحص قبل قياس كل حاجة؛ العناصر اللي ماتقاستش مش متاحة للمراجعة.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Theme.warningText).selectionDisabled()
                }
            }
            ForEach(visibleBrowsers) { browser in
                Section { browserRows(browser) } header: { browserHeader(browser) }
            }
        }
        .listStyle(.inset)
        .focused($listFocused)
        .onKeyPress(keys: [.space]) { press in
            guard press.modifiers.intersection([.control, .option, .command]).isEmpty, let focusedID else { return .ignored }
            guard let location = selectableLocations.first(where: { $0.id == focusedID }) else { return .ignored }
            toggle(location.id)
            return .handled
        }
    }

    private func browserHeader(_ browser: BrowserCoverage) -> some View {
        HStack(spacing: 8) {
            Text(browser.browser.name).font(.headline)
            badge(statusTitle(browser), browser.status == .covered ? Theme.accent : .orange)
            if isRunning(browser.browser) { badge("شغال — اقفله الأول", .orange) }
            Spacer()
        }
        .accessibilityElement(children: .combine)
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
        ForEach(browser.notes, id: \.self) { note in
            Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(Theme.warningText)
                .lineLimit(2).truncationMode(.middle).help(note).selectionDisabled()
        }
        if !browser.unknownFolders.isEmpty {
            let names = browser.unknownFolders.joined(separator: "، ")
            Label("فولدرات كاش مش مربوطة بملف شخصي معروف، ومش بنعرضها للنقل: " + names, systemImage: "questionmark.folder")
                .font(.caption).foregroundStyle(.secondary).lineLimit(2).truncationMode(.tail).help(names).selectionDisabled()
        }
        if browser.status != .unsupported, browser.profiles.isEmpty {
            Text("مفيش ملفات شخصية قدرنا نتعرف عليها.").font(.caption).foregroundStyle(.secondary).selectionDisabled()
        }
        ForEach(browser.profiles) { profile in
            profileHeader(profile).selectionDisabled()
            ForEach(profile.locations.filter { $0.state != .missing }) { location in
                row(location, in: browser).tag(location.id)
            }
        }
    }

    private func profileHeader(_ profile: BrowserProfile) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(profile.displayName).font(.subheadline.bold()).lineLimit(1).truncationMode(.middle).help(profile.displayName)
            if !profile.keptPersonalData.isEmpty {
                Text("محفوظ ومش هيتلمس: " + profile.keptPersonalData.joined(separator: "، "))
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                    .help(profile.keptPersonalData.joined(separator: "، "))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func row(_ location: BrowserCacheLocation, in browser: BrowserCoverage) -> some View {
        let canSelect = selectable(location, in: browser)
        return HStack(spacing: 10) {
            if canSelect {
                Toggle("", isOn: Binding(get: { selected.contains(location.id) }, set: { _ in toggle(location.id) }))
                    .toggleStyle(.checkbox).labelsHidden()
                    .accessibilityLabel("ضيف \(location.name) لمراجعة النقل للسلة")
            } else {
                Image(systemName: "lock.fill").foregroundStyle(.tertiary).frame(width: 14)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(location.name).lineLimit(1)
                Text(location.url.path).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(location.url.path)
                    .environment(\.layoutDirection, .leftToRight)
            }
            Spacer(minLength: 8)
            if location.state != .ready { badge(location.state.title, .gray) }
            if location.size > 0 {
                Text(location.size.bytes).monospacedDigit().foregroundStyle(.secondary)
            }
            Button { NSWorkspace.shared.activateFileViewerSelecting([location.url]) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless)
                .accessibilityLabel("اعرض \(location.name) في Finder")
        }
        .accessibilityElement(children: .contain)
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption2.bold()).lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }

    private func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    /// Selection built while a browser was closed must not survive it opening again.
    private func refreshRunning() {
        runningIDs = Self.currentRunningIDs()
        selected.formIntersection(selectableLocations.map(\.id))
    }

    private func validateRunning() -> String? {
        let live = Self.currentRunningIDs()
        let names = browsers.filter { browser in
            live.contains(browser.browser.bundleID) && browser.locations.contains { selected.contains($0.id) }
        }.map(\.browser.name)
        return names.isEmpty ? nil : names.joined(separator: "، ") + " شغال دلوقتي. اقفله وبعدين جرّب تاني."
    }

    private func load() {
        loadToken += 1
        let token = loadToken
        selected = []
        focusedID = nil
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
