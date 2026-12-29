// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Darwin

if AdminTrash.runWorkerIfRequested() { exit(0) }
let fm = FileManager.default
let executable = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let buildDirectory = Bundle.main.bundleURL.pathExtension == "app"
    ? Bundle.main.bundleURL.deletingLastPathComponent()
    : executable.deletingLastPathComponent().deletingLastPathComponent()
let root = buildDirectory.appendingPathComponent("admin-native")
let sourcePath = (try? String(contentsOf: root.appendingPathComponent("source-path"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
let source = sourcePath.map { URL(fileURLWithPath:$0) } ?? root.appendingPathComponent("Vendor/Sweeply Synthetic " + "2026.app")
let journal = OperationJournal(directory: root.appendingPathComponent("history"))
let mode = CommandLine.arguments.dropFirst().first ?? ((try? String(contentsOf: root.appendingPathComponent("next-mode"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "inspect")
func record(_ value: [String: Any]) {
    let data = try! JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
    try! data.write(to: root.appendingPathComponent(mode + ".json"), options: .atomic)
    print(String(data: data, encoding: .utf8)!)
}
if mode == "prepare" {
    guard !fm.fileExists(atPath: root.path) else { fatalError("fixture already exists; inspect rather than overwrite") }
    try fm.createDirectory(at: source.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    let plist: [String: Any] = ["CFBundleIdentifier":"org.sweeply.synthetic.admintrial", "CFBundleName":"Sweeply Synthetic", "CFBundlePackageType":"APPL"]
    try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: source.appendingPathComponent("Contents/Info.plist"))
    try Data("synthetic application payload; never user data".utf8).write(to: source.appendingPathComponent("Contents/fixture.txt"))
    record(["source":source.path,"uid":getuid(),"prepared":true])
    exit(0)
}
if mode == "inspect" {
    var s = stat(); let found = lstat(source.path, &s) == 0
    record(["exists":found,"uid":s.st_uid,"parent":source.deletingLastPathComponent().path,
            "entries":(try? journal.listing().entries.map { ["status":$0.status.rawValue,"original":$0.originalURL.path,"trash":$0.trashURL?.path ?? ""] }) ?? []])
    exit(0)
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
Task { @MainActor in
    app.activate(ignoringOtherApps: true)
    let intro = NSAlert()
    intro.messageText = "Sweeply Admin QA: " + mode
    intro.informativeText = "Synthetic fixture only. For CANCEL: cancel the following macOS password dialog. No real applications are touched."
    intro.addButton(withTitle: "Start trial")
    intro.addButton(withTitle: "Stop")
    guard intro.runModal() == .alertFirstButtonReturn else { app.terminate(nil); return }
    do {
        if mode == "restore" {
            guard let entry = try journal.listing().entries.first(where: \.canRestore) else { fatalError("no confirmed restore entry") }
            var normalDenied = false
            do { _ = try journal.restoreResult(entry.id) }
            catch {
                guard TrashService.isPermissionError(error as NSError) else { throw error }
                normalDenied = true
            }
            guard normalDenied else { throw JournalError(text: "Normal restore unexpectedly succeeded; inspect instead of retrying.") }
            let result = try journal.restoreAsAdministrator(entry.id)
            record(["restored":result.destination.path,"warning":result.warning ?? "","normalPermissionDenied":normalDenied,"entryStatus":try journal.listing().entries.first(where:{$0.id==entry.id})!.status.rawValue])
        } else {
            let item = CleanItem(url: source, size: 44)
            if mode == "changed" {
                var changed = false
                let result = await TrashService.moveToTrashAsAdministrator([item], journal:journal, authorize: { request in
                    do {
                        try Data("changed before auth".utf8).write(to:source.appendingPathComponent("added.txt"))
                        changed = true
                    } catch { return .init(destination:nil,error:error.localizedDescription, definitelyRefused:true) }
                    return AdminTrash.authenticate(request)
                })
                record(["changedAfterPlan":changed,"trashed":result.trashed.map(\.path),"failed":result.failed.map{$0.reason},"uncertain":result.uncertain.map{$0.reason},"sourceExists":fm.fileExists(atPath:source.path),"lastEntryStatus":try journal.listing().entries.first!.status.rawValue])
            } else {
                let result = await TrashService.moveToTrashAsAdministrator([item], journal:journal)
                record(["trashed":result.trashed.map(\.path),"failed":result.failed.map { $0.reason },"uncertain":result.uncertain.map { $0.reason },
                        "warnings":result.warnings,"entries":try journal.listing().entries.map { ["status":$0.status.rawValue,"trash":$0.trashURL?.path ?? ""] }])
            }
        }
    } catch { record(["error":error.localizedDescription]) }
    let done = NSAlert()
    done.messageText = "Trial finished: " + mode
    done.informativeText = (try? String(contentsOf: root.appendingPathComponent(mode + ".json"), encoding: .utf8)) ?? "Inspect evidence."
    done.addButton(withTitle: "Close")
    done.runModal()
    app.terminate(nil)
}
app.run()
