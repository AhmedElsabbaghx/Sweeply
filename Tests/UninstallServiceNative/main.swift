// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

@main struct UninstallServicesNativeQA: App {
    @StateObject private var transfer = UninstallTransfer()
    var body: some Scene {
        WindowGroup("Sweeply — مراجعة إزالة مصطنعة") {
            UninstallerView(transfer: transfer)
                .environment(\.layoutDirection, .rightToLeft)
                .frame(minWidth: 1050, minHeight: 720)
        }.defaultSize(width: 1150, height: 820)
    }
}
