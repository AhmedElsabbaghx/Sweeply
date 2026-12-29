// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import AppKit

/// Visual map of one folder's direct children. Selecting only previews; cleanup still goes through review.
struct SpaceMapView: View {
    let entries: [SpaceEntry]
    @Binding var focusedID: String?
    @Binding var reviewed: Set<String>
    /// Set by the parent after a user action, because the map is rebuilt by every scan and mode switch.
    @Binding var claimFocus: Bool
    /// Blocks review only; browsing stays available while a scan runs or an earlier result is shown.
    let locked: Bool
    /// Direct children the scanner counted without keeping their names.
    var omitted: (count: Int, size: Int64) = (0, 0)
    /// Decided once per scan, because each check touches the disk.
    let reviewable: Set<String>
    let onOpen: (URL) -> Void
    let onShowList: () -> Void
    let onQuickLook: (URL) -> Void

    @State private var lastTap: (id: String, time: Date)?
    @FocusState private var keyboardFocused: Bool

    private var plan: SpaceTreemap.Plan {
        SpaceTreemap.plan(entries.map { .init(id: $0.id, size: $0.size, pinned: !$0.complete) }, omitted: omitted)
    }
    private var measuredTotal: Int64 { entries.reduce(omitted.size) { $0 &+ max($1.size, 0) } }
    private var focused: SpaceEntry? { focusedID.flatMap { id in entries.first { $0.id == id } } }
    private static let folderFill = Color(red: 0.06, green: 0.38, blue: 0.60)
    private static let fileFill = Color(red: 0.62, green: 0.40, blue: 0.20)
    private static let groupFill = Color(white: 0.38)

    var body: some View {
        let plan = self.plan
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if plan.visible.isEmpty && plan.groupedCount == 0 {
                    EmptyStateView(symbol: "square.dashed", title: AppLanguage.text("مفيش أحجام نرسمها", "No measured sizes to draw"), message: AppLanguage.text("كل العناصر المقروءة هنا حجمها المقاس صفر. تقدر تشوفها في القايمة.", "Every readable item here measures zero bytes. View them in the list."))
                } else {
                    treemap(plan)
                }
                unplacedNote(plan)
                legend(plan)
            }
            .padding(12)
            .overlay {
                // The container takes focus before any tile is selected, so it needs its own visible state.
                if keyboardFocused {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2).padding(4)
                        .accessibilityHidden(true)
                }
            }
            Divider()
            preview.frame(width: 236)
        }
        .focusable()
        .focused($keyboardFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .leftArrow, .downArrow, .rightArrow, .return, .space, .home, .end], action: handleKey)
        .onAppear(perform: takeClaimedFocus)
        // A reused result keeps this view alive across navigation, so onAppear alone would miss the claim.
        .onChange(of: claimFocus) { takeClaimedFocus() }
    }

    private func takeClaimedFocus() {
        guard claimFocus else { return }
        claimFocus = false
        keyboardFocused = true
    }

    // MARK: - Map

    private func treemap(_ plan: SpaceTreemap.Plan) -> some View {
        GeometryReader { geo in
            let sizes = plan.visible.map { Double($0.size) } + (plan.groupedCount > 0 ? [Double(plan.groupedSize)] : [])
            let bounds = CGRect(origin: .zero, size: geo.size)
            let rects = SpaceTreemap.layout(sizes, in: bounds).map { SpaceTreemap.mirrored($0, width: geo.size.width) }
            // Geometry is mirrored explicitly, so tiles are placed in fixed left-to-right coordinates.
            ZStack(alignment: .topLeading) {
                // Built from the drawn tiles alone, so a dense folder costs the same as a small one on each key press.
                let drawn = Set(plan.visible.map(\.id))
                let byID = Dictionary(entries.lazy.filter { drawn.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                ForEach(Array(plan.visible.enumerated()), id: \.element.id) { index, item in
                    if let entry = byID[item.id] { tile(entry, rect: rects[index]) }
                }
                if plan.groupedCount > 0, let rect = rects.last { groupTile(plan, rect: rect) }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .environment(\.layoutDirection, .leftToRight)
        }
        .frame(minHeight: 120)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(AppLanguage.text("خريطة الأحجام المقاسة", "Map of measured sizes"))
    }

    private func tile(_ entry: SpaceEntry, rect: CGRect) -> some View {
        let isFocused = focusedID == entry.id
        let isProtected = !SafetyGuard.canTrash(entry.url)
        let isReviewed = reviewed.contains(entry.id)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(fill(entry))
            if rect.width >= 44, rect.height >= 30 {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 3) {
                        if isProtected { Image(systemName: "lock.fill").accessibilityHidden(true) }
                        if isReviewed { Image(systemName: "checkmark.circle.fill").accessibilityHidden(true) }
                        Text(entry.url.lastPathComponent).lineLimit(1).truncationMode(.middle).ownDirection(entry.url.lastPathComponent)
                    }
                    .font(.caption.weight(.semibold))
                    if rect.height >= 46 {
                        Text(entry.size.bytes + (entry.complete ? "" : AppLanguage.text(" — جزئي", " — partial"))).font(.caption2).monospacedDigit().lineLimit(rect.height >= 62 ? 2 : 1)
                    }
                }
                .foregroundStyle(.white)
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, AppLanguage.layoutDirection)
            }
            if isFocused {
                RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.primary, lineWidth: 3)
            }
            // Drawn last so a selected tile still shows that its measurement is partial.
            if !entry.complete {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(.orange, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
            }
        }
        .padding(1)
        .frame(width: max(rect.width, 1), height: max(rect.height, 1))
        .contentShape(Rectangle())
        .offset(x: rect.minX, y: rect.minY)
        .help(entry.url.lastPathComponent + " — " + entry.size.bytes)
        .onTapGesture { handleTap(entry) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.url.lastPathComponent)
        .accessibilityValue(accessibilityValue(entry, isProtected: isProtected, isReviewed: isReviewed))
        .accessibilityAddTraits(isFocused ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { keyboardFocused = true; focusedID = entry.id }
        .accessibilityActions {
            if entry.isDirectory {
                Button(AppLanguage.text("افتح الفولدر", "Open folder")) { onOpen(entry.url) }
            } else {
                Button(AppLanguage.text("معاينة سريعة", "Quick Look")) { onQuickLook(entry.url) }
            }
        }
    }

    private func groupTile(_ plan: SpaceTreemap.Plan, rect: CGRect) -> some View {
        let title = Self.grouped(plan)
        // Arrows also walk the items inside the group; they have no tile of their own to highlight.
        let holdsFocus = focused.map { entry in entry.size > 0 && !plan.visible.contains { $0.id == entry.id } } ?? false
        return Button(action: onShowList) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Self.groupFill)
                if holdsFocus { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.primary, lineWidth: 3) }
                if rect.width >= 40, rect.height >= 16 {
                    Text(AppLanguage.localized(title)).font(.caption2.weight(.semibold)).foregroundStyle(.white).lineLimit(rect.height >= 30 ? 2 : 1).multilineTextAlignment(.center).padding(.horizontal, 3)
                }
            }
            .padding(1)
            .frame(width: max(rect.width, 1), height: max(rect.height, 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: rect.minX, y: rect.minY)
        .help(title + " — " + plan.groupedSize.bytes + AppLanguage.text(". افتح القايمة", ". Open list"))
        .accessibilityLabel(title)
        .accessibilityValue(plan.groupedSize.bytes + AppLanguage.text("، افتح القايمة", ", open list"))
        .environment(\.layoutDirection, AppLanguage.layoutDirection)
    }

    /// The first click previews at once; a second click on the same tile opens a folder.
    private func handleTap(_ entry: SpaceEntry) {
        let now = Date()
        keyboardFocused = true
        defer { focusedID = entry.id }
        if let lastTap, lastTap.id == entry.id, now.timeIntervalSince(lastTap.time) <= NSEvent.doubleClickInterval {
            self.lastTap = nil
            if entry.isDirectory { onOpen(entry.url) }
        } else {
            lastTap = (entry.id, now)
        }
    }

    private func fill(_ entry: SpaceEntry) -> Color {
        entry.isDirectory ? Self.folderFill : Self.fileFill
    }

    private func accessibilityValue(_ entry: SpaceEntry, isProtected: Bool, isReviewed: Bool) -> String {
        var parts = [entry.size.bytes, entry.isDirectory ? AppLanguage.text("فولدر", "Folder") : AppLanguage.text("ملف", "File")]
        if !entry.complete { parts.append(AppLanguage.text("حجم جزئي، مش متاح للنقل", "Partial size, unavailable to move")) }
        if isProtected { parts.append(AppLanguage.text("محمي من النقل", "Protected from moving")) }
        if isReviewed { parts.append(AppLanguage.text("مضاف للمراجعة", "Added for review")) }
        return parts.joined(separator: AppLanguage.text("، ", ", "))
    }

    @ViewBuilder private func unplacedNote(_ plan: SpaceTreemap.Plan) -> some View {
        let unreadable = plan.zeroSized.filter(\.pinned).count
        let empty = plan.zeroSized.count - unreadable
        if unreadable > 0 || empty > 0 {
            HStack(spacing: 6) {
                if unreadable > 0 {
                    Label(AppLanguage.text("مقدرناش نقيسه، ومش ظاهر على الخريطة: ", "Not measured and absent from the map: ") + AppLanguage.items(unreadable), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warningText).lineLimit(1)
                }
                if empty > 0 { Text(AppLanguage.text("حجمه صفر: ", "Zero bytes: ") + AppLanguage.items(empty)).foregroundStyle(.secondary).lineLimit(1) }
                Button(AppLanguage.text("اعرض في القايمة", "Show in list"), action: onShowList).buttonStyle(.link)
            }
            .font(.caption)
        }
    }

    private static func grouped(_ plan: SpaceTreemap.Plan) -> String {
        AppLanguage.text(AppLanguage.counted(plan.groupedCount, one: "عنصر واحد أصغر", two: "عنصرين أصغر", few: "عناصر أصغر", many: "عنصر أصغر"), AppLanguage.plural(plan.groupedCount, "smaller item", "smaller items"))
    }

    private func legend(_ plan: SpaceTreemap.Plan) -> some View {
        HStack(spacing: 12) {
            swatch(Self.folderFill, AppLanguage.text("فولدر", "Folder"))
            swatch(Self.fileFill, AppLanguage.text("ملف", "File"))
            Label(AppLanguage.text("جزئي", "Partial"), systemImage: "square.dashed").foregroundStyle(Theme.warningText)
            Label(AppLanguage.text("محمي", "Protected"), systemImage: "lock.fill").foregroundStyle(.secondary)
            // A narrow group tile has no room for its own label.
            if plan.groupedCount > 0 { swatch(Self.groupFill, Self.grouped(plan)) }
            Spacer(minLength: 0)
        }
        .font(.caption2)
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(AppLanguage.text("مفتاح الخريطة: فولدر، ملف، جزئي، محمي", "Map legend: folder, file, partial, protected") + (plan.groupedCount > 0 ? AppLanguage.text("، ", ", ") + Self.grouped(plan) : ""))
    }

    private func swatch(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10).accessibilityHidden(true)
            Text(AppLanguage.localized(title)).foregroundStyle(.secondary)
        }
    }

    // MARK: - Preview

    private var preview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let entry = focused { details(entry) } else { summary }
                Divider()
                Text(AppLanguage.text("الأحجام مساحة مقاسة للعناصر اللي اتقرت، مش وعد بمساحة هتتحرر. الملفات المشتركة والنسخ على APFS ممكن تتحسب أكتر من مرة، واللقطات ممكن تمسك المساحة، والنقل للسلة مش بيحرر قبل تفريغها.", "Sizes measure readable items and do not promise freed space. Shared files and APFS clones may be counted more than once. Snapshots may retain space. Moving to Trash does not free space until items are deleted from Trash."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(AppLanguage.text("مجموع المقاس هنا", "Total measured here")).font(.caption).foregroundStyle(.secondary)
            Text(measuredTotal.bytes).font(.title3.bold()).monospacedDigit()
            Text(measuredTotal > 0
                 ? AppLanguage.text("هنا \(AppLanguage.items(entries.count + omitted.count)). دوس على مربع لمعاينته، ودوس مرتين على فولدر لفتحه. الأسهم بتنقل بين العناصر من الأكبر للأصغر، و Command مع السهم لفوق بيرجعك لفوق.", "\(AppLanguage.items(entries.count + omitted.count)) here. Click a tile to preview it. Double-click a folder to open it. Arrow keys move from larger to smaller items. Command-Up goes to the parent.")
                 : AppLanguage.text("هنا \(AppLanguage.items(entries.count + omitted.count)) بحجم مقاس صفر، فمفيش مربعات نرسمها. الأسهم بتنقل بينهم، والقايمة بتعرض العناصر المحتفظة بأسمائها.", "\(AppLanguage.items(entries.count + omitted.count)) here, measured at zero bytes, so no tiles can be drawn. Use arrow keys or the list to review their names."))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func details(_ entry: SpaceEntry) -> some View {
        let canTrash = reviewable.contains(entry.id)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: entry.url.path)).resizable().frame(width: 32, height: 32).accessibilityHidden(true)
                Text(entry.url.lastPathComponent).font(.headline).lineLimit(3).truncationMode(.middle).ownDirection(entry.url.lastPathComponent)
            }
            Text(entry.url.deletingLastPathComponent().path.replacingOccurrences(of: FS.home.path, with: "~"))
                .font(.caption).foregroundStyle(.secondary).lineLimit(3).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, .leftToRight)
                .textSelection(.enabled)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.size.bytes).font(.title3.bold()).monospacedDigit()
                if measuredTotal > 0 {
                    Text(AppLanguage.text("\((Double(max(entry.size, 0)) / Double(measuredTotal)).formatted(.percent.precision(.fractionLength(0...1)))) من مجموع المقاس هنا، مش من الديسك", "\((Double(max(entry.size, 0)) / Double(measuredTotal)).formatted(.percent.precision(.fractionLength(0...1)))) of the total measured here, not of the disk"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !entry.complete {
                Label(AppLanguage.text("القياس جزئي؛ الحجم الفعلي ممكن يكون أكبر، والعنصر مش متاح للنقل.", "Measurement is partial. Actual size may be larger. This item cannot be moved."), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(Theme.warningText)
            } else if let reason = SafetyGuard.reason(entry.url) {
                Label(reason, systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary)
            }
            if entry.isDirectory {
                Button { onOpen(entry.url) } label: { Label(AppLanguage.text("افتح الفولدر", "Open folder"), systemImage: "chevron.forward.circle") }
            } else {
                Button { onQuickLook(entry.url) } label: { Label(AppLanguage.text("معاينة سريعة", "Quick Look"), systemImage: "eye") }
            }
            Button { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) } label: { Label(AppLanguage.text("اعرضه في Finder", "Show in Finder"), systemImage: "magnifyingglass") }
            if canTrash {
                Toggle(AppLanguage.text("ضيفه لمراجعة النقل للسلة", "Add to Trash review"), isOn: Binding(
                    get: { reviewed.contains(entry.id) },
                    set: { if $0 { reviewed.insert(entry.id) } else { reviewed.remove(entry.id) } }))
                    .toggleStyle(.checkbox)
                    .disabled(locked)
            }
        }
    }

    // MARK: - Keyboard

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        // Leave VoiceOver and system/application shortcuts to their own handlers.
        guard press.modifiers.intersection([.control, .option, .command]).isEmpty else { return .ignored }
        switch press.key {
        case .home: moveFocus(by: -entries.count)
        case .end: moveFocus(by: entries.count)
        case .upArrow, .leftArrow: moveFocus(by: -1)
        case .downArrow, .rightArrow: moveFocus(by: 1)
        case .return:
            guard let entry = focused, entry.isDirectory else { return .ignored }
            onOpen(entry.url)
        case .space:
            guard let entry = focused else { return .ignored }
            if !entry.isDirectory { onQuickLook(entry.url) }
        default: return .ignored
        }
        return .handled
    }

    /// Arrows walk items from largest to smallest; tile positions have no stable grid to follow.
    private func moveFocus(by step: Int) {
        // Entries arrive sorted once by the parent; sorting here would repeat for every key press.
        let list = entries
        guard !list.isEmpty else { return }
        let target = list.firstIndex(where: { $0.id == focusedID }).map { min(max($0 + step, 0), list.count - 1) } ?? 0
        guard list[target].id != focusedID else { return }
        focusedID = list[target].id
        // Keyboard focus stays on the map container, so a screen reader isn't told the selection moved.
        let entry = list[target]
        let value = accessibilityValue(entry, isProtected: !SafetyGuard.canTrash(entry.url), isReviewed: reviewed.contains(entry.id))
        AccessibilityNotification.Announcement(entry.url.lastPathComponent + AppLanguage.text("، ", ", ") + value).post()
    }
}
