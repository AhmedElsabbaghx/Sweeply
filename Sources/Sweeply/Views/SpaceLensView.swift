import SwiftUI
import AppKit
import QuickLook

/// Browse any folder with its contents sorted by on-disk size, and drill down to find what fills the disk.
struct SpaceLensView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case map = "خريطة", list = "قايمة"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .map
    /// Only user actions in this pane claim focus; opening the pane must leave the sidebar's arrows alone.
    @State private var claimContentFocus = false
    @FocusState private var listFocused: Bool
    @State private var focusedID: String?
    @State private var quickLookURL: URL?
    @State private var path: [URL] = [FS.home]
    @State private var entries: [SpaceEntry] = []
    @State private var selected: Set<String> = []
    @StateObject private var scanJob = ScanCoordinator<[SpaceEntry]>()
    @ObservedObject private var exclusions = ScanExclusions.shared

    private var current: URL { path.last ?? FS.home }
    private var sorted: [SpaceEntry] { entries.sorted { $0.size > $1.size } }
    private var largest: Int64 { max(entries.map(\.size).max() ?? 1, 1) }
    private var trashable: [SpaceEntry] { entries.filter { $0.complete && SafetyGuard.canTrash($0.url) } }
    private var stillMeasuring: Bool { scanJob.isRunning }

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .spaceLens) {
                Button { chooseFolder() } label: { Label("اختار فولدر", systemImage: "folder") }.disabled(stillMeasuring)
                Button { claimContentFocus = true; load(selecting: focusedID) } label: { Label("تحديث", systemImage: "arrow.clockwise") }.disabled(stillMeasuring)
            }
            ScanExclusionsView()
            ScanStatusView(scan: scanJob)
            breadcrumb.disabled(stillMeasuring)
            Divider()
            if stillMeasuring {
                ScanningView(text: "بحسب أحجام المجلدات؛ تقدر تلغي الفحص من فوق…")
            } else if entries.isEmpty {
                EmptyStateView(symbol: "folder", title: scanJob.report?.outcome == .cancelled ? "الفحص اتلغى" : "مفيش نتائج في النطاق اللي اتقرا", message: scanJob.report?.outcome == .partial ? "فيه مشكلة قراءة؛ راجع تفاصيل الفحص فوق." : "المسارات المستثناة مش بتظهر. تقدر تختار مجلد تاني أو تعيد الفحص.")
            } else {
                switch mode {
                case .map:
                    SpaceMapView(entries: sorted, focusedID: $focusedID, reviewed: $selected, claimFocus: $claimContentFocus,
                                 locked: stillMeasuring || scanJob.scopeChanged,
                                 onOpen: open, onShowList: { show(.list) }, onQuickLook: { quickLookURL = $0 })
                case .list:
                    list
                }
            }
            Divider()
            TrashActionBar(items: sorted.filter { selected.contains($0.id) }
                                .map(\.item),
                           onDone: { _ in load() },
                           selectableCount: trashable.count,
                           onSelectAll: { on in selected = on ? Set(trashable.map(\.id)) : [] })
                .disabled(stillMeasuring || scanJob.scopeChanged)
        }
        .onAppear { if entries.isEmpty { load() } }
        .onDisappear { scanJob.cancel() }
        .quickLookPreview($quickLookURL)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            // Row selection only follows the preview; review for Trash stays on each row's checkbox.
            List(sorted, selection: $focusedID) { entry in row(entry) }
                .listStyle(.inset)
                .contextMenu(forSelectionType: String.self, menu: { _ in EmptyView() }, primaryAction: { ids in
                    if let id = ids.first, let entry = sorted.first(where: { $0.id == id }), entry.isDirectory { open(entry.url) }
                })
                .focused($listFocused)
                .onKeyPress(keys: [.space]) { press in
                    guard press.modifiers.intersection([.control, .option, .command]).isEmpty else { return .ignored }
                    guard let id = focusedID, let entry = sorted.first(where: { $0.id == id }), !entry.isDirectory else { return .ignored }
                    quickLookURL = entry.url
                    return .handled
                }
                .onAppear {
                    if let focusedID { proxy.scrollTo(focusedID) }
                    guard claimContentFocus else { return }
                    claimContentFocus = false
                    listFocused = true
                }
        }
    }

    private func show(_ next: Mode) {
        guard next != mode else { return }
        claimContentFocus = true
        mode = next
    }

    private var breadcrumb: some View {
        HStack(spacing: 8) {
            Button { goUp() } label: { Label("لفوق", systemImage: "chevron.right") }
                .disabled(path.count < 2)
            crumbs
            Picker("طريقة العرض", selection: Binding(get: { mode }, set: { show($0) })) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 130)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    private var crumbs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(path.enumerated()), id: \.offset) { index, url in
                    if index > 0 { Image(systemName: "chevron.left").font(.caption).foregroundStyle(.tertiary) }
                    Button(url == FS.home ? "الرئيسية" : url.lastPathComponent) {
                        let child = index + 1 < path.count ? path[index + 1].standardizedFileURL.path : focusedID
                        path = Array(path.prefix(index + 1))
                        claimContentFocus = true
                        load(selecting: child)
                    }
                    .buttonStyle(.borderless)
                    .fontWeight(index == path.count - 1 ? .bold : .regular)
                }
                if stillMeasuring {
                    ProgressView().controlSize(.small).padding(.leading, 8)
                    Text("بحسب الأحجام…").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func row(_ entry: SpaceEntry) -> some View {
        let canTrash = entry.complete && SafetyGuard.canTrash(entry.url)
        return HStack(spacing: 10) {
            if canTrash {
                Toggle("", isOn: Binding(
                    get: { selected.contains(entry.id) },
                    set: { if $0 { selected.insert(entry.id) } else { selected.remove(entry.id) } }))
                    .toggleStyle(.checkbox).labelsHidden()
                    .accessibilityLabel("ضيف " + entry.url.lastPathComponent + " لمراجعة النقل للسلة")
                    .disabled(stillMeasuring || scanJob.scopeChanged)
            } else {
                Image(systemName: "lock.fill").foregroundStyle(.tertiary).frame(width: 14)
                    .help(entry.complete ? (SafetyGuard.reason(entry.url) ?? "") : "الحجم المقاس جزئي؛ أعد الفحص بعد مراجعة مشاكل القراءة")
                    .accessibilityLabel(entry.complete ? "محمي من النقل" : "حجم جزئي، مش متاح للنقل")
            }
            Image(nsImage: NSWorkspace.shared.icon(forFile: entry.url.path)).resizable().frame(width: 24, height: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                GeometryReader { geo in
                    Capsule().fill(Pane.spaceLens.tint.opacity(0.12))
                        .overlay(alignment: .leading) {
                            Capsule().fill(Pane.spaceLens.tint.gradient)
                                .frame(width: geo.size.width * CGFloat(Double(entry.size) / Double(largest)))
                        }
                }
                .frame(height: 6)
                .accessibilityHidden(true)
            }
            Group {
                Text(entry.size.bytes + (entry.complete ? "" : " — جزئي")).monospacedDigit()
            }
            .frame(width: 80, alignment: .trailing)
            if entry.isDirectory {
                Button { open(entry.url) } label: { Image(systemName: "chevron.left.circle.fill") }
                    .disabled(stillMeasuring)
                    .buttonStyle(.borderless).help("افتح الفولدر")
                    .accessibilityLabel("افتح الفولدر " + entry.url.lastPathComponent)
            } else {
                Button { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.borderless).help("اعرضه في Finder")
                    .accessibilityLabel("اعرض " + entry.url.lastPathComponent + " في Finder")
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private func goUp() {
        guard path.count > 1, !scanJob.isRunning else { return }
        let child = current.standardizedFileURL.path
        path.removeLast()
        claimContentFocus = true
        load(selecting: child)
    }

    private func open(_ url: URL) {
        guard !scanJob.isRunning else { return }
        path.append(url)
        claimContentFocus = true
        load()
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url {
            path = [url]
            claimContentFocus = true
            load()
        }
    }

    private func load(selecting target: String? = nil) {
        guard !scanJob.isRunning else { return }
        selected = []; entries = []; focusedID = nil
        let dir = current
        let announce = claimContentFocus
        Task {
            let report = await scanJob.run { SpaceScanner.scan(dir, context: $0) }
            guard current == dir else { return }
            entries = report.outcome == .cancelled ? [] : report.value
            if let target, entries.contains(where: { $0.id == target }) { focusedID = target }
            // An empty result draws nothing that can take focus, and a stale claim must not fire later.
            if entries.isEmpty { claimContentFocus = false }
            guard announce else { return }
            AccessibilityNotification.Announcement(dir.lastPathComponent + "، \(entries.count) عنصر").post()
        }
    }
}
