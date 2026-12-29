// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import Darwin

@main enum SystemServiceQAEntry {
    static func main() {
        if AdminTrash.runWorkerIfRequested() { return }
        guard geteuid() != 0 else { return }
        SystemServiceQA.main()
    }
}
struct SystemServiceQA: App {
    @StateObject private var transfer = UninstallTransfer()
    @State private var history = false
    var body: some Scene {
        WindowGroup("Sweeply — خدمة مدير مصطنعة فقط") {
            VStack(spacing: 0) {
                HStack {
                    Text("تجربة معزولة — مفيش تطبيقات أو خدمات شخصية في القائمة")
                    Spacer()
                    Button(history ? "راجع التطبيق المصطنع" : "سجل التجربة والاسترجاع") { history.toggle() }
                }.font(.caption).padding(10)
                if history { CleanupHistoryView() }
                else { UninstallerView(transfer: transfer) }
            }
            .environment(\.layoutDirection, .rightToLeft)
            .frame(minWidth: 1100, minHeight: 780)
        }.defaultSize(width: 1180,height: 860)
    }
}
