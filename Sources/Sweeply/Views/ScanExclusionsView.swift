// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import AppKit

struct ScanExclusionsView: View {
    @ObservedObject private var exclusions = ScanExclusions.shared
    @State private var expanded = false
    var body: some View {
        HStack {
            Button { expanded = true } label: {
                Label(AppLanguage.text("استثناءات الفحص: \(exclusions.paths.count)", "Scan exclusions: \(exclusions.paths.count)"), systemImage: "line.3.horizontal.decrease.circle")
            }
            .buttonStyle(.borderless)
            Spacer()
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        // Inline disclosure content can inflate NavigationSplitView's fitting height on macOS.
        // A bounded sheet keeps settings reachable without changing the scan pane's size.
        .sheet(isPresented: $expanded) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Label(AppLanguage.text("استثناءات الفحص", "Scan exclusions"), systemImage: "line.3.horizontal.decrease.circle").font(.title2.bold())
                    Spacer()
                    Button(AppLanguage.text("تم", "Done")) { expanded = false }.keyboardShortcut(.cancelAction)
                }
                Text(AppLanguage.text("المسارات دي ومحتوياتها بتتخطى الفحص، ونقل أي مجلد يحتوي عليها بيتمنع كمان. تغييرها يحتاج فحص جديد. الاستثناءات ما بتمنحش صلاحيات قراءة.", "These paths and their contents are skipped. Moving a parent folder that contains them is blocked too. Changing exclusions requires a new scan. Exclusions do not grant read access."))
                    .font(.callout).foregroundStyle(.secondary)
                Divider()
                if exclusions.paths.isEmpty {
                    Text(AppLanguage.text("لسه مفيش مسارات مستثناة.", "No excluded paths yet.")).foregroundStyle(.secondary)
                    Spacer()
                } else {
                    KeyboardScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(exclusions.paths, id: \.self) { path in
                                HStack(alignment: .top) {
                                    Text(path).font(.caption).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                                        .environment(\.layoutDirection, .leftToRight)
                                    Spacer(minLength: 10)
                                    Button(AppLanguage.text("إزالة الاستثناء", "Remove exclusion")) { exclusions.remove(path) }
                                        .accessibilityLabel(AppLanguage.text("إزالة استثناء \(path)", "Remove exclusion for \(path)"))
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Divider()
                Button(AppLanguage.text("استثني ملف أو مجلد", "Exclude file or folder")) {
                    let panel = NSOpenPanel()
                    panel.prompt = AppLanguage.text("اختار", "Choose")
                    panel.canChooseFiles = true; panel.canChooseDirectories = true; panel.allowsMultipleSelection = true
                    if panel.runModal() == .OK { exclusions.add(panel.urls) }
                }
            }
            .padding(24).frame(width: 560, height: 400)
            .glassSheet()
            .environment(\.layoutDirection, AppLanguage.layoutDirection)
        }
    }
}
