import SwiftUI

enum Pane: String, CaseIterable, Identifiable, Hashable {
    case smart, advisor, history, monitor, junk, browserCache, large, spaceLens, duplicates, trash, uninstaller, login

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smart: "الفحص الذكي"
        case .advisor: "مساعد حل المشاكل"
        case .history: "سجل التنظيف"
        case .monitor: "مراقب النظام"
        case .junk: "ملفات النظام الزايدة"
        case .browserCache: "كاش المتصفحات"
        case .large: "ملفات كبيرة وقديمة"
        case .spaceLens: "خريطة المساحة"
        case .duplicates: "ملفات مكررة"
        case .trash: "سلة المهملات"
        case .uninstaller: "إزالة التطبيقات"
        case .login: "عناصر بدء التشغيل"
        }
    }

    var subtitle: String {
        switch self {
        case .smart: "فحص تنظيف محدد وواضح"
        case .advisor: "نربط هدفك بالبيانات المتاحة وخطوات قابلة للمراجعة"
        case .history: "نتيجة كل عنصر والاسترجاع المتاح من السلة"
        case .monitor: "استهلاك المعالج والذاكرة والديسك لحظة بلحظة"
        case .browserCache: "مسارات كاش معروفة لكل متصفح وملف شخصي، بمراجعتك اليدوية"
        case .junk: "كاش وسجلات وملفات مؤقتة ممكن تتشال بأمان"
        case .large: "الملفات اللي واخدة مساحة كبيرة أو مستخدمتهاش من زمان"
        case .spaceLens: "شوف إيه اللي واكل الديسك فولدر فولدر"
        case .duplicates: "نسخ متطابقة من نفس الملف"
        case .trash: "شوف حجم السلة وفضّيها"
        case .uninstaller: "راجع التطبيق وملفاته المرتبطة قبل الإزالة"
        case .login: "الحاجات اللي بتشتغل لوحدها مع الماك"
        }
    }

    var symbol: String {
        switch self {
        case .smart: "sparkles"
        case .advisor: "lightbulb"
        case .history: "clock.arrow.circlepath"
        case .monitor: "gauge.with.dots.needle.67percent"
        case .junk: "wind"
        case .browserCache: "globe"
        case .large: "externaldrive.fill"
        case .spaceLens: "chart.bar.doc.horizontal"
        case .duplicates: "square.on.square"
        case .trash: "trash.fill"
        case .uninstaller: "app.badge.checkmark"
        case .login: "power"
        }
    }

    var tint: Color {
        switch self {
        case .smart: Theme.accent
        case .advisor: Theme.accent
        case .history: Color(red: 0.27, green: 0.56, blue: 0.76)
        case .monitor: Color(red: 0.36, green: 0.42, blue: 0.95)
        case .junk: Color(red: 0.12, green: 0.66, blue: 0.82)
        case .browserCache: Color(red: 0.25, green: 0.60, blue: 0.90)
        case .large: Color(red: 0.95, green: 0.55, blue: 0.20)
        case .spaceLens: Color(red: 0.13, green: 0.55, blue: 0.78)
        case .duplicates: Color(red: 0.62, green: 0.40, blue: 0.92)
        case .trash: Color(red: 0.90, green: 0.33, blue: 0.40)
        case .uninstaller: Color(red: 0.20, green: 0.70, blue: 0.40)
        case .login: Color(red: 0.85, green: 0.45, blue: 0.70)
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            List(selection: $model.pane) {
                Section("نظرة عامة") { row(.smart); row(.advisor); row(.monitor); row(.history) }
                Section("تنظيف") { row(.junk); row(.browserCache); row(.large); row(.duplicates) }
                Section("المساحة والتطبيقات") { row(.spaceLens); row(.trash); row(.uninstaller); row(.login) }
            }
            .listStyle(.sidebar)
            .tint(Theme.accent)
            .safeAreaInset(edge: .top) { brand }
            .navigationSplitViewColumnWidth(min: 220, ideal: 232, max: 280)
        } detail: {
            detail
                .background(Theme.background)
        }
    }

    private var brand: some View {
        HStack(spacing: 12) {
            LogoMark(size: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("Sweeply").font(.headline)
                Text("ماكك نضيف وخفيف").font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func row(_ pane: Pane) -> some View {
        // One quiet symbol color, so selection is the strongest thing in the column.
        Label {
            Text(pane.title).lineLimit(1)
        } icon: {
            Image(systemName: pane.symbol).accessibilityHidden(true)
        }
        .listItemTint(Theme.accent)
        .help(pane.subtitle)
        .accessibilityHint(pane.subtitle)
        .tag(pane)
    }

    @ViewBuilder private var detail: some View {
        switch model.pane ?? .smart {
        case .smart: SmartScanView()
        case .advisor: AdvisorView()
        case .history: CleanupHistoryView()
        case .monitor: MonitorView()
        case .junk: JunkView()
        case .browserCache: BrowserCacheView()
        case .large: LargeFilesView()
        case .spaceLens: SpaceLensView()
        case .duplicates: DuplicatesView()
        case .trash: TrashView()
        case .uninstaller: UninstallerView()
        case .login: LoginItemsView()
        }
    }
}
