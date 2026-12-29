// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import CryptoKit

// Developer-only host. Production model, scan coordinator, scanner and JunkView
// are unchanged; build script redirects FS.home in a disposable source copy.
@MainActor enum FreshScanQA {
    static let root = FS.home
    static let output = root.deletingLastPathComponent().appendingPathComponent("evidence.json")
    static let files = ["Library/Caches/Synthetic Cache/payload.bin", "Library/Logs/Synthetic Log.log", "Downloads/Synthetic Installer.dmg"]
    static var events: [[String: Any]] = []
    static func prepare() {
        for (i, path) in files.enumerated() {
            let url = root.appendingPathComponent(path)
            try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try! Data(repeating: UInt8(i + 1), count: 4096 * (i + 1)).write(to: url)
        }
    }
    static func record(_ action: String, model: AppModel) {
        let hashes = files.map { path -> String in
            guard let data = try? Data(contentsOf: root.appendingPathComponent(path)) else { return "MISSING" }
            return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        events.append(["action": action, "restored": model.junkScan.isRestored,
                       "running": model.junkScan.isRunning, "scopeChanged": model.junkScan.scopeChanged,
                       "outcome": model.junkScan.report.map { String(describing: $0.outcome) } ?? "none",
                       "items": model.junkCount, "selected": model.junkSelected.count,
                       "selectedRecommended": model.recommendedJunkIDs.intersection(model.junkSelected).count,
                       "bulkComplete": model.allRecommendedJunkSelected,
                       "selectedInstallers": model.selectedJunk.filter { $0.url.pathExtension == "dmg" }.count,
                       "fileHashes": hashes,
                       "journalFiles": (try? FileManager.default.contentsOfDirectory(atPath: OperationJournal.shared.directory.path).count) ?? 0])
        try! JSONSerialization.data(withJSONObject: events, options: [.prettyPrinted, .sortedKeys]).write(to: output, options: .atomic)
    }
}

@main struct FreshScanNativeQA: App {
    @StateObject private var model: AppModel
    @State private var ready = false
    @State private var dashboard = false
    init() {
        UserDefaults.standard.set([], forKey: ExclusionPolicy.defaultsKey)
        FreshScanQA.prepare()
        _model = StateObject(wrappedValue: AppModel())
    }
    var body: some Scene {
        WindowGroup("Sweeply — synthetic scan journey") {
            VStack(spacing: 0) {
                HStack {
                    Text("اختبار مصطنع فقط — التطبيق الأساسي منفصل")
                    Button(dashboard ? "اعرض الملفات" : "اعرض النظرة العامة") { dashboard.toggle() }
                    Button("سجّل الحالة") { FreshScanQA.record("manual-checkpoint", model: model) }
                    Button("غيّر نطاق التجربة") {
                        ScanExclusions.shared.add([FreshScanQA.root.appendingPathComponent("Library/Logs")])
                        FreshScanQA.record("scope-changed", model: model)
                    }
                    Button("جرّب إلغاء فحص") {
                        Task {
                            let run = Task { await model.scanJunk() }
                            for _ in 0..<1000 {
                                if model.junkScan.isRunning { break }
                                await Task.yield()
                            }
                            let accepted = model.junkScan.isRunning
                            model.junkScan.cancel()
                            await run.value
                            FreshScanQA.record(accepted ? "cancel-finished" : "cancel-missed-fast-run", model: model)
                        }
                    }
                    Button("إنهاء التجربة") { NSApp.terminate(nil) }
                }.font(.caption).padding(8)
                if ready {
                    Group {
                        if dashboard { SmartScanView() } else { JunkView() }
                    }.environmentObject(model)
                }
                else { Text("بنجهّز نتيجة محفوظة من ملفات التجربة…") }
            }
            .environment(\.layoutDirection, .rightToLeft)
            .frame(minWidth: 1050, minHeight: 720)
            .onChange(of: model.junkSelected) { _, _ in FreshScanQA.record("selection-change", model: model) }
            .onChange(of: model.junkScan.isRunning) { _, _ in FreshScanQA.record("run-change", model: model) }
            .task {
                guard !ready else { return }
                // Drain the model's original startup restore, then load an actual
                // scanner-produced cached report through the real cache API.
                try? await Task.sleep(for: .milliseconds(200))
                model.junkScan.reset()
                let context = ScanContext()
                let report = ScanReport(value: JunkScanner.scan(context: context), context: context)
                try! await ScanCache.shared.save(report, key: .junk, configuration: "junk-v2", exclusions: .current)
                let saved = try! await ScanCache.shared.load([CleanGroup].self, key: .junk, configuration: "junk-v2", exclusions: .current)!
                model.junkScan.restore(saved)
                model.junkGroups = saved.value; model.junkScanned = true; model.junkSelected = []
                ready = true
                FreshScanQA.record("ready-restored", model: model)
            }
        }
    }
}
