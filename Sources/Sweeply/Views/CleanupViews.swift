// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import AppKit

// MARK: - Quick scan dashboard

struct SmartScanView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject var model: AppModel
    @ObservedObject private var exclusions = ScanExclusions.shared
    @State private var disk = DiskInfo.current()
    @State private var diskReadAt = Date()

    private var evidence: DashboardEvidence {
        .resolve(running: model.isScanningJunk, cancelling: model.junkScan.isCancelling,
                 restored: model.junkScan.isRestored, scopeChanged: model.junkScan.scopeChanged,
                 outcome: model.junkScan.report?.outcome, itemCount: model.junkScanned ? model.junkCount : 1)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(AppLanguage.text("مساحتك", "Your space")).foregroundStyle(.primary)
                            Text(AppLanguage.text("بوضوح", "at a glance")).foregroundStyle(.primary.opacity(0.5))
                        }
                        .font(.system(size: 36, weight: .semibold))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(AppLanguage.text("مساحتك بوضوح", "Your space at a glance"))
                        .accessibilityAddTraits(.isHeader)
                        Spacer()
                        ScanEvidencePill(evidence: evidence)
                    }
                    hero
                    VStack(spacing: 0) {
                        ScanExclusionsView()
                        ScanStatusView(scan: model.junkScan)
                    }.padding(.horizontal, -20)
                    VStack(spacing: 8) {
                        SummaryCard(pane: .junk,
                                    value: evidence.showsMeasuredBytes && model.junkScanned ? model.junkTotal.bytes : nil,
                                    caption: evidence.showsMeasuredBytes ? evidence.measurementLabel : AppLanguage.text("الكاش والسجلات وملفات التثبيت، مع سبب كل عنصر", "Cache, logs, and installers, with a reason for each item")) { model.pane = .junk }
                        SummaryCard(pane: .trash, value: model.trashSize?.bytes, caption: trashCaption) { model.pane = .trash }
                        SummaryCard(pane: .care, value: model.overview.protectionIssues.flatMap { $0 > 0 ? AppLanguage.number($0) : nil }, caption: careCaption) { model.pane = .care }
                        SummaryCard(pane: .uninstaller, value: model.overview.unusedApps.flatMap { $0.count > 0 ? $0.bytes.bytes : nil }, caption: appsCaption) { model.pane = .uninstaller }
                        SummaryCard(pane: .login, value: model.overview.brokenStartup.flatMap { $0 > 0 ? AppLanguage.number($0) : nil }, caption: startupCaption) { model.pane = .login }
                        SummaryCard(pane: .large, caption: AppLanguage.text("حدّد الحجم والعمر؛ الاختيار بإيدك", "Choose size and age. Selection is yours.")) { model.pane = .large }
                        SummaryCard(pane: .spaceLens, caption: AppLanguage.text("استكشف أحجام المجلدات خطوة بخطوة", "Explore folder sizes one level at a time")) { model.pane = .spaceLens }
                        SummaryCard(pane: .advisor, caption: AppLanguage.text("يربط هدفك بالبيانات المتاحة، ويقولك إيه اللي لسه محتاج قياس", "Connects your goal to available evidence and identifies what still needs measuring")) { model.pane = .advisor }
                    }
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(LinearGradient(colors: [.clear, Theme.accent, .clear], startPoint: .top, endPoint: .bottom))
                            .frame(width: 1)
                            .shadow(color: Theme.accent.opacity(0.7), radius: 7)
                            .padding(.vertical, 10)
                            .accessibilityHidden(true)
                    }
                }
                .padding(24)
            }
            // This page scrolls as a whole. Without the clip it slides under the window buttons.
            .clipped()
            if model.junkScan.isRestored && !model.isScanningJunk {
                SavedResultActionBar { Task { await model.scanJunk(); refreshDisk() } }
            } else if model.junkScanned {
                TrashActionBar(items: model.selectedJunk, onDone: { _ in refreshDisk(); Task { await model.scanJunk(); refreshDisk() } },
                               selectableCount: model.recommendedJunkIDs.count,
                               allSelectableSelected: model.allRecommendedJunkSelected, onSelectAll: model.selectAllJunk)
                    .disabled(model.isScanningJunk || model.junkScan.isRestored || model.junkScan.scopeChanged)
            }
        }
        .onAppear(perform: refreshDisk)
        .onReceive(NotificationCenter.default.publisher(for: TrashService.didMoveItemsNotification)) { _ in refreshDisk() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { refreshDisk() } }
    }

    private var checking: String { AppLanguage.text("بيراجع دلوقتي…", "Checking…") }

    private var trashCaption: String {
        if model.trashScan.isRunning { return checking }
        if model.trashChecked, model.trashSize == nil { return AppLanguage.text("النظام مش سامح لـ Sweeply يقرا حجم السلة", "macOS does not let Sweeply read the Trash size") }
        return model.trashSize == 0 ? AppLanguage.text("السلة فاضية", "The Trash is empty") : AppLanguage.text("اللي في السلة لسه واخد مساحة لحد ما تفضّيها", "Items in the Trash use space until you empty it")
    }

    private var careCaption: String {
        if model.overview.isReadingProtection { return checking }
        guard let count = model.overview.protectionIssues else {
            return AppLanguage.text("حماية الماك، وحلول لمشاكل شائعة", "What protects this Mac, and fixes for common problems")
        }
        if count == 0 { return AppLanguage.text("مفيش مشكلة ظاهرة في حماية الماك", "No protection problems found") }
        return AppLanguage.text(AppLanguage.counted(count, one: "حاجة واحدة محتاجة مراجعة في حماية الماك", two: "حاجتين محتاجين مراجعة في حماية الماك", few: "حاجات محتاجة مراجعة في حماية الماك", many: "حاجة محتاجة مراجعة في حماية الماك"),
                                count == 1 ? "1 protection setting to review" : "\(count) protection settings to review")
    }

    private var appsCaption: String {
        guard let unused = model.overview.unusedApps else {
            return model.overview.isReading ? checking : AppLanguage.text("التطبيق وبياناته، بحدود ملكية واضحة", "An app and its data, with clear ownership limits")
        }
        if unused.count == 0 { return AppLanguage.text("مفيش تطبيقات مهملة من 6 شهور", "No apps left unused for 6 months") }
        return AppLanguage.text(AppLanguage.counted(unused.count, one: "تطبيق واحد مافتحتوش من 6 شهور", two: "تطبيقين مافتحتهمش من 6 شهور", few: "تطبيقات مافتحتهاش من 6 شهور", many: "تطبيق مافتحتهمش من 6 شهور"),
                                unused.count == 1 ? "1 app not opened for 6 months" : "\(unused.count) apps not opened for 6 months")
    }

    private var startupCaption: String {
        guard let broken = model.overview.brokenStartup else {
            return model.overview.isReading ? checking : AppLanguage.text("الخدمات اللي بتشتغل لوحدها مع الماك", "Services that start with your Mac")
        }
        if broken == 0 { return AppLanguage.text("مفيش خدمة ناقصها برنامجها", "Every service still has its program") }
        return AppLanguage.text(AppLanguage.counted(broken, one: "خدمة واحدة برنامجها مش موجود", two: "خدمتين برامجهم مش موجودة", few: "خدمات برامجها مش موجودة", many: "خدمة برامجها مش موجودة"),
                                broken == 1 ? "1 service whose program is missing" : "\(broken) services whose programs are missing")
    }

    private var hero: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 28) {
                heroVisual
                heroText.frame(minWidth: 300, maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 24) {
                heroVisual.frame(maxWidth: .infinity)
                heroText
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glowPanel()
    }

    @ViewBuilder private var heroVisual: some View {
        if model.isScanningJunk {
            ScanCapsule(count: model.junkScan.progress.inspected, width: 280)
        } else {
            DiskSpaceVisual(reading: .init(total: disk.total, free: disk.free))
        }
    }

    private var heroText: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(AppLanguage.localized(evidence.message)).font(.callout).foregroundStyle(Theme.secondaryText)
            HStack(spacing: 12) {
                Button {
                    Task { await model.smartScan(); refreshDisk() }
                } label: {
                    Label(model.isScanningJunk ? AppLanguage.text("الفحص شغّال", "Scanning") : (model.junkScanned ? AppLanguage.text("افحص من جديد", "Scan again") : AppLanguage.text("ابدأ الفحص", "Start scan")),
                          systemImage: "magnifyingglass")
                }
                .buttonStyle(BrandButtonStyle()).disabled(model.isScanningJunk)
                Button(AppLanguage.text("راجع الملفات", "Review files")) { model.pane = .junk }.buttonStyle(GlassButtonStyle())
            }
            Text(AppLanguage.text("النقل للسلة مش بيفرّغ مساحة القرص؛ المساحة بتفضل مستخدمة لحد حذف العنصر من السلة.", "Moving to Trash does not free disk space. Space remains used until items are deleted from Trash."))
                .font(.caption).foregroundStyle(Theme.secondaryText)
            HStack(spacing: 6) {
                Text(AppLanguage.text("قراءة مساحة القرص:", "Disk capacity reading:")).font(.caption2)
                Text(diskReadAt, format: .dateTime.hour().minute().locale(AppLanguage.locale)).font(.caption2).monospacedDigit()
                Button { refreshDisk() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).accessibilityLabel(AppLanguage.text("حدّث قراءة مساحة القرص", "Refresh disk capacity"))
            }.foregroundStyle(Theme.secondaryText)
        }
    }

    private func refreshDisk() { disk = DiskInfo.current(); diskReadAt = Date() }
}

private struct SummaryCard: View {
    let pane: Pane
    var value: String? = nil
    let caption: String
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Offsets do not follow the reading direction by themselves.
    private var forward: CGFloat { AppLanguage.english ? 1 : -1 }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 13) {
                IconTile(symbol: pane.symbol, tint: Theme.accent, size: 42).accessibilityHidden(true)
                    .scaleEffect(hovered && !reduceMotion ? 1.09 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(AppLanguage.localized(pane.title)).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    Text(caption).font(.callout).foregroundStyle(Theme.secondaryText).lineLimit(2)
                }
                Spacer(minLength: 8)
                if let value { Text(value).font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundStyle(.primary) }
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.accent.opacity(hovered ? 0.24 : 0))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(hovered ? Theme.accent.opacity(0.6) : Theme.glassEdge))
                    .overlay(Image(systemName: "arrow.forward").font(.caption.weight(.semibold)).foregroundStyle(.primary)
                        .offset(x: hovered && !reduceMotion ? 3 * forward : 0))
                    .frame(width: 34, height: 34)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovered ? Theme.glassFill.opacity(2) : Theme.glassFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(hovered ? Theme.accent.opacity(0.5) : Theme.glassEdge.opacity(0.55)))
            .modifier(HoverSpotlight(radius: 16))
            .contentShape(RoundedRectangle(cornerRadius: 16))
            .offset(x: hovered && !reduceMotion ? 4 * forward : 0)
            .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.68), value: hovered)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - System junk

struct JunkView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var exclusions = ScanExclusions.shared

    private var evidence: DashboardEvidence {
        .resolve(running: model.isScanningJunk, cancelling: model.junkScan.isCancelling,
                 restored: model.junkScan.isRestored, scopeChanged: model.junkScan.scopeChanged,
                 outcome: model.junkScan.report?.outcome, itemCount: model.junkScanned ? model.junkCount : 1)
    }

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .junk) {
                Button {
                    Task { await model.scanJunk() }
                } label: {
                    Label(model.junkScanned ? AppLanguage.text("افحص تاني", "Scan again") : AppLanguage.text("افحص", "Scan"), systemImage: "magnifyingglass")
                }
                .buttonStyle(BrandButtonStyle()).disabled(model.isScanningJunk)
            }
            HStack(spacing: 12) {
                ScanEvidencePill(evidence: evidence)
                Text(evidence == .nothingFound ? AppLanguage.text("مفيش حاجة تتراجع في النتيجة دي.", "Nothing to review in this result.") : AppLanguage.text("راجع الأسباب والاختيارات. النقل للسلة خطوة مستقلة.", "Review reasons and selections. Moving to Trash is a separate step."))
                    .font(.caption).foregroundStyle(Theme.secondaryText)
                Spacer(minLength: 0)
            }.padding(.horizontal, 24).padding(.bottom, 12)
            ScanExclusionsView()
            ScanStatusView(scan: model.junkScan)
            if model.isScanningJunk {
                ScanningView(text: AppLanguage.text("بنراجع الملفات في الأماكن المحددة…", "Inspecting files in selected locations…"), count: model.junkScan.progress.inspected)
            } else if !model.junkScanned {
                EmptyStateView(symbol: "doc.text.magnifyingglass", title: AppLanguage.text("خلّينا نشوف الموجود الأول", "See what is there first"),
                               message: AppLanguage.text("ابدأ الفحص لعرض الكاش والسجلات وملفات التثبيت مع أسبابها، وبعدها راجع الاختيار قبل أي نقل.", "Scan to list cache, logs, and installers with their reasons. Review selections before any move."))
            } else if model.junkGroups.isEmpty {
                EmptyStateView(symbol: "doc.text.magnifyingglass", title: AppLanguage.text("مفيش عناصر في النتيجة دي", "No items in this result"),
                               message: evidence == .partial ? AppLanguage.text("فيه أماكن مقدرناش نقراها. راجع تفاصيل الفحص؛ النتيجة مش إجمالي الجهاز.", "Some locations could not be read. Review scan details. Results do not cover the entire Mac.") : AppLanguage.text("الفحص ملقاش عناصر تنظيف في الأماكن اللي اتقرت. ده مش تقييم شامل لحالة الجهاز.", "No cleanup items found in readable locations. This is not a complete assessment of your Mac."))
            } else {
                GroupedChecklist(groups: model.junkGroups, selected: $model.junkSelected,
                                 selectionEnabled: evidence.hasCurrentResult)
            }
            if model.junkScan.isRestored && !model.isScanningJunk {
                SavedResultActionBar { Task { await model.scanJunk() } }
            } else {
                TrashActionBar(items: model.selectedJunk, onDone: { _ in Task { await model.scanJunk() } },
                               selectableCount: model.recommendedJunkIDs.count,
                               allSelectableSelected: model.allRecommendedJunkSelected, onSelectAll: model.selectAllJunk)
                    .disabled(!evidence.hasCurrentResult)
            }
        }
        .onChange(of: evidence.hasCurrentResult, initial: true) { _, canSelect in
            if !canSelect { model.junkSelected = [] }
        }
    }
}

// MARK: - Large & old files

struct LargeFilesView: View {
    @ObservedObject private var exclusions = ScanExclusions.shared
    @AppStorage("largeMinMB.v1") private var minMB = 100
    @AppStorage("largeAgeDays.v1") private var age = 0
    @State private var items: [CleanItem] = []
    @State private var selected: Set<UUID> = []
    @StateObject private var scanJob = ScanCoordinator<[CleanItem]>()
    @State private var scanned = false
    private var scanning: Bool { scanJob.isRunning }
    private var reviewLocked: Bool { scanning || scanJob.isRestored || scanJob.scopeChanged }

    private let sizes = [50, 100, 500, 1000]
    private let ages = [(0, AppLanguage.text("أي وقت", "Any time")), (90, AppLanguage.text("أقدم من 3 شهور", "Older than 3 months")), (180, AppLanguage.text("أقدم من 6 شهور", "Older than 6 months")), (365, AppLanguage.text("أقدم من سنة", "Older than a year")), (730, AppLanguage.text("أقدم من سنتين", "Older than 2 years"))]

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .large) {
                Button { Task { await scan() } } label: { Label(AppLanguage.text("افحص", "Scan"), systemImage: "magnifyingglass") }
                    .buttonStyle(BrandButtonStyle())
                    .disabled(scanning)
            }
            HStack(spacing: 16) {
                Picker(AppLanguage.text("الحجم", "Size"), selection: $minMB) {
                    ForEach(sizes, id: \.self) { Text(AppLanguage.text("أكبر من ", "Over ") + (Int64($0) * 1_000_000).bytes).tag($0) }
                }
                .frame(width: 190).disabled(scanning)
                Picker(AppLanguage.text("آخر استخدام", "Last used"), selection: $age) {
                    ForEach(ages, id: \.0) { Text($0.1).tag($0.0) }
                }
                .frame(width: 230).disabled(scanning)
                Spacer(minLength: 0)
            }.padding(.horizontal, 24).padding(.bottom, 12)
            ScanExclusionsView()
            ScanStatusView(scan: scanJob)
            if scanning {
                ScanningView(text: AppLanguage.text("بلف على Desktop و Documents و Downloads و Movies و Music و Pictures…", "Scanning Desktop, Documents, Downloads, Movies, Music, and Pictures…"), count: scanJob.progress.inspected)
            } else if !scanned {
                EmptyStateView(symbol: "externaldrive", title: AppLanguage.text("دوّر على اللي واكل المساحة", "Find what is taking space"),
                               message: AppLanguage.text("اختار الحجم والعمر ودوس افحص. مفيش حاجة بتتعلّم لوحدها هنا، انت اللي بتختار.", "Choose size and age, then scan. Nothing is selected automatically."))
            } else if items.isEmpty {
                EmptyStateView(symbol: "checkmark.seal", title: AppLanguage.text("مفيش نتائج بالمواصفات دي", "No results matching these filters"), message: scanJob.report?.outcome == .partial ? AppLanguage.text("الفحص جزئي. راجع تفاصيل القراءة قبل تغيير الفلاتر.", "Partial scan. Review reading details before changing filters.") : AppLanguage.text("ده اللي ظهر في نطاق الفحص الحالي. جرّب حجم أصغر أو عمر أقل.", "These are the results within the current scope. Try a smaller size or shorter age."))
            } else {
                ItemChecklist(items: items, selected: $selected, selectionEnabled: !reviewLocked)
            }
            TrashActionBar(items: items.filter { selected.contains($0.id) }, onDone: { r in
                Task { await scan() }
            },
                           selectableCount: items.count,
                           onSelectAll: { on in selected = on ? Set(items.map(\.id)) : [] })
                .disabled(reviewLocked)
        }
        .onChange(of: reviewLocked) { _, locked in if locked { selected = [] } }
        .onDisappear { scanJob.cancel() }
        .task {
            await scanJob.restoreCached(key: .large, configuration: "large-\(minMB)-\(age)")
            if let saved = scanJob.report, scanJob.isRestored { items = saved.value; selected = []; scanned = true }
        }
        .onChange(of: minMB) { _, _ in scanJob.reset(); items = []; selected = []; scanned = false }
        .onChange(of: age) { _, _ in scanJob.reset(); items = []; selected = []; scanned = false }
    }

    private func scan() async {
        selected = []
        let min = Int64(minMB) * 1_000_000
        let days = age == 0 ? nil : age
        let report = await scanJob.runCached(key: .large, configuration: "large-\(minMB)-\(age)") { LargeOldScanner.scan(minBytes: min, olderThanDays: days, context: $0) }
        guard scanJob.report?.finishedAt == report.finishedAt else { return }
        items = report.outcome == .cancelled ? [] : report.value
        scanned = report.outcome != .cancelled
    }
}

// MARK: - Duplicates

struct DuplicatesView: View {
    @ObservedObject private var exclusions = ScanExclusions.shared
    @State private var roots = (UserDefaults.standard.stringArray(forKey: "duplicateRoots.v1")?.map { URL(fileURLWithPath: $0) }) ?? DuplicateFinder.defaultRoots
    @State private var groups: [CleanGroup] = []
    @State private var selected: Set<UUID> = []
    @StateObject private var scanJob = ScanCoordinator<[CleanGroup]>()
    @State private var scanned = false
    private var scanning: Bool { scanJob.isRunning }
    private var reviewLocked: Bool { scanning || scanJob.isRestored || scanJob.scopeChanged }

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .duplicates) {
                Button { addFolder() } label: { Label(AppLanguage.text("ضيف فولدر", "Add folder"), systemImage: "folder.badge.plus") }
                    .buttonStyle(GlassButtonStyle())
                    .disabled(scanning)
                Button { Task { await scan() } } label: { Label(AppLanguage.text("افحص", "Scan"), systemImage: "magnifyingglass") }
                    .buttonStyle(BrandButtonStyle())
                    .disabled(scanning || roots.isEmpty)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(roots, id: \.self) { root in
                        HStack(spacing: 6) {
                            Image(systemName: "folder.fill").foregroundStyle(Theme.accent).accessibilityHidden(true)
                            Text(root.lastPathComponent).ownDirection(root.lastPathComponent)
                            Button { roots.removeAll { $0 == root } } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.borderless).foregroundStyle(.secondary).disabled(scanning)
                                .accessibilityLabel(AppLanguage.text("شيل مجلد \(root.lastPathComponent) من الفحص", "Remove folder \(root.lastPathComponent) from the scan"))
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Theme.glassFill, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.glassEdge))
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.bottom, 12)
            ScanExclusionsView()
            ScanStatusView(scan: scanJob)
            if scanning {
                ScanningView(text: AppLanguage.text("بقارن الملفات بالحجم وبعدين بالـ SHA-256…", "Comparing file sizes, then SHA-256 contents…"), count: scanJob.progress.inspected)
            } else if !scanned {
                EmptyStateView(symbol: "square.on.square", title: AppLanguage.text("لاقي النسخ المكررة", "Find duplicate copies"),
                               message: AppLanguage.text("بنقارن محتوى الملفات نفسه مش الأسماء بس. أقدم نسخة في كل مجموعة بتفضل، ومينفعش تشيل كل النسخ.", "File contents are compared, not just names. The oldest copy in each group is preserved. At least one copy must remain."))
            } else if groups.isEmpty {
                EmptyStateView(symbol: "checkmark.seal", title: AppLanguage.text("ملقيناش تكرار في الفحص الحالي", "No duplicates found in this scan"), message: scanJob.report?.outcome == .partial ? AppLanguage.text("الفحص جزئي. فيه أماكن أو ملفات مقدرناش نقراها.", "Partial scan. Some locations or files could not be read.") : AppLanguage.text("النتيجة تخص المجلدات والملفات اللي اتفحصت بس.", "Results cover only the scanned folders and files."))
            } else {
                GroupedChecklist(groups: groups, selected: $selected, expandedByDefault: true, groupTitlesAreFilenames: true, selectionEnabled: !reviewLocked)
            }
            TrashActionBar(items: groups.flatMap(\.items).filter { selected.contains($0.id) },
                           validate: validate, onDone: { _ in Task { await scan() } },
                           selectableCount: groups.reduce(0) { $0 + $1.items.count - 1 },
                           onSelectAll: { on in selected = on ? Set(groups.flatMap { $0.items.dropFirst().map(\.id) }) : [] })
                .disabled(reviewLocked)
        }
        .onChange(of: reviewLocked) { _, locked in if locked { selected = [] } }
        .onDisappear { scanJob.cancel() }
        .task {
            await scanJob.restoreCached(key: .duplicates, configuration: DuplicateFinder.configuration(roots: roots))
            if let saved = scanJob.report, scanJob.isRestored { groups = saved.value; selected = []; scanned = true }
        }
        .onChange(of: roots) { _, value in
            UserDefaults.standard.set(value.map(\.path), forKey: "duplicateRoots.v1")
            scanJob.reset(); groups = []; selected = []; scanned = false
        }
    }

    private func validate() -> String? {
        let offending = groups.filter { g in g.items.allSatisfy { selected.contains($0.id) } }
        guard let first = offending.first else { return nil }
        return AppLanguage.text("اخترت كل نسخ \"\(first.title)\". لازم تسيب نسخة واحدة على الأقل في كل مجموعة.", "Every copy of \"\(first.title)\" is selected. Keep at least one copy in each group.")
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.prompt = AppLanguage.text("اختار", "Choose")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            for url in panel.urls where !roots.contains(url) { roots.append(url) }
        }
    }

    private func scan() async {
        selected = []
        let r = roots
        let report = await scanJob.runCached(key: .duplicates, configuration: DuplicateFinder.configuration(roots: roots)) { DuplicateFinder.scan(roots: r, context: $0) }
        guard scanJob.report?.finishedAt == report.finishedAt else { return }
        groups = report.outcome == .cancelled ? [] : report.value
        // Copies are the user's own files, so nothing starts ticked.
        selected = []
        scanned = report.outcome != .cancelled
    }
}

// MARK: - Trash

struct TrashView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject var model: AppModel
    @State private var confirmEmpty = false
    @State private var errorText: String?

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .trash) {
                Button { Task { await model.refreshTrash() } } label: { Label(AppLanguage.text("تحديث", "Refresh"), systemImage: "arrow.clockwise") }.disabled(model.trashScan.isRunning)
            }
            // The message below explains the missing permission and has the button for it.
            ScanStatusView(scan: model.trashScan, compact: true)
            VStack(spacing: 18) {
                Image(systemName: "trash.circle.fill")
                    .font(.system(size: 96))
                    .foregroundStyle(Pane.trash.tint.gradient)
                    .accessibilityHidden(true)
                if model.trashScan.isRunning {
                    ProgressView()
                } else if model.trashScan.report?.outcome == .cancelled {
                    Text(AppLanguage.text("قياس حجم السلة اتلغى؛ تقدر تعيده من تحديث.", "Trash measurement cancelled. Use Refresh to try again."))
                } else if let size = model.trashSize {
                    Text(size.bytes).font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                    Text(AppLanguage.text("حجم سلة المهملات دلوقتي", "Current Trash size")).foregroundStyle(.secondary)
                } else if model.trashChecked {
                    Text(AppLanguage.text("مش قادر أقرا حجم السلة", "Could not read Trash size")).font(.title3.bold())
                    Text(AppLanguage.text("نظام macOS بيحمي السلة. علشان نعرض حجمها، فعّل Sweeply في صفحة Full Disk Access من إعدادات النظام. التفريغ بيشتغل من غيرها.", "macOS protects Trash. To display its size, grant Sweeply Full Disk Access in System Settings, then Privacy & Security. Emptying Trash works without it."))
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
                    Button(AppLanguage.text("افتح إعدادات الخصوصية", "Open privacy settings")) {
                        DiskAccess.openSettings()
                    }
                } else {
                    ProgressView()
                }
                HStack(spacing: 12) {
                    Button { TrashService.revealTrash() } label: { Label(AppLanguage.text("افتح السلة في Finder", "Open Trash in Finder"), systemImage: "folder") }
                    Button(role: .destructive) { confirmEmpty = true } label: { Label(AppLanguage.text("فضّي السلة", "Empty Trash"), systemImage: "trash.slash") }
                        .buttonStyle(BrandButtonStyle())
                        .disabled(model.trashSize == 0)
                }
                .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task { await model.refreshTrash() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && !model.trashScan.isRunning { Task { await model.refreshTrash() } }
        }
        .onDisappear { model.trashScan.cancel() }
        .alert(AppLanguage.text("تفضّي السلة نهائيًا؟", "Permanently empty Trash?"), isPresented: $confirmEmpty) {
            Button(AppLanguage.text("فضّيها نهائيًا", "Empty permanently"), role: .destructive) {
                errorText = TrashService.emptyTrash()
                Task { await model.refreshTrash() }
            }
            Button(AppLanguage.text("إلغاء", "Cancel"), role: .cancel) {}
        } message: {
            Text(AppLanguage.text("دي الخطوة الوحيدة في Sweeply اللي بتمسح نهائي. أي حاجة في السلة مش هترجع تاني.", "This is Sweeply's permanent-deletion step. Items deleted from Trash cannot be restored."))
        }
        .alert(AppLanguage.text("حصلت مشكلة", "A problem occurred"), isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button(AppLanguage.text("تمام", "OK"), role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }
}
