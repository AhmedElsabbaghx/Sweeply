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
                Button { load() } label: { Label("تحديث", systemImage: "arrow.clockwise") }.disabled(stillMeasuring)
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
                    SpaceMapView(entries: sorted, focusedID: $focusedID, reviewed: $selected,
                                 locked: stillMeasuring || scanJob.scopeChanged,
                                 onOpen: open, onShowList: { mode = .list }, onQuickLook: { quickLookURL = $0 })
                case .list:
                    List(sorted) { entry in row(entry) }
                        .listStyle(.inset)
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

    private var breadcrumb: some View {
        HStack(spacing: 8) {
            Button { goUp() } label: { Label("لفوق", systemImage: "chevron.right") }
                .disabled(path.count < 2)
            crumbs
            Picker("طريقة العرض", selection: $mode) {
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
                        path = Array(path.prefix(index + 1))
                        load()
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
                    .disabled(stillMeasuring || scanJob.scopeChanged)
            } else {
                Image(systemName: "lock.fill").foregroundStyle(.tertiary).frame(width: 14)
                    .help(entry.complete ? (SafetyGuard.reason(entry.url) ?? "") : "الحجم المقاس جزئي؛ أعد الفحص بعد مراجعة مشاكل القراءة")
            }
            Image(nsImage: NSWorkspace.shared.icon(forFile: entry.url.path)).resizable().frame(width: 24, height: 24)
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
            }
            Group {
                Text(entry.size.bytes + (entry.complete ? "" : " — جزئي")).monospacedDigit()
            }
            .frame(width: 80, alignment: .trailing)
            if entry.isDirectory {
                Button { open(entry.url) } label: { Image(systemName: "chevron.left.circle.fill") }
                    .disabled(stillMeasuring)
                    .buttonStyle(.borderless).help("افتح الفولدر")
            } else {
                Button { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.borderless).help("اعرضه في Finder")
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if entry.isDirectory { open(entry.url) } }
    }

    private func goUp() {
        guard path.count > 1, !scanJob.isRunning else { return }
        path.removeLast()
        load()
    }

    private func open(_ url: URL) {
        guard !scanJob.isRunning else { return }
        path.append(url)
        load()
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url {
            path = [url]
            load()
        }
    }

    private func load() {
        guard !scanJob.isRunning else { return }
        selected = []; entries = []; focusedID = nil
        let dir = current
        Task {
            let report = await scanJob.run { SpaceScanner.scan(dir, context: $0) }
            guard current == dir else { return }
            entries = report.outcome == .cancelled ? [] : report.value
        }
    }
}
