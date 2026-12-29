// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Replaces inert cleanup controls only for restored review-only results.
/// Starts the existing read-only scan; never changes selection or execution eligibility.
struct SavedResultActionBar: View {
    let rescan: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) { explanation; Spacer(minLength: 12); rescanButton }
            VStack(alignment: .leading, spacing: 12) { explanation; rescanButton }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.secondary.opacity(0.25)))
        .padding(.horizontal, 16).padding(.vertical, 10)
        // Reserve room before the results list without forcing the split view's fitting height.
        .layoutPriority(1)
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(AppLanguage.text("الاختيار مقفول لحد فحص جديد", "Selection is locked until a new scan"), systemImage: "lock.circle")
                .font(.headline)
            Text(AppLanguage.text("دي نتيجة محفوظة والملفات ممكن تكون اتغيّرت. بعد الفحص تقدر تراجع العناصر المتاحة وتختار؛ مفيش نقل تلقائي للسلة.", "These are saved results and files may have changed. Scan again, then review and select available items. Nothing is moved automatically."))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var rescanButton: some View {
        Button(action: rescan) {
            Label(AppLanguage.text("افحص من جديد عشان تختار", "Scan again to select"), systemImage: "arrow.clockwise")
        }
        .buttonStyle(.borderedProminent).controlSize(.large)
        .accessibilityHint(AppLanguage.text("بيبدأ فحص جديد فقط، من غير اختيار أو نقل ملفات تلقائيًا.", "Starts a new scan without selecting or moving files automatically."))
    }
}
