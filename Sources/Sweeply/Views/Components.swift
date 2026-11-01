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
}

/// The Sweeply mark: a rounded tile with a sweeping arc and a sparkle.
struct LogoMark: View {
    var size: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(Theme.brand)
                .overlay(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(.white.opacity(0.18)))
            Circle()
                .trim(from: 0.08, to: 0.42)
                .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: size * 0.09, lineCap: .round))
                .frame(width: size * 0.62, height: size * 0.62)
                .rotationEffect(.degrees(150))
            Image(systemName: "sparkle")
                .font(.system(size: size * 0.34, weight: .bold))
                .foregroundStyle(.white)
                .offset(x: size * 0.1, y: -size * 0.08)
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
                Text(pane.title).font(.system(size: 25, weight: .semibold))
                Text(pane.subtitle).font(.callout).foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            trailing
        }
        .padding(20)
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
        var body: some View {
            configuration.label
                .font(.body.weight(.semibold))
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .foregroundStyle(Theme.onAccent)
                .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.42)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }
}

struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 16) {
            IconTile(symbol: symbol, tint: Theme.accent, size: 68).accessibilityHidden(true)
            Text(title).font(.system(size: 20, weight: .semibold))
            Text(message).font(.callout).foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center).frame(maxWidth: 420)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ScanningView: View {
    let text: String
    var body: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle().fill(Theme.subtle).frame(width: 88, height: 88)
                Image(systemName: "doc.text.magnifyingglass").font(.system(size: 32, weight: .light)).foregroundStyle(Theme.accent)
            }.accessibilityHidden(true)
            ProgressView().controlSize(.regular)
            Text(text).font(.callout).foregroundStyle(Theme.secondaryText).multilineTextAlignment(.center).frame(maxWidth: 380)
            Text("فحص فقط؛ انت بتراجع وتختار قبل أي نقل.").font(.caption).foregroundStyle(Theme.secondaryText)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Item rows & checklists

struct ItemRow: View {
    let item: CleanItem
    @Binding var isOn: Bool
    var showCheckbox = true
    var selectionEnabled = true
    @State private var showDetails = false

    var body: some View {
        HStack(spacing: 10) {
            if showCheckbox {
                Toggle("", isOn: $isOn).toggleStyle(.checkbox).labelsHidden()
                    .disabled(!selectionEnabled)
            }
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable().frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(1).truncationMode(.middle).help(item.name)
                Text(item.detail ?? item.url.deletingLastPathComponent().path.replacingOccurrences(of: FS.home.path, with: "~"))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if let detail = item.detail, !detail.isEmpty {
                Button { showDetails = true } label: { Image(systemName: "info.circle") }
                    .buttonStyle(.borderless)
                    .help("اقرأ التفاصيل كاملة")
                    .accessibilityLabel("تفاصيل " + item.name)
                    .sheet(isPresented: $showDetails) { detailsSheet(detail) }
            }
            if let date = item.modified {
                Text(date, format: .dateTime.year().month().day()).font(.caption).foregroundStyle(.secondary)
            }
            Text(item.size.bytes).monospacedDigit().frame(minWidth: 72, alignment: .trailing)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("اعرضه في Finder")
        }
        .padding(.vertical, 6)
    }

    private func detailsSheet(_ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("تفاصيل العنصر").font(.title2.bold())
                Spacer()
                Button("تم") { showDetails = false }.keyboardShortcut(.cancelAction)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(item.name).font(.headline).textSelection(.enabled)
                    Text(detail).textSelection(.enabled)
                    Divider()
                    Text("المسار").font(.caption).foregroundStyle(.secondary)
                    Text(item.url.path).font(.caption).foregroundStyle(.secondary)
                        .environment(\.layoutDirection, .leftToRight)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(24)
        .frame(width: 560, height: 360)
        .environment(\.layoutDirection, .rightToLeft)
    }

}

struct GroupedChecklist: View {
    let groups: [CleanGroup]
    @Binding var selected: Set<UUID>
    var expandedByDefault = false
    var selectionEnabled = true

    var body: some View {
        List {
            ForEach(groups) { group in
                GroupSection(group: group, selected: $selected, expanded: expandedByDefault,
                             selectionEnabled: selectionEnabled)
            }
        }
        .listStyle(.inset(alternatesRowBackgrounds: false))
    }
}

private struct GroupSection: View {
    let group: CleanGroup
    @Binding var selected: Set<UUID>
    @State var expanded: Bool
    let selectionEnabled: Bool

    init(group: CleanGroup, selected: Binding<Set<UUID>>, expanded: Bool, selectionEnabled: Bool) {
        self.group = group
        self._selected = selected
        self._expanded = State(initialValue: expanded)
        self.selectionEnabled = selectionEnabled
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            ForEach(group.items) { item in
                ItemRow(item: item, isOn: Binding(
                    get: { selected.contains(item.id) },
                    set: {
                        guard selectionEnabled else { return }
                        if $0 { selected.insert(item.id) } else { selected.remove(item.id) }
                    }), selectionEnabled: selectionEnabled)
            }
        } label: {
            HStack(spacing: 10) {
                Toggle("", isOn: Binding(
                    get: { group.items.allSatisfy { selected.contains($0.id) } },
                    set: { on in
                        guard selectionEnabled else { return }
                        group.items.forEach { if on { selected.insert($0.id) } else { selected.remove($0.id) } }
                    }))
                    .toggleStyle(.checkbox).labelsHidden()
                    .disabled(!selectionEnabled)
                Image(systemName: group.symbol).foregroundStyle(Theme.accent).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.title).font(.headline).lineLimit(2).truncationMode(.middle).help(group.title)
                    Text(group.subtitle).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1).help(group.subtitle)
                }
                Spacer()
                let picked = group.items.filter { selected.contains($0.id) }.totalSize
                Text("\(picked.bytes) من \(group.total.bytes)").font(.caption).monospacedDigit()
                    .foregroundStyle(Theme.secondaryText).lineLimit(1).layoutPriority(1)
            }
            .padding(.vertical, 8).padding(.horizontal, 12)
        }
    }
}

// MARK: - Trash action bar (preview → confirm → move to Trash)

struct TrashActionBar: View {
    let items: [CleanItem]
    /// Returns a message when the action must be blocked (e.g. all duplicates selected).
    var validate: (() -> String?)? = nil
    /// Runs in the background just before trashing (e.g. unloading a launch agent).
    var before: (@Sendable ([CleanItem]) -> Void)? = nil
    var onDone: (TrashResult) -> Void = { _ in }
    /// How many items "select all" picks, and the handler that selects (true) or clears (false) them.
    var selectableCount = 0
    var onSelectAll: ((Bool) -> Void)? = nil
    /// ⌘A is skipped on screens with a text field so it keeps selecting text there.
    var selectAllShortcut = true

    @State private var showConfirm = false
    @State private var working = false
    @State private var result: TrashResult?
    @State private var blockMessage: String?

    private var reviewedItems: [CleanItem] { FileActionValidator.normalized(items) }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(reviewedItems.count) عنصر للمراجعة").font(.caption).foregroundStyle(.secondary)
                Text(reviewedItems.totalSize.bytes).font(.title3.bold()).monospacedDigit()
            }
            if let onSelectAll {
                let allPicked = selectableCount > 0 && items.count >= selectableCount
                Button {
                    onSelectAll(!allPicked)
                } label: {
                    Label(allPicked ? "شيل الاختيار" : "اختار الكل",
                          systemImage: allPicked ? "checklist.unchecked" : "checklist.checked")
                }
                .keyboardShortcut(selectAllShortcut ? KeyboardShortcut("a") : nil)
                .disabled(selectableCount == 0 || working)
                .help(selectAllShortcut ? "اختار الكل (⌘A)" : "اختار الكل")
            }
            Spacer()
            Label("كل حاجة بتروح السلة وتقدر ترجعها", systemImage: "arrow.uturn.backward.circle")
                .font(.caption).foregroundStyle(.secondary)
            if working { ProgressView().controlSize(.small) }
            Button {
                if let msg = validate?() { blockMessage = msg } else { showConfirm = true }
            } label: {
                Label("راجع وانقل للسلة", systemImage: "trash")
            }
            .buttonStyle(BrandButtonStyle())
            .disabled(items.isEmpty || working)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
        .sheet(isPresented: $showConfirm) {
            ConfirmTrashSheet(items: reviewedItems) { run() }
                .environment(\.layoutDirection, .rightToLeft)
        }
        .alert("مينفعش نكمّل", isPresented: Binding(get: { blockMessage != nil }, set: { if !$0 { blockMessage = nil } })) {
            Button("تمام", role: .cancel) {}
        } message: {
            Text(blockMessage ?? "")
        }
        .alert("خلصنا", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            if let pending = result?.needsAdmin, !pending.isEmpty {
                Button("اسمح بصلاحية المدير") { runAsAdmin(pending) }
                Button("لأ، سيبهم", role: .cancel) {}
            } else {
                Button("تمام", role: .cancel) {}
            }
        } message: {
            Text(resultMessage)
        }
    }

    private var resultMessage: String {
        guard let r = result else { return "" }
        var text = "اتنقل \(r.trashed.count) عنصر للسلة بحجم \(r.freed.bytes). المساحة بتتحرر بعد تفريغ السلة."
        if !r.failed.isEmpty {
            text += "\n\n\(r.failed.count) عنصر متنقلش:\n"
            text += r.failed.prefix(6).map { "• \($0.url.lastPathComponent): \($0.reason)" }.joined(separator: "\n")
        }
        if !r.needsAdmin.isEmpty {
            text += "\n\n\(r.needsAdmin.count) عنصر محتاج صلاحية المدير (غالبًا اتسطّب بـ installer):\n"
            text += r.needsAdmin.prefix(6).map { "• \($0.name)" }.joined(separator: "\n")
            text += "\n\nلو سمحت، Finder هينقلهم للسلة وmacOS هيسألك على الباسورد بنفسه — Sweeply مش بيشوفه."
        }
        if !r.warnings.isEmpty { text += "\n\n" + r.warnings.joined(separator: "\n") }
        text += "\n\nتقدر تراجع وجهة كل عنصر والاسترجاع المتاح من سجل التنظيف."
        return text
    }

    private func runAsAdmin(_ pending: [CleanItem]) {
        working = true
        Task { @MainActor in
            // Let the current alert close before macOS shows its password prompt.
            try? await Task.sleep(for: .milliseconds(400))
            let r = await TrashService.moveToTrashWithFinder(pending)
            working = false
            result = r
            onDone(r)
        }
    }

    private func run() {
        guard !working else { return }
        if let message = validate?() { blockMessage = message; return }
        let snapshot = items
        let before: (@Sendable ([CleanItem]) -> Void)? = before
        working = true
        Task {
            let r = await Task.detached { () -> TrashResult in
                return TrashService.moveToTrash(snapshot, before: before)
            }.value
            working = false
            result = r
            onDone(r)
        }
    }
}

struct ConfirmTrashSheet: View {
    let items: [CleanItem]
    let onConfirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var allowed: [CleanItem] { items.filter { SafetyGuard.canTrash($0.url) } }
    private var blocked: [CleanItem] { items.filter { !SafetyGuard.canTrash($0.url) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                IconTile(symbol: "trash", tint: Pane.trash.tint, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text("راجع قبل ما ننقل للسلة").font(.title3.bold())
                    Text("\(allowed.count) عنصر هيتنقلوا لسلة المهملات (\(allowed.totalSize.bytes)). مفيش حاجة هتتمسح نهائي، وتقدر ترجّع أي حاجة من السلة.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            List {
                ForEach(allowed) { item in
                    HStack {
                        Text(item.url.path.replacingOccurrences(of: FS.home.path, with: "~"))
                            .lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(item.size.bytes).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }
                if !blocked.isEmpty {
                    Section("محمي — مش هيتلمس") {
                        ForEach(blocked) { item in
                            Label(item.url.path, systemImage: "lock.fill").foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
            .frame(minHeight: 240)
            HStack {
                Spacer()
                Button("إلغاء", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("انقل للسلة") {
                    dismiss()
                    onConfirm()
                }
                .buttonStyle(BrandButtonStyle())
                .disabled(allowed.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 620, height: 480)
    }
}
