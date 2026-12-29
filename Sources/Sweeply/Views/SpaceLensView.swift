// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import AppKit
import QuickLook

/// Browse any folder with its contents sorted by on-disk size, and drill down to find what fills the disk.
struct SpaceLensView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case map = "خريطة", list = "قايمة"
        var id: String { rawValue }
    }

    private enum ListOrder: String, CaseIterable, Identifiable {
        case size = "الحجم", name = "الاسم"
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
    /// Same entries in the list's order, rebuilt only when they or the order change.
    @State private var rows: [SpaceEntry] = []
    @State private var listOrder: ListOrder = .size
    @State private var listing: SpaceListing?
    @State private var reusedAge: TimeInterval?
    @State private var selected: Set<String> = []
    @State private var cache = SpaceResultCache()
    /// Only the latest navigation may apply its result.
    @State private var loadToken = 0
    @State private var loadTask: Task<Void, Never>?
    @StateObject private var scanJob = ScanCoordinator<SpaceListing>()
    @ObservedObject private var exclusions = ScanExclusions.shared

    private var current: URL { path.last ?? FS.home }
    private var largest: Int64 { max(entries.first?.size ?? 1, 1) }
    private var stillMeasuring: Bool { scanJob.isRunning }
    private var wasCancelled: Bool { scanJob.report?.outcome == .cancelled }
    /// Only a finished, fresh scan of this folder can be reviewed; earlier or interrupted results are for reading.
    private var reviewable: Set<String> {
        guard !stillMeasuring, !wasCancelled, !scanJob.scopeChanged, reusedAge == nil else { return [] }
        return listing?.trashableIDs ?? []
    }
    private var reviewLocked: Bool { reviewable.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .spaceLens) {
                Button { chooseFolder() } label: { Label(AppLanguage.text("اختار فولدر", "Choose folder"), systemImage: "folder") }
                Button { claimContentFocus = true; load(selecting: focusedID) } label: { Label(AppLanguage.text("تحديث", "Refresh"), systemImage: "arrow.clockwise") }.disabled(stillMeasuring)
            }
            ScanExclusionsView()
            ScanStatusView(scan: scanJob, coverageNotes: scanJob.report?.value.workLimitReached == true
                           ? [AppLanguage.text("الفحص وصل لحد القراءة. فيه عناصر أحجامها ما اتقاستش.", "The scan reached its reading limit. Some item sizes were not measured.")] : [])
            breadcrumb
            notes
            if stillMeasuring && entries.isEmpty {
                ScanningView(text: AppLanguage.text("بحسب أحجام المجلدات؛ تقدر تلغي الفحص من فوق…", "Measuring folder sizes. You can cancel above…"))
            } else if entries.isEmpty {
                EmptyStateView(symbol: "folder", title: wasCancelled ? AppLanguage.text("الفحص اتلغى", "Scan cancelled") : AppLanguage.text("مفيش نتائج في النطاق اللي اتقرا", "No results in the readable scope"), message: scanJob.report?.outcome == .partial ? AppLanguage.text("فيه مشكلة قراءة؛ راجع تفاصيل الفحص فوق.", "A reading problem occurred. Review scan details above.") : AppLanguage.text("المسارات المستثناة مش بتظهر. تقدر تختار مجلد تاني أو تعيد الفحص.", "Excluded locations are hidden. Choose another folder or scan again."))
            } else {
                switch mode {
                case .map:
                    SpaceMapView(entries: entries, focusedID: $focusedID, reviewed: $selected, claimFocus: $claimContentFocus,
                                 locked: reviewLocked,
                                 omitted: (listing?.omittedCount ?? 0, listing?.omittedSize ?? 0),
                                 reviewable: reviewable,
                                 onOpen: open, onShowList: { switchMode(.list) }, onQuickLook: { quickLookURL = $0 })
                case .list:
                    list
                }
            }
            // A stale selection is filtered here as well, so it cannot reach review once results change.
            TrashActionBar(items: entries.filter { selected.contains($0.id) && reviewable.contains($0.id) }
                                .map(\.item),
                           onDone: { _ in cache.removeAll(); load() },
                           selectableCount: reviewable.count,
                           onSelectAll: { on in selected = on ? reviewable : [] })
                .disabled(reviewLocked)
        }
        .onAppear { if entries.isEmpty { load() } }
        .onDisappear { scanJob.cancel() }
        .quickLookPreview($quickLookURL)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            // Row selection only follows the preview; review for Trash stays on each row's checkbox.
            List(rows, selection: $focusedID) { entry in row(entry) }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .contextMenu(forSelectionType: String.self, menu: { _ in EmptyView() }, primaryAction: { ids in
                    if let id = ids.first, let entry = rows.first(where: { $0.id == id }), entry.isDirectory { open(entry.url) }
                })
                .focused($listFocused)
                .onKeyPress(keys: [.space]) { press in
                    guard press.modifiers.intersection([.control, .option, .command]).isEmpty else { return .ignored }
                    guard let id = focusedID, let entry = rows.first(where: { $0.id == id }), !entry.isDirectory else { return .ignored }
                    quickLookURL = entry.url
                    return .handled
                }
                .onAppear {
                    if let focusedID { Task { @MainActor in proxy.scrollTo(focusedID) } }
                    takeClaimedListFocus()
                }
                // A reused result keeps the list alive across navigation.
                .onChange(of: claimContentFocus) { takeClaimedListFocus() }
                // Deferred: selection changes can arrive from inside the table's own update.
                .onChange(of: focusedID) { if let focusedID { Task { @MainActor in proxy.scrollTo(focusedID) } } }
        }
    }

    private func takeClaimedListFocus() {
        guard claimContentFocus, mode == .list else { return }
        claimContentFocus = false
        listFocused = true
    }

    /// What this result is not: earlier, interrupted, or cut short. Single lines, so the pane's height stays bounded.
    @ViewBuilder private var notes: some View {
        let lines = noteLines
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(lines, id: \.self) { line in
                    Label(line, systemImage: "info.circle").font(.caption).foregroundStyle(Theme.warningText)
                        .lineLimit(1).truncationMode(.tail).help(line)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
    }

    private var noteLines: [String] {
        var lines: [String] = []
        if let reusedAge {
            let age = AppLanguage.duration(minutes: Int(reusedAge / 60))
            lines.append(AppLanguage.text("نتيجة سابقة من \(age)، للعرض بس؛ المراجعة والنقل متوقفين لحد فحص جديد.", "Previous result, \(age) old, for review only. Selection and moving are locked until a new scan."))
        } else if wasCancelled, !entries.isEmpty {
            lines.append(AppLanguage.text("الفحص اتلغى؛ ده اللي اتقاس قبل الإلغاء بس، ومش كل محتوى الفولدر.", "Scan cancelled. These sizes cover only items measured before cancellation."))
        }
        guard let listing, reusedAge == nil else { return lines }
        if listing.omittedCount > 0 {
            let unknown = listing.omittedIncomplete > 0 ? AppLanguage.text("، ومنهم \(listing.omittedIncomplete) قياسهم جزئي", ", including \(listing.omittedIncomplete) partially measured") : ""
            lines.append(AppLanguage.text("بنعرض \(AppLanguage.items(listing.entries.count)) بالأسماء. محسوب كمان في المجموع من غير أسماء: \(AppLanguage.items(listing.omittedCount))\(unknown).", "Showing \(AppLanguage.items(listing.entries.count)) by name. Also in the total, without names: \(AppLanguage.items(listing.omittedCount))\(unknown)."))
        }
        if listing.workLimitReached { lines.append(AppLanguage.text("وصلنا لحد الفحص قبل قياس كل حاجة، فالأحجام أقل من الحقيقة.", "The scan stopped at its limit before everything was measured. Sizes may be understated.")) }
        if listing.skippedVolumes > 0 { lines.append(AppLanguage.text("وحدات تخزين تانية اتخطيناها: \(listing.skippedVolumes). مش محسوبة في الأحجام.", "Other volumes skipped: \(listing.skippedVolumes). Their sizes are excluded.")) }
        return lines
    }

    private func switchMode(_ next: Mode) {
        guard next != mode else { return }
        claimContentFocus = true
        mode = next
    }

    private var breadcrumb: some View {
        HStack(spacing: 8) {
            Button { goUp() } label: { Label(AppLanguage.text("لفوق", "Up"), systemImage: "chevron.backward") }
                .disabled(path.count < 2)
                .keyboardShortcut(.upArrow, modifiers: .command)
                .help(AppLanguage.text("ارجع للفولدر اللي فوق (Command مع السهم لفوق)", "Go to parent folder (Command-Up)"))
            crumbs
            if mode == .list {
                Picker(AppLanguage.text("رتّب القايمة حسب", "Sort list by"), selection: $listOrder) {
                    ForEach(ListOrder.allCases) { Text(AppLanguage.localized($0.rawValue)).tag($0) }
                }
                .labelsHidden()
                .frame(width: 90)
                .onChange(of: listOrder) { rebuildRows() }
            }
            Picker(AppLanguage.text("طريقة العرض", "View"), selection: Binding(get: { mode }, set: { switchMode($0) })) {
                ForEach(Mode.allCases) { Text(AppLanguage.localized($0.rawValue)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 130)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    private var crumbs: some View {
        ScrollViewReader { proxy in
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(path.enumerated()), id: \.offset) { index, url in
                    if index > 0 { Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.tertiary) }
                    Button(url == FS.home ? AppLanguage.text("الرئيسية", "Home") : AppLanguage.isolated(url.lastPathComponent)) {
                        let child = index + 1 < path.count ? path[index + 1].standardizedFileURL.path : focusedID
                        path = Array(path.prefix(index + 1))
                        claimContentFocus = true
                        load(selecting: child)
                    }
                    .buttonStyle(.borderless)
                    .fontWeight(index == path.count - 1 ? .bold : .regular)
                    .id(index)
                }
                if stillMeasuring {
                    ProgressView().controlSize(.small).padding(.leading, 8)
                    Text(AppLanguage.text("بحسب الأحجام…", "Measuring…")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        // A deep path must keep the current folder in view.
        .onChange(of: path.count) { proxy.scrollTo(path.count - 1) }
        }
    }

    private func row(_ entry: SpaceEntry) -> some View {
        let canTrash = entry.complete && !entry.isReused && (listing?.trashableIDs.contains(entry.id) ?? false)
        return HStack(spacing: 10) {
            if canTrash {
                Toggle("", isOn: Binding(
                    get: { selected.contains(entry.id) },
                    set: { if $0 { selected.insert(entry.id) } else { selected.remove(entry.id) } }))
                    .toggleStyle(.checkbox).labelsHidden()
                    .accessibilityLabel(AppLanguage.text("ضيف ", "Add ") + entry.url.lastPathComponent + AppLanguage.text(" لمراجعة النقل للسلة", " to Trash review"))
                    .disabled(reviewLocked)
            } else {
                Image(systemName: "lock.fill").foregroundStyle(.tertiary).frame(width: 14)
                    .help(entry.isReused ? AppLanguage.text("نتيجة سابقة؛ استنى الفحص الجديد", "Previous result. Wait for the new scan") : entry.complete ? (SafetyGuard.reason(entry.url) ?? "") : AppLanguage.text("الحجم المقاس جزئي؛ أعد الفحص بعد مراجعة مشاكل القراءة", "Partial size. Review reading problems and scan again"))
                    .accessibilityLabel(entry.isReused ? AppLanguage.text("نتيجة سابقة، مش متاحة للنقل", "Previous result, unavailable to move") : entry.complete ? AppLanguage.text("محمي من النقل", "Protected from moving") : AppLanguage.text("حجم جزئي، مش متاح للنقل", "Partial size, unavailable to move"))
            }
            Image(nsImage: NSWorkspace.shared.icon(forFile: entry.url.path)).resizable().frame(width: 24, height: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.url.lastPathComponent).lineLimit(1).truncationMode(.middle).help(entry.url.lastPathComponent).ownDirection(entry.url.lastPathComponent)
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
                Text(entry.size.bytes + (entry.complete ? "" : AppLanguage.text(" — جزئي", " — partial"))).monospacedDigit()
            }
            .frame(width: 80, alignment: .trailing)
            if entry.isDirectory {
                Button { open(entry.url) } label: { Image(systemName: "chevron.forward.circle.fill") }
                    .buttonStyle(.borderless).help(AppLanguage.text("افتح الفولدر", "Open folder"))
                    .accessibilityLabel(AppLanguage.text("افتح الفولدر ", "Open folder ") + entry.url.lastPathComponent)
            } else {
                Button { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.borderless).help(AppLanguage.text("اعرضه في Finder", "Show in Finder"))
                    .accessibilityLabel(AppLanguage.text("اعرض ", "Show ") + entry.url.lastPathComponent + AppLanguage.text(" في Finder", " in Finder"))
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .glassRowBackground(selected: selected.contains(entry.id) || focusedID == entry.id)
    }

    private func goUp() {
        guard path.count > 1 else { return }
        let child = current.standardizedFileURL.path
        path.removeLast()
        claimContentFocus = true
        load(selecting: child)
    }

    private func open(_ url: URL) {
        path.append(url)
        claimContentFocus = true
        load()
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.prompt = AppLanguage.text("اختار", "Choose")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url {
            path = [url]
            claimContentFocus = true
            load()
        }
    }

    private func show(_ newEntries: [SpaceEntry], selecting target: String?) {
        entries = newEntries
        rebuildRows()
        if let focusedID, newEntries.contains(where: { $0.id == focusedID }) { return }
        focusedID = target.flatMap { id in newEntries.contains { $0.id == id } ? id : nil }
    }

    private func rebuildRows() {
        rows = listOrder == .size ? entries : entries.sorted {
            $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
        }
    }

    /// Navigation supersedes a running scan, whose result is then ignored. An earlier result of this folder
    /// is displayed at once when available, and every visit still rescans before anything can be reviewed.
    private func load(selecting target: String? = nil) {
        loadToken += 1
        let token = loadToken
        selected = []; focusedID = nil; listing = nil
        let dir = current
        let policy = ExclusionPolicy.current
        let announce = claimContentFocus
        if let reused = cache.lookup(dir, policy: policy) {
            reusedAge = reused.age
            show(reused.entries, selecting: target)
        } else {
            reusedAge = nil
            show([], selecting: nil)
        }
        scanJob.cancel()
        let previous = loadTask
        loadTask = Task {
            await previous?.value
            guard token == loadToken else { return }
            let report = await scanJob.run(exclusions: policy) { SpaceScanner.scanListing(dir, context: $0) }
            guard token == loadToken else { return }
            if report.outcome == .cancelled {
                // An earlier complete picture stays on screen; otherwise show what was measured, marked as interrupted.
                if reusedAge == nil {
                    listing = report.value
                    show(report.value.entries, selecting: target)
                }
            } else {
                reusedAge = nil
                listing = report.value
                cache.store(report.value, policy: policy)
                show(report.value.entries, selecting: target)
            }
            // An empty result draws nothing that can take focus, and a stale claim must not fire later.
            if entries.isEmpty { claimContentFocus = false }
            guard announce else { return }
            AccessibilityNotification.Announcement(dir.lastPathComponent + AppLanguage.text("، ", ", ") + AppLanguage.items(entries.count)).post()
        }
    }
}
