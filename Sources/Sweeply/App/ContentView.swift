// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

enum Pane: String, CaseIterable, Identifiable, Hashable {
    case smart, advisor, care, history, monitor, junk, browserCache, premiereCache, large, spaceLens, duplicates, trash, uninstaller, login

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smart: AppLanguage.text("الفحص الذكي", "Smart Scan")
        case .advisor: AppLanguage.text("مساعد حل المشاكل", "Troubleshooting Assistant")
        case .care: AppLanguage.text("الصيانة والأمان", "Maintenance and Security")
        case .history: AppLanguage.text("سجل التنظيف", "Cleanup History")
        case .monitor: AppLanguage.text("مراقب النظام", "System Monitor")
        case .junk: AppLanguage.text("ملفات النظام الزايدة", "System Junk")
        case .browserCache: AppLanguage.text("كاش المتصفحات", "Browser Cache")
        case .premiereCache: AppLanguage.text("كاش بريمير", "Premiere Cache")
        case .large: AppLanguage.text("ملفات كبيرة وقديمة", "Large and Old Files")
        case .spaceLens: AppLanguage.text("خريطة المساحة", "Space Map")
        case .duplicates: AppLanguage.text("ملفات مكررة", "Duplicate Files")
        case .trash: AppLanguage.text("سلة المهملات", "Trash")
        case .uninstaller: AppLanguage.text("إزالة التطبيقات", "App Uninstaller")
        case .login: AppLanguage.text("عناصر بدء التشغيل", "Startup Items")
        }
    }

    var subtitle: String {
        switch self {
        case .smart: AppLanguage.text("فحص تنظيف محدد وواضح", "Review a clearly defined cleanup scope")
        case .advisor: AppLanguage.text("نربط هدفك بالبيانات المتاحة وخطوات قابلة للمراجعة", "Review available evidence and suggested steps")
        case .care: AppLanguage.text("راجع حماية الماك، وصلّح المشاكل الشائعة", "Check what protects this Mac and fix common problems")
        case .history: AppLanguage.text("نتيجة كل عنصر والاسترجاع المتاح من السلة", "Per-file outcomes and available Trash recovery")
        case .monitor: AppLanguage.text("استهلاك المعالج والذاكرة والديسك لحظة بلحظة", "Live CPU, memory, and disk readings")
        case .browserCache: AppLanguage.text("مسارات كاش معروفة لكل متصفح وملف شخصي، بمراجعتك اليدوية", "Known browser and profile cache locations for your review")
        case .junk: AppLanguage.text("كاش وسجلات وملفات مؤقتة ممكن تتشال بأمان", "Review cache, logs, and temporary files")
        case .premiereCache: AppLanguage.text("اعرف مساحة كاش الوسائط ومكانه", "Check media cache size and location")
        case .large: AppLanguage.text("الملفات اللي واخدة مساحة كبيرة أو مستخدمتهاش من زمان", "Review large files and files unused for a long time")
        case .spaceLens: AppLanguage.text("شوف إيه اللي واكل الديسك فولدر فولدر", "Explore folder sizes one level at a time")
        case .duplicates: AppLanguage.text("نسخ متطابقة من نفس الملف", "Identical copies of the same file")
        case .trash: AppLanguage.text("شوف حجم السلة وفضّيها", "Review Trash size and empty it")
        case .uninstaller: AppLanguage.text("راجع التطبيق وملفاته المرتبطة قبل الإزالة", "Review an app and its associated files before removal")
        case .login: AppLanguage.text("الحاجات اللي بتشتغل لوحدها مع الماك", "Items that start automatically with your Mac")
        }
    }

    var symbol: String {
        switch self {
        case .smart: "sparkles"
        case .advisor: "lightbulb"
        case .care: "checkmark.shield"
        case .history: "clock.arrow.circlepath"
        case .monitor: "gauge.with.dots.needle.67percent"
        case .junk: "wind"
        case .browserCache: "globe"
        case .premiereCache: "film"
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
        case .care: Color(red: 0.16, green: 0.62, blue: 0.48)
        case .history: Color(red: 0.27, green: 0.56, blue: 0.76)
        case .monitor: Color(red: 0.36, green: 0.42, blue: 0.95)
        case .junk: Color(red: 0.12, green: 0.66, blue: 0.82)
        case .browserCache: Color(red: 0.25, green: 0.60, blue: 0.90)
        case .premiereCache: Color(red: 0.62, green: 0.52, blue: 0.92)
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationSplitView {
            GlassSidebar(selection: $model.pane)
                .tint(Theme.accent)
                .navigationSplitViewColumnWidth(min: 220, ideal: 232, max: 280)
        } detail: {
            ZStack {
                detail
                    .id(model.pane ?? .smart)
                    .transition(.paneSwap(reduceMotion: reduceMotion))
            }
            .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.88), value: model.pane ?? .smart)
            .background(GlassBackdrop())
            .tint(Theme.accent)
            // Buttons with no style of their own take the glass look.
            .buttonStyle(GlassButtonStyle())
            .toolbarBackground(.hidden, for: .windowToolbar)
        }
    }

    @ViewBuilder private var detail: some View {
        switch model.pane ?? .smart {
        case .smart: SmartScanView()
        case .advisor: AdvisorView()
        case .care: SystemCareView()
        case .history: CleanupHistoryView()
        case .monitor: MonitorView()
        case .junk: JunkView()
        case .browserCache: BrowserCacheView()
        case .premiereCache: PremiereCacheView()
        case .large: LargeFilesView()
        case .spaceLens: SpaceLensView()
        case .duplicates: DuplicatesView()
        case .trash: TrashView()
        case .uninstaller: UninstallerView(transfer: model.uninstallTransfer)
        case .login: LoginItemsView()
        }
    }
}
