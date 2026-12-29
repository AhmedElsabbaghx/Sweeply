// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
var checks = 0, failures = 0
func expect(_ condition: Bool, _ name: String) { checks += 1; print(condition ? "PASS" : "FAIL", name); if !condition { failures += 1 } }
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".trash-confirmation-" + UUID().uuidString)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
let bytes = Data("owned fixture".utf8)
@MainActor
func trial(_ name: String, finder: Bool = false, expected: String,
           action: @escaping (URL, URL, URL) throws -> TrashService.FinderReply) async throws {
    let base = root.appendingPathComponent(name), source = base.appendingPathComponent("source.txt"), trash = base.appendingPathComponent("fixture-trash")
    try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
    try bytes.write(to: source)
    let item = CleanItem(url: source, size: Int64(bytes.count))
    let journal = OperationJournal(directory: base.appendingPathComponent("journal"))
    var callbackError: Error?
    let result: TrashResult
    if finder {
        result = await TrashService.moveToTrashWithFinder([item], journal: journal, trashRoot: trash, recycle: { _ in
            do { return try action(source, trash, base) }
            catch { callbackError = error; return .init(destination: nil, error: "fixture callback error") }
        })
    } else {
        result = TrashService.moveToTrash([item], journal: journal, trashRoot: trash, move: { _ in
            let reply = try action(source, trash, base)
            if let error = reply.error { throw JournalError(text: error) }
            return reply.destination
        })
    }
    if let callbackError { throw callbackError }
    let entry = try journal.listing().entries.first!
    expect(result.trashed.count == (expected == "moved" ? 1 : 0), name + " truthful confirmed count")
    expect(result.freed == (expected == "moved" ? Int64(bytes.count) : 0), name + " no invented reclaimed bytes")
    expect(entry.status.rawValue == expected, name + " durable certainty")
    expect(entry.canRestore == (expected == "moved"), name + " restore only for verified identity")
    if expected == "moved" {
        let canary = Data("concurrent replacement".utf8)
        try canary.write(to: source)
        let restored = try journal.restore(entry.id, trashRoot: trash)
        expect(try Data(contentsOf: source) == canary && Data(contentsOf: restored) == bytes && restored != source, name + " restore preserves same-name conflict")
    } else if expected == "failed" {
        expect(result.failed.count == 1 && result.uncertain.isEmpty, name + " definite refusal")
    } else {
        expect(result.uncertain.count == 1 && result.failed.isEmpty && result.needsAdmin.isEmpty, name + " uncertainty forbids blind retry")
    }
}
for finder in [false, true] {
    let prefix = finder ? "finder-" : "ordinary-"
    try await trial(prefix + "unchanged-empty-reply", finder: finder, expected: "failed") { _,_,_ in .init(destination:nil,error:nil) }
    try await trial(prefix + "unchanged-error", finder: finder, expected: "failed") { _,_,_ in .init(destination:nil,error:"denied") }
    try await trial(prefix + "moved-no-destination", finder: finder, expected: "planned") { source,_,base in
        try FileManager.default.moveItem(at:source,to:base.appendingPathComponent("stash"));return .init(destination:nil,error:nil)
    }
    try await trial(prefix + "moved-error", finder: finder, expected: "planned") { source,_,base in
        try FileManager.default.moveItem(at:source,to:base.appendingPathComponent("stash"));return .init(destination:nil,error:"reply failed")
    }
    try await trial(prefix + "changed-source", finder: finder, expected: "planned") { source,_,_ in
        try Data("changed".utf8).write(to:source);return .init(destination:nil,error:"reply failed")
    }
    try await trial(prefix + "outside-root", finder: finder, expected: "planned") { source,_,base in
        let dst=base.appendingPathComponent("stash");try FileManager.default.moveItem(at:source,to:dst);return .init(destination:dst,error:nil)
    }
    try await trial(prefix + "missing-destination", finder: finder, expected: "planned") { source,trash,base in
        try FileManager.default.moveItem(at:source,to:base.appendingPathComponent("stash"));return .init(destination:trash.appendingPathComponent("missing"),error:nil)
    }
    try await trial(prefix + "unrelated-destination", finder: finder, expected: "planned") { source,trash,base in
        try FileManager.default.moveItem(at:source,to:base.appendingPathComponent("stash"));let dst=trash.appendingPathComponent("unrelated");try bytes.write(to:dst);return .init(destination:dst,error:nil)
    }
    try await trial(prefix + "source-replaced-after-move", finder: finder, expected: "planned") { source,trash,_ in
        let dst=trash.appendingPathComponent("moved");try FileManager.default.moveItem(at:source,to:dst);try Data("replacement".utf8).write(to:source);return .init(destination:dst,error:nil)
    }
    try await trial(prefix + "root-itself", finder: finder, expected: "planned") { source,trash,base in
        try FileManager.default.moveItem(at:source,to:base.appendingPathComponent("stash"));return .init(destination:trash,error:nil)
    }
    try await trial(prefix + "symlink-escape", finder: finder, expected: "planned") { source,trash,base in
        let dst=base.appendingPathComponent("stash");try FileManager.default.moveItem(at:source,to:dst);let alias=trash.appendingPathComponent("alias");try FileManager.default.createSymbolicLink(at:alias,withDestinationURL:dst);return .init(destination:alias,error:nil)
    }
    try await trial(prefix + "valid-move", finder: finder, expected: "moved") { source,trash,_ in
        let dst=trash.appendingPathComponent("source (2).txt");let canary=trash.appendingPathComponent("source.txt");try Data("keep existing".utf8).write(to:canary)
        try FileManager.default.moveItem(at:source,to:dst);expect(try String(contentsOf:canary,encoding:.utf8)=="keep existing",prefix + " move keeps existing Trash name")
        return .init(destination:dst,error:nil)
    }
}
// Finder can provide a verifiable mapping despite an error forming its response.
try await trial("finder-verified-despite-error",finder:true,expected:"moved") { source,trash,_ in
    let dst=trash.appendingPathComponent("moved");try FileManager.default.moveItem(at:source,to:dst);return .init(destination:dst,error:"response formatting error")
}
let base=root.appendingPathComponent("journal-race");try FileManager.default.createDirectory(at:base,withIntermediateDirectories:true)
let original=base.appendingPathComponent("source");try bytes.write(to:original)
let journal=OperationJournal(directory:base.appendingPathComponent("history"));let item=CleanItem(url:original,size:13);let id=try journal.plan(item,batchID:UUID())
let stash=base.appendingPathComponent("stash");try FileManager.default.moveItem(at:original,to:stash)
let impostor=base.appendingPathComponent("impostor");try bytes.write(to:impostor)
var refused=false;do { try journal.moved(id,destination:impostor) } catch { refused=true }
expect(refused,"Journal refuses unrelated destination even after a prior caller check")
expect(try journal.listing().entries.first?.status == .planned && journal.listing().entries.first?.canRestore == false,"Journal race retains durable checkpoint without restore")
// Permission retries are offered only for a definitely unchanged source.
let protectedSource=base.appendingPathComponent("permission");try bytes.write(to:protectedSource)
let result=TrashService.moveToTrash([CleanItem(url:protectedSource,size:13)],journal:journal,move:{ _ in throw CocoaError(.fileWriteNoPermission) })
expect(result.needsAdmin.count == 1 && result.trashed.isEmpty && result.uncertain.isEmpty,"Unchanged permission refusal remains eligible for explicit retry")
// Restore replies are also uncertain if the mover acted before returning an error.
for mode in ["throw-after-move", "no-op-success", "changed-source", "definite-refusal", "verified-success"] {
    let dir = root.appendingPathComponent("restore-" + mode)
    let trash = dir.appendingPathComponent(".Trash")
    try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
    let source = dir.appendingPathComponent("source")
    let stashed = trash.appendingPathComponent("source")
    try bytes.write(to: source)
    let history = OperationJournal(directory: dir.appendingPathComponent("history"))
    let id = try history.plan(CleanItem(url: source, size: Int64(bytes.count)), batchID: UUID())
    try FileManager.default.moveItem(at: source, to: stashed)
    try history.moved(id, destination: stashed)
    var reportedSuccess = false
    do {
        _ = try history.restoreResult(id, trashRoot: trash, move: { from, to in
            if mode == "definite-refusal" { throw CocoaError(.fileWriteNoPermission) }
            if mode == "changed-source" {
                try Data("changed fixture".utf8).write(to: from)
                throw CocoaError(.fileWriteUnknown)
            }
            if mode != "no-op-success" { try FileManager.default.moveItem(at: from, to: to) }
            if mode == "throw-after-move" { throw CocoaError(.fileWriteUnknown) }
        })
        reportedSuccess = true
    } catch {}
    let saved = try OperationJournal(directory: history.directory).listing().entries.first!
    expect(reportedSuccess == (mode == "verified-success"), mode + " restore reports only verified success")
    expect(saved.status == (mode == "verified-success" ? .restored : mode == "definite-refusal" ? .moved : .restoring),
           mode + " restore persists truthful retry state")
    expect(saved.restoreSourceURL?.path == stashed.path && saved.restoreDestinationURL?.path == source.path,
           mode + " restore records both paths before transfer")
    if saved.status == .restoring {
        var retried = false
        do { _ = try history.restoreResult(id, trashRoot: trash, move: { _, _ in retried = true }) } catch {}
        expect(!retried && !saved.canRestore, mode + " uncertain restore cannot be retried")
    }
}
try FileManager.default.removeItem(at: root)
print("\(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
