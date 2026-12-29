// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

extension AppLanguage {
    static var layoutDirection: LayoutDirection { english ? .leftToRight : .rightToLeft }
}

extension View {
    /// For a file, app or process name shown on its own, whatever the language of the app around it.
    func ownDirection(_ name: String) -> some View {
        environment(\.layoutDirection, AppLanguage.readsRightToLeft(name) ? .rightToLeft : .leftToRight)
    }
}

/// Rebuilds presentation when the language changes while preserving the shared app model.
/// Open confirmations are dismissed so they are reviewed in the newly selected language.
struct AppLanguageEnvironment: ViewModifier {
    @AppStorage(AppLanguage.preferenceKey) private var language = "ar"

    func body(content: Content) -> some View {
        content
            .id(language)
            .environment(\.locale, AppLanguage.locale)
            .environment(\.layoutDirection, AppLanguage.layoutDirection)
            .onAppear { AppMenus.update() }
            .onChange(of: language) { _, _ in AppMenus.update() }
    }
}


@MainActor
private enum AppMenus {
    static func update() {
        let titles = [
            "تعديل": "Edit", "عرض": "View", "نافذة": "Window", "مساعدة": "Help",
            "خدمات": "Services", "إخفاء Sweeply": "Hide Sweeply", "إخفاء الآخرين": "Hide Others",
            "إظهار الكل": "Show All", "حول Sweeply": "About Sweeply",
            "إعدادات…": "Settings…", "الإعدادات…": "Settings…",
            "تراجع": "Undo", "إعادة": "Redo", "قص": "Cut", "نسخ": "Copy",
            "لصق": "Paste", "تحديد الكل": "Select All", "إغلاق": "Close",
            "تصغير": "Minimize", "تكبير/تصغير": "Zoom", "إحضار الكل إلى المقدمة": "Bring All to Front"
        ]
        func update(_ menu: NSMenu) {
            for item in menu.items {
                if AppLanguage.english, let title = titles[item.title] { item.title = title }
                else if !AppLanguage.english, let title = titles.first(where: { $0.value == item.title })?.key {
                    item.title = title
                }
                if let submenu = item.submenu { update(submenu) }
            }
        }
        if let menu = NSApp.mainMenu { update(menu) }
    }
}
