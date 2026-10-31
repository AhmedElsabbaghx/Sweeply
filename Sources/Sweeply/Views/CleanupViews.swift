import SwiftUI
import AppKit

// MARK: - Quick scan dashboard

struct SmartScanView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var exclusions = ScanExclusions.shared
    @State private var disk = DiskInfo.current()

    var body: some View {
        VStack(spacing: 0) {
            ScanExclusionsView()
            ScanStatusView(scan: model.junkScan)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .center, spacing: 20) {
                        LogoMark(size: 84)
                        VStack(alignment: .leading, spacing: 8) {
                            Text("خلّي مساحة الماك أوضح").font(.largeTitle.bold())
                            Text("فحص سريع للكاش والسجلات وملفات التثبيت. انت بتراجع وتختار قبل أي نقل للسلة.")
                                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 12) {
                                Button {
                                    Task { await model.scanJunk(); disk = DiskInfo.current() }
                                } label: {
                                    Label(model.isScanningJunk ? "الفحص شغّال" : (model.junkScanned ? "افحص تاني" : "ابدأ الفحص السريع"), systemImage: "sparkles")
                                }
                                .buttonStyle(BrandButtonStyle()).disabled(model.isScanningJunk)
                                Text("فحص فقط؛ مفيش حذف تلقائي").font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.top, 4)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("المساحة المتاحة على الديسك", systemImage: "internaldrive")
                            Spacer()
                            Text("\(disk.free.bytes) من \(disk.total.bytes)").monospacedDigit()
                        }
                        ProgressView(value: disk.total > 0 ? min(max(Double(disk.total - disk.free) / Double(disk.total), 0), 1) : 0)
                            .tint(Theme.accent)
                        Text("نقل الملفات للسلة مش بيحرر مساحتها فورًا. تقدير التنظيف مختلف عن المساحة المتاحة.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(18).background(Theme.card, in: RoundedRectangle(cornerRadius: 16))

                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("عندك مشكلة ومش عارف تبدأ منين؟").font(.headline)
                            Text("المساعد يوضح اللي عندنا عليه بيانات ويقترح خطوات حسب هدفك.").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("افتح مساعد حل المشاكل") { model.pane = .advisor }.buttonStyle(BrandButtonStyle())
                    }
                    .padding(18).background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
                    Text("اختار اللي محتاج تراجعه").font(.title3.bold())
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 16)], spacing: 16) {
                        SummaryCard(pane: .junk, value: model.junkScanned ? model.junkTotal.bytes : "جاهز للفحص",
                                    caption: model.junkScan.report?.outcome == .partial ? "حجم اللي قدرنا نقراه — الفحص جزئي" : "راجع الكاش والسجلات وملفات التثبيت") { model.pane = .junk }
                        SummaryCard(pane: .large, value: "ملفات كبيرة وقديمة",
                                    caption: "فحص مستقل تختار فيه الحجم والعمر؛ مفيش اختيار تلقائي") { model.pane = .large }
                        SummaryCard(pane: .spaceLens, value: "اعرف المساحة فين",
                                    caption: "استكشف المجلدات مرتبة بالحجم") { model.pane = .spaceLens }
                        SummaryCard(pane: .uninstaller, value: "تطبيقات وبواقيها",
                                    caption: "راجع التطبيق وبياناته قبل الإزالة") { model.pane = .uninstaller }
                    }
                }
                .padding(24)
            }
            if model.junkScanned {
                Divider()
                TrashActionBar(items: model.selectedJunk, onDone: { _ in Task { await model.scanJunk() } },
                               selectableCount: model.junkCount, onSelectAll: model.selectAllJunk)
                    .disabled(model.isScanningJunk || model.junkScan.isRestored || model.junkScan.scopeChanged)
            }
        }
    }
}

private struct SummaryCard: View {
    let pane: Pane
    let value: String
    let caption: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    IconTile(symbol: pane.symbol, tint: pane.tint, size: 34)
                    Spacer()
                    Image(systemName: "chevron.left").foregroundStyle(.tertiary)
                }
                Text(pane.title).font(.subheadline).foregroundStyle(.secondary)
                Text(value).font(.system(size: 24, weight: .bold, design: .rounded)).monospacedDigit()
                Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(pane.tint.opacity(0.25)))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - System junk

struct JunkView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var exclusions = ScanExclusions.shared

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .junk) {
                Button {
                    Task { await model.scanJunk() }
                } label: {
                    Label(model.junkScanned ? "افحص تاني" : "افحص", systemImage: "magnifyingglass")
                }
                .buttonStyle(BrandButtonStyle())
                .disabled(model.isScanningJunk)
            }
            ScanExclusionsView()
            ScanStatusView(scan: model.junkScan)
            Divider()
            if model.isScanningJunk {
                ScanningView(text: "بدوّر على الكاش والسجلات والملفات المؤقتة…")
            } else if !model.junkScanned {
                EmptyStateView(symbol: "wind", title: "لسه مفحصناش",
                               message: "دوس افحص وهنعرضلك كل حاجة قبل ما نلمسها. كاش تطبيقات Apple بيظهر بس مش متعلّم عليه.")
            } else if model.junkGroups.isEmpty {
                EmptyStateView(symbol: "checkmark.seal", title: "مفيش نتائج في الأماكن اللي اتقرت",
                               message: model.junkScan.report?.outcome == .partial ? "فيه أماكن مقدرناش نقراها. افتح تفاصيل الفحص لمعرفة السبب." : "الفحص الحالي ملقاش ملفات تنظيف في النطاق المحدد.")
            } else {
                GroupedChecklist(groups: model.junkGroups, selected: $model.junkSelected)
            }
            Divider()
            TrashActionBar(items: model.selectedJunk, onDone: { _ in Task { await model.scanJunk() } },
                           selectableCount: model.junkCount, onSelectAll: model.selectAllJunk)
                .disabled(model.isScanningJunk || model.junkScan.isRestored || model.junkScan.scopeChanged)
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

    private let sizes = [50, 100, 500, 1000]
    private let ages = [(0, "أي وقت"), (90, "أقدم من 3 شهور"), (180, "أقدم من 6 شهور"), (365, "أقدم من سنة"), (730, "أقدم من سنتين")]

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .large) {
                Picker("الحجم", selection: $minMB) {
                    ForEach(sizes, id: \.self) { Text($0 >= 1000 ? "+\($0 / 1000) GB" : "+\($0) MB").tag($0) }
                }
                .frame(width: 150).disabled(scanning)
                Picker("آخر استخدام", selection: $age) {
                    ForEach(ages, id: \.0) { Text($0.1).tag($0.0) }
                }
                .frame(width: 230).disabled(scanning)
                Button { Task { await scan() } } label: { Label("افحص", systemImage: "magnifyingglass") }
                    .buttonStyle(BrandButtonStyle())
                    .disabled(scanning)
            }
            ScanExclusionsView()
            ScanStatusView(scan: scanJob)
            Divider()
            if scanning {
                ScanningView(text: "بلف على Desktop و Documents و Downloads و Movies و Music و Pictures…")
            } else if !scanned {
                EmptyStateView(symbol: "externaldrive", title: "دوّر على اللي واكل المساحة",
                               message: "اختار الحجم والعمر ودوس افحص. مفيش حاجة بتتعلّم لوحدها هنا، انت اللي بتختار.")
            } else if items.isEmpty {
                EmptyStateView(symbol: "checkmark.seal", title: "مفيش نتائج بالمواصفات دي", message: scanJob.report?.outcome == .partial ? "الفحص جزئي. راجع تفاصيل القراءة قبل تغيير الفلاتر." : "ده اللي ظهر في نطاق الفحص الحالي. جرّب حجم أصغر أو عمر أقل.")
            } else {
                List(items) { item in
                    ItemRow(item: item, isOn: Binding(
                        get: { selected.contains(item.id) },
                        set: { if $0 { selected.insert(item.id) } else { selected.remove(item.id) } }))
                }
                .listStyle(.inset)
            }
            Divider()
            TrashActionBar(items: items.filter { selected.contains($0.id) }, onDone: { r in
                Task { await scan() }
            },
                           selectableCount: items.count,
                           onSelectAll: { on in selected = on ? Set(items.map(\.id)) : [] })
                .disabled(scanning || scanJob.isRestored || scanJob.scopeChanged)
        }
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

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .duplicates) {
                Button { addFolder() } label: { Label("ضيف فولدر", systemImage: "folder.badge.plus") }
                    .disabled(scanning)
                Button { Task { await scan() } } label: { Label("افحص", systemImage: "magnifyingglass") }
                    .buttonStyle(BrandButtonStyle())
                    .disabled(scanning || roots.isEmpty)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(roots, id: \.self) { root in
                        HStack(spacing: 6) {
                            Image(systemName: "folder.fill").foregroundStyle(Pane.duplicates.tint)
                            Text(root.lastPathComponent)
                            Button { roots.removeAll { $0 == root } } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.borderless).foregroundStyle(.secondary).disabled(scanning)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Theme.card, in: Capsule())
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.bottom, 12)
            ScanExclusionsView()
            ScanStatusView(scan: scanJob)
            Divider()
            if scanning {
                ScanningView(text: "بقارن الملفات بالحجم وبعدين بالـ SHA-256…")
            } else if !scanned {
                EmptyStateView(symbol: "square.on.square", title: "لاقي النسخ المكررة",
                               message: "بنقارن محتوى الملفات نفسه مش الأسماء بس. أقدم نسخة في كل مجموعة بتفضل، ومينفعش تشيل كل النسخ.")
            } else if groups.isEmpty {
                EmptyStateView(symbol: "checkmark.seal", title: "ملقيناش تكرار في الفحص الحالي", message: scanJob.report?.outcome == .partial ? "الفحص جزئي. فيه أماكن أو ملفات مقدرناش نقراها." : "النتيجة تخص المجلدات والملفات اللي اتفحصت بس.")
            } else {
                GroupedChecklist(groups: groups, selected: $selected, expandedByDefault: true)
            }
            Divider()
            TrashActionBar(items: groups.flatMap(\.items).filter { selected.contains($0.id) },
                           validate: validate, onDone: { _ in Task { await scan() } },
                           selectableCount: groups.reduce(0) { $0 + $1.items.count - 1 },
                           onSelectAll: { on in selected = on ? Set(groups.flatMap { $0.items.dropFirst().map(\.id) }) : [] })
                .disabled(scanning || scanJob.isRestored || scanJob.scopeChanged)
        }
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
        selected = report.outcome == .completed ? Set(groups.flatMap { $0.items.filter(\.recommended).map(\.id) }) : []
        scanned = report.outcome != .cancelled
    }
}

// MARK: - Trash

struct TrashView: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmEmpty = false
    @State private var errorText: String?

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(pane: .trash) {
                Button { Task { await model.refreshTrash() } } label: { Label("تحديث", systemImage: "arrow.clockwise") }.disabled(model.trashScan.isRunning)
            }
            ScanStatusView(scan: model.trashScan)
            Divider()
            VStack(spacing: 18) {
                Image(systemName: "trash.circle.fill")
                    .font(.system(size: 96))
                    .foregroundStyle(Pane.trash.tint.gradient)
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
