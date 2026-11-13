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
                            Text("مساحتك").foregroundStyle(.primary)
                            Text("بوضوح").foregroundStyle(.primary.opacity(0.5))
                        }
                        .font(.system(size: 36, weight: .semibold))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("مساحتك بوضوح")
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
                                    caption: evidence.showsMeasuredBytes ? evidence.measurementLabel : "الكاش والسجلات وملفات التثبيت، مع سبب كل عنصر") { model.pane = .junk }
                        SummaryCard(pane: .large, caption: "حدّد الحجم والعمر؛ الاختيار بإيدك") { model.pane = .large }
                        SummaryCard(pane: .spaceLens, caption: "استكشف أحجام المجلدات خطوة بخطوة") { model.pane = .spaceLens }
                        SummaryCard(pane: .uninstaller, caption: "التطبيق وبياناته، بحدود ملكية واضحة") { model.pane = .uninstaller }
                        SummaryCard(pane: .advisor, caption: "يربط هدفك بالبيانات المتاحة، ويقولك إيه اللي لسه محتاج قياس") { model.pane = .advisor }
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
            Text(evidence.message).font(.callout).foregroundStyle(Theme.secondaryText)
            HStack(spacing: 12) {
                Button {
                    Task { await model.scanJunk(); refreshDisk() }
                } label: {
                    Label(model.isScanningJunk ? "الفحص شغّال" : (model.junkScanned ? "افحص من جديد" : "ابدأ الفحص"),
                          systemImage: "magnifyingglass")
                }
                .buttonStyle(BrandButtonStyle()).disabled(model.isScanningJunk)
                Button("راجع الملفات") { model.pane = .junk }.buttonStyle(GlassButtonStyle())
            }
            Text("النقل للسلة مش بيفرّغ مساحة القرص؛ المساحة بتفضل مستخدمة لحد حذف العنصر من السلة.")
                .font(.caption).foregroundStyle(Theme.secondaryText)
            HStack(spacing: 6) {
                Text("قراءة مساحة القرص:").font(.caption2)
                Text(diskReadAt, format: .dateTime.hour().minute()).font(.caption2).monospacedDigit()
                Button { refreshDisk() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).accessibilityLabel("حدّث قراءة مساحة القرص")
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

    var body: some View {
        Button(action: action) {
            HStack(spacing: 13) {
                IconTile(symbol: pane.symbol, tint: Theme.accent, size: 42).accessibilityHidden(true)
                    .scaleEffect(hovered && !reduceMotion ? 1.09 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pane.title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    Text(caption).font(.callout).foregroundStyle(Theme.secondaryText).lineLimit(2)
                }
                Spacer(minLength: 8)
                if let value { Text(value).font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundStyle(.primary) }
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.accent.opacity(hovered ? 0.24 : 0))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(hovered ? Theme.accent.opacity(0.6) : Theme.glassEdge))
                    .overlay(Image(systemName: "arrow.left").font(.caption.weight(.semibold)).foregroundStyle(.primary)
                        .offset(x: hovered && !reduceMotion ? -3 : 0))
                    .frame(width: 34, height: 34)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovered ? Theme.glassFill.opacity(2) : Theme.glassFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(hovered ? Theme.accent.opacity(0.5) : Theme.glassEdge.opacity(0.55)))
            .modifier(HoverSpotlight(radius: 16))
            .contentShape(RoundedRectangle(cornerRadius: 16))
            .offset(x: hovered && !reduceMotion ? -4 : 0)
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
                    Label(model.junkScanned ? "افحص تاني" : "افحص", systemImage: "magnifyingglass")
                }
                .buttonStyle(BrandButtonStyle()).disabled(model.isScanningJunk)
            }
            HStack(spacing: 12) {
                ScanEvidencePill(evidence: evidence)
                Text(evidence == .nothingFound ? "مفيش حاجة تتراجع في النتيجة دي." : "راجع الأسباب والاختيارات. النقل للسلة خطوة مستقلة.")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
                Spacer(minLength: 0)
            }.padding(.horizontal, 24).padding(.bottom, 12)
            ScanExclusionsView()
            ScanStatusView(scan: model.junkScan)
            if model.isScanningJunk {
                ScanningView(text: "بنراجع الملفات في الأماكن المحددة…", count: model.junkScan.progress.inspected)
            } else if !model.junkScanned {
                EmptyStateView(symbol: "doc.text.magnifyingglass", title: "خلّينا نشوف الموجود الأول",
                               message: "ابدأ الفحص لعرض الكاش والسجلات وملفات التثبيت مع أسبابها، وبعدها راجع الاختيار قبل أي نقل.")
            } else if model.junkGroups.isEmpty {
                EmptyStateView(symbol: "doc.text.magnifyingglass", title: "مفيش عناصر في النتيجة دي",
                               message: evidence == .partial ? "فيه أماكن مقدرناش نقراها. راجع تفاصيل الفحص؛ النتيجة مش إجمالي الجهاز." : "الفحص ملقاش عناصر تنظيف في الأماكن اللي اتقرت. ده مش تقييم شامل لحالة الجهاز.")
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
    private let ages = [(0, "أي وقت"), (90, "أقدم من 3 شهور"), (180, "أقدم من 6 شهور"), (365, "أقدم من سنة"), (730, "أقدم من سنتين")]

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .large) {
                Button { Task { await scan() } } label: { Label("افحص", systemImage: "magnifyingglass") }
                    .buttonStyle(BrandButtonStyle())
                    .disabled(scanning)
            }
            HStack(spacing: 16) {
                Picker("الحجم", selection: $minMB) {
                    ForEach(sizes, id: \.self) { Text($0 >= 1000 ? "+\($0 / 1000) GB" : "+\($0) MB").tag($0) }
                }
                .frame(width: 150).disabled(scanning)
                Picker("آخر استخدام", selection: $age) {
                    ForEach(ages, id: \.0) { Text($0.1).tag($0.0) }
                }
                .frame(width: 230).disabled(scanning)
                Spacer(minLength: 0)
            }.padding(.horizontal, 24).padding(.bottom, 12)
            ScanExclusionsView()
            ScanStatusView(scan: scanJob)
            if scanning {
                ScanningView(text: "بلف على Desktop و Documents و Downloads و Movies و Music و Pictures…", count: scanJob.progress.inspected)
            } else if !scanned {
                EmptyStateView(symbol: "externaldrive", title: "دوّر على اللي واكل المساحة",
                               message: "اختار الحجم والعمر ودوس افحص. مفيش حاجة بتتعلّم لوحدها هنا، انت اللي بتختار.")
            } else if items.isEmpty {
                EmptyStateView(symbol: "checkmark.seal", title: "مفيش نتائج بالمواصفات دي", message: scanJob.report?.outcome == .partial ? "الفحص جزئي. راجع تفاصيل القراءة قبل تغيير الفلاتر." : "ده اللي ظهر في نطاق الفحص الحالي. جرّب حجم أصغر أو عمر أقل.")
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
                Button { addFolder() } label: { Label("ضيف فولدر", systemImage: "folder.badge.plus") }
                    .buttonStyle(GlassButtonStyle())
                    .disabled(scanning)
                Button { Task { await scan() } } label: { Label("افحص", systemImage: "magnifyingglass") }
                    .buttonStyle(BrandButtonStyle())
                    .disabled(scanning || roots.isEmpty)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(roots, id: \.self) { root in
                        HStack(spacing: 6) {
                            Image(systemName: "folder.fill").foregroundStyle(Theme.accent).accessibilityHidden(true)
                            Text(root.lastPathComponent)
                            Button { roots.removeAll { $0 == root } } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.borderless).foregroundStyle(.secondary).disabled(scanning)
                                .accessibilityLabel("شيل مجلد \(root.lastPathComponent) من الفحص")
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
                ScanningView(text: "بقارن الملفات بالحجم وبعدين بالـ SHA-256…", count: scanJob.progress.inspected)
            } else if !scanned {
                EmptyStateView(symbol: "square.on.square", title: "لاقي النسخ المكررة",
                               message: "بنقارن محتوى الملفات نفسه مش الأسماء بس. أقدم نسخة في كل مجموعة بتفضل، ومينفعش تشيل كل النسخ.")
            } else if groups.isEmpty {
                EmptyStateView(symbol: "checkmark.seal", title: "ملقيناش تكرار في الفحص الحالي", message: scanJob.report?.outcome == .partial ? "الفحص جزئي. فيه أماكن أو ملفات مقدرناش نقراها." : "النتيجة تخص المجلدات والملفات اللي اتفحصت بس.")
            } else {
                GroupedChecklist(groups: groups, selected: $selected, expandedByDefault: true, selectionEnabled: !reviewLocked)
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
        return "اخترت كل نسخ \"\(first.title)\". لازم تسيب نسخة واحدة على الأقل في كل مجموعة."
    }

    private func addFolder() {
        let panel = NSOpenPanel()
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
                Button { Task { await model.refreshTrash() } } label: { Label("تحديث", systemImage: "arrow.clockwise") }.disabled(model.trashScan.isRunning)
            }
            ScanStatusView(scan: model.trashScan)
            VStack(spacing: 18) {
                Image(systemName: "trash.circle.fill")
                    .font(.system(size: 96))
                    .foregroundStyle(Pane.trash.tint.gradient)
                    .accessibilityHidden(true)
                if model.trashScan.isRunning {
                    ProgressView()
                } else if model.trashScan.report?.outcome == .cancelled {
                    Text("قياس حجم السلة اتلغى؛ تقدر تعيده من تحديث.")
                } else if let size = model.trashSize {
                    Text(size.bytes).font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("حجم سلة المهملات دلوقتي").foregroundStyle(.secondary)
                } else if model.trashChecked {
                    Text("مش قادر أقرا حجم السلة").font(.title3.bold())
                    Text("macOS بيحمي السلة. علشان نعرض حجمها، ادّي Sweeply صلاحية Full Disk Access من System Settings ← Privacy & Security. التفريغ بيشتغل من غيرها.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
                    Button("افتح إعدادات الخصوصية") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                } else {
                    ProgressView()
                }
                HStack(spacing: 12) {
                    Button { TrashService.revealTrash() } label: { Label("افتح السلة في Finder", systemImage: "folder") }
                    Button(role: .destructive) { confirmEmpty = true } label: { Label("فضّي السلة", systemImage: "trash.slash") }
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
        .alert("تفضّي السلة نهائيًا؟", isPresented: $confirmEmpty) {
            Button("فضّيها نهائيًا", role: .destructive) {
                errorText = TrashService.emptyTrash()
                Task { await model.refreshTrash() }
            }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("دي الخطوة الوحيدة في Sweeply اللي بتمسح نهائي. أي حاجة في السلة مش هترجع تاني.")
        }
        .alert("حصلت مشكلة", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("تمام", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }
}
