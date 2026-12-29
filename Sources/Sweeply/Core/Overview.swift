// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Combine
import Foundation

/// The light checks Smart Scan adds to the file scan. They read and count, and never act.
@MainActor
final class Overview: ObservableObject {
    struct UnusedApps: Sendable, Equatable { let count: Int; let bytes: Int64 }

    @Published private(set) var protection: [ProtectionCheck] = []
    @Published private(set) var isReadingProtection = false
    /// Enabled startup services whose program is gone from the disk.
    @Published private(set) var brokenStartup: Int?
    @Published private(set) var unusedApps: UnusedApps?
    @Published private(set) var isReading = false

    var protectionIssues: Int? { protection.isEmpty ? nil : protection.filter { $0.state == .attention }.count }

    func readProtection() async {
        guard !isReadingProtection else { return }
        isReadingProtection = true
        protection = await Task.detached(priority: .userInitiated) { ProtectionReader.read() }.value
        isReadingProtection = false
    }

    func readAll() async {
        guard !isReading else { return }
        isReading = true
        defer { isReading = false }
        async let protection: Void = readProtection()
        async let startup = Task.detached(priority: .utility) {
            LoginItemsService.inspect().items.filter { $0.programState == .missing && !$0.disabled }.count
        }.value
        async let apps = Task.detached(priority: .utility) {
            let unused = AppUninstaller.listApps().filter { $0.isUnused() }
            return UnusedApps(count: unused.count, bytes: unused.reduce(0) { $0 + $1.size })
        }.value
        brokenStartup = await startup
        unusedApps = await apps
        await protection
    }
}
