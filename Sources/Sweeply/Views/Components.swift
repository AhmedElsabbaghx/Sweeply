// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import AppKit

enum Theme {
    static let accent = Color(nsColor: SweeplyPalette.accent)
    static let deep = Color(red: 0.03, green: 0.28, blue: 0.23)
    static let mint = Color(red: 0.45, green: 0.89, blue: 0.72)
    static let brand = LinearGradient(colors: [deep, Color(red: 0.03, green: 0.57, blue: 0.43), mint], startPoint: .bottomLeading, endPoint: .topTrailing)
    static let background = Color(nsColor: SweeplyPalette.background)
    static let card = Color(nsColor: SweeplyPalette.card)
    static let warningText = Color(nsColor: SweeplyPalette.warning)
    // Additive aliases; existing component APIs remain source-compatible.
    static let subtle = Color(nsColor: SweeplyPalette.subtle)
    static let border = Color(nsColor: SweeplyPalette.border)
    static let secondaryText = Color(nsColor: SweeplyPalette.secondary)
    static let onAccent = Color(nsColor: SweeplyPalette.onAccent)
    static let accentInk = Color(nsColor: SweeplyPalette.accentInk)
    static let glassFill = Color(nsColor: SweeplyPalette.glassFill)
    static let glassEdge = Color(nsColor: SweeplyPalette.glassEdge)
    static let glassGlow = Color(nsColor: SweeplyPalette.glassGlow)
}

/// The Sweeply mark: a dark glass tile with a glowing sweep and a spark, matching the app icon.
struct LogoMark: View {
    var size: CGFloat
    private let mint = Color(red: 0.37, green: 0.94, blue: 0.69)
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.13, green: 0.15, blue: 0.15), Color(red: 0.04, green: 0.05, blue: 0.05)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(.white.opacity(0.28)))
            Circle()
                .trim(from: 0, to: 0.76)
                .stroke(AngularGradient(colors: [mint.opacity(0), mint], center: .center, startAngle: .zero, endAngle: .degrees(274)),
                        style: StrokeStyle(lineWidth: size * 0.075, lineCap: .round))
                .frame(width: size * 0.56, height: size * 0.56)
                .rotationEffect(.degrees(50))
                .shadow(color: mint.opacity(0.6), radius: size * 0.05)
            Image(systemName: "sparkle")
                .font(.system(size: size * 0.3, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .environment(\.layoutDirection, .leftToRight)
    }
}

struct IconTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 40

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(tint.opacity(0.13))
            .overlay(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(tint.opacity(0.18)))
            .overlay(Image(systemName: symbol).font(.system(size: size * 0.46, weight: .semibold)).foregroundStyle(tint))
            .frame(width: size, height: size)
    }
}

struct PaneHeader<Trailing: View>: View {
    let pane: Pane
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            IconTile(symbol: pane.symbol, tint: Theme.accent, size: 46)
            VStack(alignment: .leading, spacing: 3) {
                titleText
                Text(AppLanguage.localized(pane.subtitle)).font(.callout).foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            trailing
        }
        .padding(20)
    }

    /// The first word stays bright and the rest fades, as one title for VoiceOver.
    private var titleText: some View {
        let words = pane.title.split(separator: " ", maxSplits: 1).map(String.init)
        return HStack(spacing: 7) {
            Text(words[0]).foregroundStyle(.primary)
            if words.count > 1 { Text(words[1]).foregroundStyle(.primary.opacity(0.5)) }
        }
        .font(.system(size: 28, weight: .semibold))
        .lineLimit(1).minimumScaleFactor(0.8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pane.title)
        .accessibilityAddTraits(.isHeader)
    }
}

extension PaneHeader where Trailing == EmptyView {
    init(pane: Pane) { self.init(pane: pane) { EmptyView() } }
}

struct BrandButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { BrandButton(configuration: configuration) }

    private struct BrandButton: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovered = false
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
            configuration.label
                .font(.body.weight(.semibold))
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(LinearGradient(colors: [Theme.accent.opacity(lit ? 0.46 : 0.3), Theme.accent.opacity(lit ? 0.22 : 0.13)], startPoint: .top, endPoint: .bottom), in: shape)
                .overlay(shape.strokeBorder(Theme.accent.opacity(0.6)))
                .foregroundStyle(Theme.accentInk)
                .contentShape(shape)
                .shadow(color: isEnabled ? Theme.accent.opacity(lit ? 0.5 : 0.24) : .clear, radius: lit ? 18 : 11)
                .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.42)
                .scaleEffect(reduceMotion ? 1 : configuration.isPressed ? 0.965 : lit ? 1.035 : 1)
                .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.62), value: configuration.isPressed)
                .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.6), value: lit)
                .onHover { hovered = $0 }
        }
        private var lit: Bool { hovered && isEnabled }
    }
}

struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 16) {
            IconTile(symbol: symbol, tint: Theme.accent, size: 68).accessibilityHidden(true)
            Text(AppLanguage.localized(title)).font(.system(size: 20, weight: .semibold))
            Text(AppLanguage.localized(message)).font(.callout).foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center).frame(maxWidth: 420)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ScanningView: View {
    let text: String
    var count: Int? = nil
    var body: some View {
        VStack(spacing: 18) {
            // The app list column is narrower than the large capsule.
            ViewThatFits(in: .horizontal) {
                ScanCapsule(count: count, width: 340)
                ScanCapsule(count: count, width: 240)
            }
            Text(AppLanguage.localized(text)).font(.callout).foregroundStyle(Theme.secondaryText).multilineTextAlignment(.center).frame(maxWidth: 380)
            Text(AppLanguage.text("فحص فقط؛ انت بتراجع وتختار قبل أي نقل.", "Scan only. Review and select before any move.")).font(.caption).foregroundStyle(Theme.secondaryText)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Item rows & checklists

private extension String {
    /// Slashes and "~" are neutral characters, so a path inside right-to-left text reads scrambled.
    var looksLikePath: Bool { hasPrefix("~/") || hasPrefix("/") }
}

struct ItemRow: View {
    let item: CleanItem
    @Binding var isOn: Bool
    var showCheckbox = true
    var selectionEnabled = true
    let showDetails: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if showCheckbox {
                Toggle("", isOn: $isOn).toggleStyle(.checkbox).labelsHidden()
                    .disabled(!selectionEnabled)
                    .accessibilityLabel(isOn ? AppLanguage.text("شيل \(item.name) من مراجعة النقل للسلة", "Remove \(item.name) from Trash review") : AppLanguage.text("ضيف \(item.name) لمراجعة النقل للسلة", "Add \(item.name) to Trash review"))
            }
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable().frame(width: 24, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(1).truncationMode(.middle).help(item.name).ownDirection(item.name)
                let location = item.detail ?? item.url.deletingLastPathComponent().path.replacingOccurrences(of: FS.home.path, with: "~")
                Text(location.looksLikePath ? location : AppLanguage.localized(location))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    .environment(\.layoutDirection, location.looksLikePath ? .leftToRight : AppLanguage.layoutDirection)
            }
            Spacer()
            // Always available, so a truncated name stays readable without a pointer and while selection is locked.
            Button(action: showDetails) { Image(systemName: "info.circle") }
                .buttonStyle(.borderless)
                .help(AppLanguage.text("اقرأ التفاصيل كاملة", "Read full details"))
                .accessibilityLabel(AppLanguage.text("تفاصيل ", "Details ") + item.name)
            if let date = item.modified {
                Text(date, format: .dateTime.year().month().day().locale(AppLanguage.locale)).font(.caption).foregroundStyle(.secondary)
                    .frame(minWidth: 88, alignment: .trailing)
            }
            Text(item.size.bytes).monospacedDigit().frame(minWidth: 72, alignment: .trailing)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help(AppLanguage.text("اعرضه في Finder", "Show in Finder"))
            .accessibilityLabel(AppLanguage.text("اعرض \(item.name) في Finder", "Show \(item.name) in Finder"))
        }
        .padding(.vertical, 6)
    }
}

/// Full name, reason and path for one item. Escape closes it.
struct ItemDetailSheet: View {
    let item: CleanItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(AppLanguage.text("تفاصيل العنصر", "Item details")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(AppLanguage.text("تم", "Done")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Divider()
            KeyboardScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(item.name).font(.headline).textSelection(.enabled).ownDirection(item.name)
                    if let detail = item.detail, !detail.isEmpty {
                        Text(AppLanguage.localized(detail)).textSelection(.enabled)
                            .environment(\.layoutDirection, detail.looksLikePath ? .leftToRight : AppLanguage.layoutDirection)
                    }
                    Divider()
                    Text(AppLanguage.text("المسار", "Path")).font(.caption).foregroundStyle(.secondary)
                    Text(item.url.path).font(.caption).foregroundStyle(.secondary)
                        .environment(\.layoutDirection, .leftToRight)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 12)
            }
        }
        .padding(24)
        .frame(width: 560, height: 360)
        .glassSheet()
        .environment(\.layoutDirection, AppLanguage.layoutDirection)
    }
}

/// Bounded native scrolling that also follows arrows and Page Up/Down without Full Keyboard Access.
struct KeyboardScrollView<Content: View>: View {
    @ViewBuilder let content: Content
    @StateObject private var scrolling = KeyboardScrolling()
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView {
            content.background(KeyboardScrollLocator(scrolling: scrolling).accessibilityHidden(true))
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(keys: [.upArrow, .downArrow, .pageUp, .pageDown], phases: [.down, .repeat]) { press in
            guard press.modifiers.intersection([.control, .option, .command]).isEmpty else { return .ignored }
            return scrolling.move(forward: press.key == .downArrow || press.key == .pageDown,
                                  page: press.key == .pageUp || press.key == .pageDown) ? .handled : .ignored
        }
        .onAppear { focused = true }
    }
}

/// Scroll by visible distance, so a single section longer than the viewport remains keyboard-readable.
@MainActor
private final class KeyboardScrolling: ObservableObject {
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

/// Locates this view's own enclosing native scroller; it installs no window/global event monitor.
private struct KeyboardScrollLocator: NSViewRepresentable {
    let scrolling: KeyboardScrolling
    func makeNSView(context: Context) -> Locator {
        let view = Locator(); view.scrolling = scrolling; return view
    }
    func updateNSView(_ view: Locator, context: Context) { view.scrolling = scrolling; view.connect() }

    final class Locator: NSView {
        weak var scrolling: KeyboardScrolling?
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

/// Keyboard parity for review lists: arrows move, Space toggles, Return reads, Escape comes back to the same row.
private struct ChecklistKeyboard: ViewModifier {
    @Binding var detail: CleanItem?
    let rowID: UUID?
    /// Returns false when Space has nothing to do on this row, so it stays with the system.
    let toggle: (UUID) -> Bool
    /// Returns false when Return has nothing to do on this row.
    let activate: (UUID) -> Bool
    @FocusState private var listFocused: Bool

    func body(content: Content) -> some View {
        content
            .focused($listFocused)
            // Down only, so holding a key cannot flip a checkbox repeatedly. Modified keys stay with VoiceOver and the system.
            .onKeyPress(keys: [.space, .return], phases: .down) { press in
                guard press.modifiers.intersection([.control, .option, .command]).isEmpty, let rowID else { return .ignored }
                return (press.key == .return ? activate(rowID) : toggle(rowID)) ? .handled : .ignored
            }
            .sheet(item: $detail, onDismiss: { listFocused = true }) { ItemDetailSheet(item: $0) }
    }
}

/// A flat review list. Reading stays available when selection is locked.
struct ItemChecklist: View {
    let items: [CleanItem]
    @Binding var selected: Set<UUID>
    var selectionEnabled = true
    @State private var rowID: UUID?
    @State private var detail: CleanItem?

    var body: some View {
        List(items, selection: $rowID) { item in
            ItemRow(item: item, isOn: Binding(
                get: { selected.contains(item.id) },
                set: {
                    guard selectionEnabled else { return }
                    if $0 { selected.insert(item.id) } else { selected.remove(item.id) }
                }), selectionEnabled: selectionEnabled, showDetails: { detail = item })
                .tag(item.id)
                .glassRowBackground(selected: selected.contains(item.id))
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .modifier(ChecklistKeyboard(detail: $detail, rowID: rowID, toggle: { id in
            guard selectionEnabled, items.contains(where: { $0.id == id }) else { return false }
            if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
            return true
        }, activate: { id in
            guard let item = items.first(where: { $0.id == id }) else { return false }
            detail = item
            return true
        }))
    }
}

struct GroupedChecklist: View {
    let groups: [CleanGroup]
    @Binding var selected: Set<UUID>
    var expandedByDefault = false
    var groupTitlesAreFilenames = false
    var selectionEnabled = true
    @State private var rowID: UUID?
    @State private var detail: CleanItem?
    @State private var expansionState = ChecklistExpansion()

    var body: some View {
        List(selection: $rowID) {
            ForEach(groups) { group in
                GroupSection(group: group, title: groupTitlesAreFilenames ? group.title : AppLanguage.localized(group.title), selected: $selected, expanded: expansion(group),
                             selectionEnabled: selectionEnabled, showDetails: { detail = $0 })
            }
        }
        .listStyle(.inset(alternatesRowBackgrounds: false))
        .scrollContentBackground(.hidden)
        .modifier(ChecklistKeyboard(detail: $detail, rowID: rowID, toggle: toggle, activate: activate))
    }

    private func expansion(_ group: CleanGroup) -> Binding<Bool> {
        Binding(get: { expansionState.isExpanded(group, defaultExpanded: expandedByDefault) },
                set: { expansionState.setExpanded($0, for: group, defaultExpanded: expandedByDefault) })
    }

    private func toggle(_ id: UUID) -> Bool {
        guard selectionEnabled else { return false }
        if let group = groups.first(where: { $0.id == id }) {
            let on = !group.items.allSatisfy { selected.contains($0.id) }
            group.items.forEach { if on { selected.insert($0.id) } else { selected.remove($0.id) } }
            return true
        }
        guard groups.contains(where: { $0.items.contains { $0.id == id } }) else { return false }
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
        return true
    }

    private func activate(_ id: UUID) -> Bool {
        if let group = groups.first(where: { $0.id == id }) {
            expansion(group).wrappedValue.toggle()
            return true
        }
        guard let item = groups.lazy.flatMap(\.items).first(where: { $0.id == id }) else { return false }
        detail = item
        return true
    }
}

private struct GroupSection: View {
    let group: CleanGroup
    let title: String
    @Binding var selected: Set<UUID>
    @Binding var expanded: Bool
    let selectionEnabled: Bool
    let showDetails: (CleanItem) -> Void

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            ForEach(group.items) { item in
                ItemRow(item: item, isOn: Binding(
                    get: { selected.contains(item.id) },
                    set: {
                        guard selectionEnabled else { return }
                        if $0 { selected.insert(item.id) } else { selected.remove(item.id) }
                    }), selectionEnabled: selectionEnabled, showDetails: { showDetails(item) })
                    .tag(item.id)
                    .glassRowBackground(selected: selected.contains(item.id))
            }
        } label: {
            HStack(spacing: 10) {
                let every = group.items.allSatisfy { selected.contains($0.id) }
                let some = every || group.items.contains { selected.contains($0.id) }
                // Two sources that disagree show a dash, so a part-selected group never looks empty.
                Toggle(sources: [
                    Binding(get: { every }, set: { on in
                        guard selectionEnabled else { return }
                        group.items.forEach { if on { selected.insert($0.id) } else { selected.remove($0.id) } }
                    }),
                    Binding(get: { some }, set: { _ in }),
                ], isOn: \.self) { EmptyView() }
                    .toggleStyle(.checkbox).labelsHidden()
                    .disabled(!selectionEnabled)
                    .accessibilityLabel(every
                        ? AppLanguage.text("شيل اختيار عناصر \(title)", "Deselect all \(title) items") : AppLanguage.text("اختار كل عناصر \(title)", "Select all \(title) items"))
                Image(systemName: group.symbol).foregroundStyle(Theme.accent).frame(width: 22).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).lineLimit(2).truncationMode(.middle).help(title)
                    let subtitle = AppLanguage.localized(group.subtitle)
                    Text(subtitle).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1).help(subtitle)
                }
                Spacer()
                let picked = group.items.filter { selected.contains($0.id) }.totalSize
                Text(AppLanguage.text("\(picked.bytes) من \(group.total.bytes)", "\(picked.bytes) of \(group.total.bytes)")).font(.caption).monospacedDigit()
                    .foregroundStyle(Theme.secondaryText).lineLimit(1).layoutPriority(1)
            }
            .padding(.vertical, 8).padding(.horizontal, 12)
            .tag(group.id)
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}

// MARK: - Trash action bar (preview → confirm → move to Trash)

struct TrashActionBar: View {
    @EnvironmentObject private var appModel: AppModel
    // Keep the caller's review lock on actions, not on the result alert. A rescan
    // after a successful move may lock/empty the list while that alert is open.
    @Environment(\.isEnabled) private var reviewEnabled
    let items: [CleanItem]
    /// Returns a message when the action must be blocked (e.g. all duplicates selected).
    var validate: (() -> String?)? = nil
    /// Runs in the background just before trashing (e.g. unloading a launch agent).
    var before: (@Sendable ([CleanItem]) -> Void)? = nil
    var onDone: (TrashResult) -> Void = { _ in }
    /// How many items "select all" picks, and the handler that selects (true) or clears (false) them.
    var selectableCount = 0
    /// Override when bulk selection covers a subset of the displayed items.
    var allSelectableSelected: Bool? = nil
    var onSelectAll: ((Bool) -> Void)? = nil
    /// ⌘A is skipped on screens with a text field so it keeps selecting text there.
    var selectAllShortcut = true
    var uninstallTransfer: UninstallTransfer? = nil
    var onAdminDeclined: ((TrashResult) -> Void)? = nil

    private struct UninstallReview {
        let items: [CleanItem]
        let validate: (() -> String?)?
    }

    @State private var showConfirm = false
    @State private var uninstallReview: UninstallReview?
    @State private var retryValidation: (() -> String?)?
    @State private var working = false
    @State private var result: TrashResult?
    @State private var actionBatchID: UUID?
    @State private var blockMessage: String?

    private var reviewedItems: [CleanItem] { FileActionValidator.normalized(items) }

    var body: some View {
        // A narrow detail column can't hold everything on one row; wrap instead of clipping the action.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                summary
                selectAllButton
                Spacer()
                reversibleHint
                if working { ProgressView().controlSize(.small) }
                trashButton
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    summary
                    Spacer()
                    selectAllButton
                }
                HStack(spacing: 10) {
                    reversibleHint.lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if working { ProgressView().controlSize(.small) }
                    trashButton
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .glass(radius: 20)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .sheet(isPresented: $showConfirm) {
            let review = uninstallReview
            ConfirmTrashSheet(items: review.map { FileActionValidator.normalized($0.items) } ?? reviewedItems) {
                run(review)
            }
                .environment(\.layoutDirection, AppLanguage.layoutDirection)
        }
        .alert(AppLanguage.text("مينفعش نكمّل", "Cannot continue"), isPresented: Binding(get: { blockMessage != nil }, set: { if !$0 { blockMessage = nil } })) {
            Button(AppLanguage.text("تمام", "OK"), role: .cancel) {}
        } message: {
            Text(blockMessage ?? "")
        }
        .alert(result.map { TrashResultPresentation.title(for: $0) } ?? AppLanguage.text("نتيجة النقل", "Move result"), isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            if let pending = result, !pending.needsAdmin.isEmpty {
                Button(AppLanguage.text("اطلب صلاحية المدير وانقل للسلة", "Request administrator access and move to Trash")) { runAsAdmin(pending) }
                Button(AppLanguage.text("لأ، سيبهم", "Leave them"), role: .cancel) {
                    if let id = actionBatchID {
                        Task {
                            do { try await Task.detached { try OperationJournal.shared.declineSessionAdministrator(id) }.value }
                            catch { blockMessage = AppLanguage.text("تعذر تحديث تخطي طلب المدير في السجل؛ الملفات متنقلتش بالطلب ده.", "Could not record the skipped administrator request. No files were moved by that request.") }
                        }
                    }
                    onAdminDeclined?(pending)
                }
            } else {
                Button(AppLanguage.text("افتح سجل العملية", "Open operation log")) { appModel.pane = .history }
                Button(AppLanguage.text("تمام", "OK"), role: .cancel) {}
            }
        } message: {
            Text(AppLanguage.localized(resultMessage))
        }
        .environment(\.isEnabled, true)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(AppLanguage.items(reviewedItems.count) + AppLanguage.text(" للمراجعة", " to review")).font(.caption).foregroundStyle(.secondary)
            Text(reviewedItems.totalSize.bytes).font(.title3.bold()).monospacedDigit()
        }
    }

    @ViewBuilder private var selectAllButton: some View {
        if let onSelectAll {
            let allPicked = allSelectableSelected ?? (selectableCount > 0 && items.count >= selectableCount)
            Button {
                onSelectAll(!allPicked)
            } label: {
                Label(allPicked ? AppLanguage.text("شيل الاختيار", "Deselect") : AppLanguage.text("اختار الكل", "Select all"),
                      systemImage: allPicked ? "checklist.unchecked" : "checklist.checked")
            }
            .keyboardShortcut(selectAllShortcut ? KeyboardShortcut("a") : nil)
            .disabled(!reviewEnabled || selectableCount == 0 || working || uninstallTransfer?.isRunning == true)
            .help((allPicked ? AppLanguage.text("شيل الاختيار", "Deselect") : AppLanguage.text("اختار الكل", "Select all")) + (selectAllShortcut ? " (⌘A)" : ""))
        }
    }

    private var reversibleHint: some View {
        Label(AppLanguage.text("كل حاجة بتروح السلة وتقدر ترجعها", "Items go to Trash with recovery available"), systemImage: "arrow.uturn.backward.circle")
            .font(.caption).foregroundStyle(.secondary)
    }

    private var trashButton: some View {
        Button {
            if let msg = validate?() {
                blockMessage = msg
            } else {
                if uninstallTransfer != nil {
                    uninstallReview = UninstallReview(items: items, validate: validate)
                }
                showConfirm = true
            }
        } label: {
            Label(AppLanguage.text("راجع وانقل للسلة", "Review and move to Trash"), systemImage: "trash")
        }
        .buttonStyle(BrandButtonStyle())
        .disabled(!reviewEnabled || items.isEmpty || working || uninstallTransfer?.isRunning == true)
    }

    private var resultMessage: String {
        guard let r = result else { return "" }
        var text = AppLanguage.text("اتنقل \(AppLanguage.items(r.trashed.count)) للسلة بحجم \(r.freed.bytes). المساحة بتتحرر بعد تفريغ السلة.", "Moved \(AppLanguage.items(r.trashed.count)) to Trash, totaling \(r.freed.bytes). Disk space is released after deleting items from Trash.")
        if !r.failed.isEmpty {
            text += AppLanguage.text("\n\nمتنقلش: \(AppLanguage.items(r.failed.count))\n", "\n\nNot moved: \(AppLanguage.items(r.failed.count))\n")
            text += r.failed.prefix(6).map { "• \(AppLanguage.isolated($0.url.lastPathComponent)): \($0.reason)" }.joined(separator: "\n")
        }
        if !r.uncertain.isEmpty {
            text += AppLanguage.text("\n\nنتيجة غير مؤكدة: \(AppLanguage.items(r.uncertain.count))؛ راجع السلة والسجل قبل أي إعادة محاولة:\n", "\n\nUncertain outcome: \(AppLanguage.items(r.uncertain.count)). Review Trash and History before trying again:\n")
            text += r.uncertain.prefix(6).map { "• \(AppLanguage.isolated($0.url.lastPathComponent)): \($0.reason)" }.joined(separator: "\n")
        }
        if !r.needsAdmin.isEmpty {
            text += AppLanguage.text("\n\nمحتاج صلاحية أعلى: \(AppLanguage.items(r.needsAdmin.count))\n", "\n\nNeeds additional permission: \(AppLanguage.items(r.needsAdmin.count))\n")
            text += r.needsAdmin.prefix(6).map { "• \(AppLanguage.isolated($0.name))" }.joined(separator: "\n")
            text += AppLanguage.text("\n\nللتطبيقات المملوكة للمدير وملفات خدمات الطرف الثالث المثبتة، تقدر تطلب صلاحية مؤقتة للإيقاف والنقل المحددين فقط. النظام هو اللي بيعرض نافذة التأكيد وكلمة السر؛ التطبيق مش بيشوفها، ومفيش خدمة دائمة. المسارات المحمية تفضل مرفوضة.", "\n\nFor administrator-owned apps and verified third-party service files, you can request temporary authorization for the specified stop and move only. macOS displays the password prompt. Sweeply never reads the password and installs no persistent service. Protected paths remain blocked.")
        }
        if !r.warnings.isEmpty { text += "\n\n" + r.warnings.joined(separator: "\n") }
        text += AppLanguage.text("\n\nتقدر تراجع وجهة كل عنصر والاسترجاع المتاح من سجل التنظيف.", "\n\nReview each item's destination and available recovery in Cleanup History.")
        return text
    }

    private func runAsAdmin(_ pending: TrashResult) {
        guard reviewEnabled, !working else {
            blockMessage = AppLanguage.text("النتيجة اتغيرت أو محتاجة فحص جديد. راجعها قبل التنفيذ.", "Results changed or need a new scan. Review them before execution.")
            return
        }
        guard uninstallTransfer?.begin() != false else { return }
        working = true
        let checkRetry = retryValidation ?? validate
        Task { @MainActor in
            defer {
                working = false
                uninstallTransfer?.end()
            }
            // Let the current alert close before the system operation may show its own UI.
            try? await Task.sleep(for: .milliseconds(400))
            guard reviewEnabled, checkRetry?() == nil else {
                blockMessage = AppLanguage.text("النتيجة اتغيرت؛ افحص وراجع العناصر تاني.", "Results changed. Scan and review the items again.")
                onAdminDeclined?(pending)
                return
            }
            guard let id = actionBatchID else {
                blockMessage = AppLanguage.text("ملخص العملية مش متاح؛ راجع السجل قبل أي طلب تاني.", "Operation summary unavailable. Review History before another request.")
                return
            }
            do { try await Task.detached { try OperationJournal.shared.resumeSession(id) }.value }
            catch { blockMessage = AppLanguage.text("تعذر حفظ بداية إعادة المحاولة؛ مفيش إجراء جديد اتنفّذ.", "Could not save the retry checkpoint. No new action ran."); return }
            let r = await TrashService.moveToTrashAsAdministrator(pending.needsAdmin, batchID: id)
            var combined = pending.completingAdministratorRetry(with: r)
            let completed = combined
            do { try await Task.detached { try OperationJournal.shared.finishSession(id, result: completed) }.value }
            catch { combined.warnings.append(AppLanguage.text("تعذر تحديث ملخص العملية؛ راجع نتائج الملفات في السجل.", "Could not update the operation summary. Review per-file outcomes in History.")) }
            result = combined
            onDone(combined)
        }
    }

    private func run(_ review: UninstallReview?) {
        guard reviewEnabled, !working else {
            blockMessage = AppLanguage.text("النتيجة اتغيرت أو محتاجة فحص جديد. راجعها قبل التنفيذ.", "Results changed or need a new scan. Review them before execution.")
            return
        }
        let checkReview = review?.validate ?? validate
        if let message = checkReview?() { blockMessage = message; return }
        let snapshot = review?.items ?? items
        let before: (@Sendable ([CleanItem]) -> Void)? = before
        guard uninstallTransfer?.begin() != false else { return }
        working = true
        let id = UUID()
        actionBatchID = id
        Task {
            let r = await Task.detached { () -> TrashResult in
                do { try OperationJournal.shared.beginSession(snapshot, id: id) }
                catch {
                    var refused = TrashResult()
                    refused.failed = snapshot.map { ($0.url, AppLanguage.text("تعذر حفظ ملخص العملية؛ مفيش إجراء اتنفّذ: ", "Could not save the operation summary. No action ran: ") + error.localizedDescription) }
                    return refused
                }
                var result = TrashService.moveToTrash(snapshot, before: before, batchID: id)
                do { try OperationJournal.shared.finishSession(id, result: result) }
                catch { result.warnings.append(AppLanguage.text("تعذر تحديث ملخص العملية؛ راجع نتائج الملفات في السجل.", "Could not update the operation summary. Review per-file outcomes in History.")) }
                return result
            }.value
            working = false
            retryValidation = r.needsAdmin.isEmpty ? nil : checkReview
            result = r
            onDone(r)
            uninstallTransfer?.end()
        }
    }
}

struct ConfirmTrashSheet: View {
    let items: [CleanItem]
    let onConfirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    private func eligibleForReview(_ item: CleanItem) -> Bool {
        SafetyGuard.canTrash(item.url) || SystemServiceCapability.service(item) != nil
    }
    private var allowed: [CleanItem] { items.filter(eligibleForReview) }
    private var blocked: [CleanItem] { items.filter { !eligibleForReview($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                IconTile(symbol: "trash", tint: Pane.trash.tint, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(AppLanguage.text("راجع قبل ما ننقل للسلة", "Review before moving to Trash")).font(.title3.bold())
                    Text(AppLanguage.text("هننقل \(AppLanguage.items(allowed.count)) لسلة المهملات، بحجم \(allowed.totalSize.bytes). مفيش حاجة هتتمسح نهائي، وتقدر ترجّع أي حاجة من السلة.", "\(AppLanguage.items(allowed.count)) will move to Trash (\(allowed.totalSize.bytes)). Nothing is permanently deleted. You can restore items from Trash."))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            List {
                let services = Array(Set(items.flatMap { $0.uninstallProof?.services ?? [] })).sorted { $0.plist.path < $1.plist.path }
                if !services.isEmpty {
                    Section(AppLanguage.text("الخدمات قبل نقل الملفات", "Services before file moves")) {
                        ForEach(services, id: \.plist) { service in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(service.label)
                                Text(service.canStop ? (service.requiresAdministrator ? AppLanguage.text("إيقاف بصلاحية المدير من نافذة النظام، وبعده نقل العناصر المختارة فقط.", "Stop with administrator authorization through macOS, then move selected items only.") : AppLanguage.text("إيقاف وإلغاء تسجيل؛ النقل متوقف لو فشل التحقق.", "Stop and unregister. Moving is blocked if verification fails.")) : service.refusal ?? AppLanguage.text("الإيقاف غير متاح؛ النقل متوقف.", "Stopping is unavailable. Moving is blocked."))
                                    .font(.caption).foregroundStyle(Theme.warningText)
                                Text(service.plist.path).font(.caption).environment(\.layoutDirection, .leftToRight)
                            }
                        }
                        Text(AppLanguage.text("استرجاع الملفات من السجل مش بيعيد تشغيل الخدمات أو تسجيلها تلقائيًا. النتيجة تخص العناصر المختارة فقط.", "Restoring files from History does not automatically restart or register services. Results cover selected items only."))
                            .font(.caption)
                        if items.contains(where: { SystemServiceCapability.service($0) != nil }) {
                            Text(AppLanguage.text("استرجاع ملف خدمة المدير محتاج التطبيق الأصلي، وممكن يتوقف لو النظام منع قراءة الملف في السلة.", "Restoring an administrator service file requires the original app and may be blocked if macOS prevents reading the file in Trash."))
                                .font(.caption).foregroundStyle(Theme.warningText)
                        }
                    }
                }
                ForEach(allowed) { item in
                    HStack {
                        Text(item.url.path.replacingOccurrences(of: FS.home.path, with: "~"))
                            .lineLimit(1).truncationMode(.middle).help(item.url.path)
                            .environment(\.layoutDirection, .leftToRight)
                        Spacer()
                        Text(item.size.bytes).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }
                if !blocked.isEmpty {
                    Section(AppLanguage.text("محمي — مش هيتلمس", "Protected — untouched")) {
                        ForEach(blocked) { item in
                            Label(item.url.path, systemImage: "lock.fill").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(item.url.path)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .frame(minHeight: 240)
            HStack {
                Spacer()
                Button(AppLanguage.text("إلغاء", "Cancel"), role: .cancel) { dismiss() }
                    .buttonStyle(GlassButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(AppLanguage.text("انقل للسلة", "Move to Trash")) {
                    dismiss()
                    onConfirm()
                }
                .buttonStyle(BrandButtonStyle())
                .disabled(allowed.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 620, height: 480)
        .glassSheet()
    }
}
