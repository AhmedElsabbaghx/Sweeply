// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

enum UninstallSequencingQA {
    static let roots = [FS.home.appendingPathComponent("Applications")]

    static func seed() throws {
        for name in ["First Fixture", "Second Fixture"] {
            let bundle = roots[0].appendingPathComponent(name + ".app/Contents")
            try FS.fm.createDirectory(at: bundle, withIntermediateDirectories: true)
            let info: [String: String] = [
                "CFBundleIdentifier": "app.sweeply.test." + name.prefix(1).lowercased(),
                "CFBundleName": name, "CFBundlePackageType": "APPL",
                "CFBundleShortVersionString": "1"
            ]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: bundle.appendingPathComponent("Info.plist"))
        }
    }

    static func ordinary(_ items: [CleanItem]) -> TrashResult {
        Thread.sleep(forTimeInterval: 10)
        return move(items, denyFirst: true)
    }

    static func retry(_ items: [CleanItem]) async -> TrashResult {
        try? await Task.sleep(for: .seconds(3))
        return await Task.detached { move(items, denyFirst: false) }.value
    }

    private static func move(_ items: [CleanItem], denyFirst: Bool) -> TrashResult {
        let root = FS.home.appendingPathComponent("Fixture Destination")
        return TrashService.moveToTrash(items, trashRoot: root) { source in
            guard source.deletingLastPathComponent().standardizedFileURL.path == roots[0].standardizedFileURL.path else {
                throw POSIXError(.EPERM)
            }
            if denyFirst && source.lastPathComponent == "First Fixture.app" { throw POSIXError(.EACCES) }
            try FS.fm.createDirectory(at: root, withIntermediateDirectories: true)
            let destination = root.appendingPathComponent(source.lastPathComponent)
            try FS.fm.moveItem(at: source, to: destination)
            return destination
        }
    }
}

@main struct UninstallSequencingHost: App {
    @StateObject private var model = AppModel()

    init() { try! UninstallSequencingQA.seed() }

    var body: some Scene {
        WindowGroup("Sweeply Uninstall Sequencing QA") {
            VStack {
                Button("إنهاء التجربة") { NSApp.terminate(nil) }
                ContentView()
                    .environmentObject(model)
                    .environment(\.layoutDirection, .rightToLeft)
                    .onAppear { model.pane = .uninstaller }
            }
            .frame(minWidth: 1150, minHeight: 740)
        }
    }
}
