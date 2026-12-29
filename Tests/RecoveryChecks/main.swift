// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

let args = CommandLine.arguments
guard args.count == 3 else { fatalError("Expected mode and owned fixture root") }
let mode = args[1]
let root = URL(fileURLWithPath: args[2]).standardizedFileURL
let fm = FileManager.default
let history = root.appendingPathComponent("journal")
let trash = root.appendingPathComponent("fixture-trash")
let original = root.appendingPathComponent("data/first.txt")
let second = root.appendingPathComponent("data/second.txt")
let marker = root.appendingPathComponent("checkpoint")
let stateURL = root.appendingPathComponent("state.json")

func output(_ value: [String: Any]) throws {
    let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
}
enum FixtureBarrier {
    static func checkpoint(_ label: String) throws -> Never {
        try Data(label.utf8).write(to: marker, options: .atomic)
        // Only the fixture child waits. The parent has a deadline and kills this exact process.
        while true { pause() }
    }
}
func entries(_ journal: OperationJournal) throws -> [[String: Any]] {
    try journal.listing().entries.map { ["id": $0.id.uuidString, "status": $0.status.rawValue,
                                        "canRestore": $0.canRestore, "source": $0.originalURL.path,
                                        "restoreSource": $0.restoreSourceURL?.path ?? "",
                                        "restoreDestination": $0.restoreDestinationURL?.path ?? ""] }
}
func state() throws -> [String: String] {
    try JSONDecoder().decode([String: String].self, from: Data(contentsOf: stateURL))
}
do {
    if mode == "seed-native" {
        // Prepare authentic journal records using the production APIs, but a plain owned
        // .Trash directory under the synthetic home, never FileManager.trashItem or Finder.
        let documents = root.appendingPathComponent("Documents")
        let ownedTrash = root.appendingPathComponent(".Trash")
        for folder in [documents, ownedTrash] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        let journal = OperationJournal(directory: root.appendingPathComponent("Library/Application Support/Sweeply/History"))
        var manifest: [[String: String]] = []
        for name in ["restore-conflict.txt", "changed-trash.txt", "planned-only.txt"] {
            let source = documents.appendingPathComponent(name)
            try Data(("owned native fixture " + name).utf8).write(to: source)
            let id = try journal.plan(CleanItem(url: source, size: 64), batchID: UUID())
            if name != "planned-only.txt" {
                let destination = ownedTrash.appendingPathComponent(name)
                try fm.moveItem(at: source, to: destination)
                try journal.moved(id, destination: destination)
                if name == "changed-trash.txt" { try Data("changed owned Trash fixture".utf8).write(to: destination) }
                else { try Data("keep existing original".utf8).write(to: source) }
            }
            manifest.append(["name": name, "id": id.uuidString, "source": source.path])
        }
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted]).write(to: root.appendingPathComponent("native-fixture-manifest.json"))
        try output(["entries": entries(journal), "syntheticHome": root.path])
        exit(0)
    }
    if mode == "inspect" {
        try output(["entries": entries(OperationJournal(directory: history))])
        exit(0)
    }
    if mode == "restore-existing" {
        let saved = try state()
        guard let raw = saved["id"], let id = UUID(uuidString: raw) else { fatalError("Missing fixture id") }
        let journal = OperationJournal(directory: history)
        do {
            let result = try journal.restoreResult(id, trashRoot: trash)
            try output(["restored": true, "destination": result.destination.path,
                        "warning": result.warning ?? "", "entries": entries(journal)])
        } catch {
            try output(["restored": false, "reason": error.localizedDescription, "entries": entries(journal)])
        }
        exit(0)
    }
    if mode == "confinement-probe" {
        let allowed = root.appendingPathComponent("allowed-canary")
        try Data("owned".utf8).write(to: allowed)
        let outside = root.deletingLastPathComponent().appendingPathComponent("denied-canary-" + root.lastPathComponent)
        var denied = false
        do { try Data("must be denied".utf8).write(to: outside) } catch { denied = true }
        try output(["allowed": fm.fileExists(atPath: allowed.path), "outsideDenied": denied,
                    "outsideExists": fm.fileExists(atPath: outside.path)])
        exit(denied ? 0 : 1)
    }

    try fm.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fm.createDirectory(at: trash, withIntermediateDirectories: true)
    try Data("owned first content".utf8).write(to: original)
    try Data("owned second content".utf8).write(to: second)
    let journal = OperationJournal(directory: history, writeRecord: { data, url in
        let entry = try JSONDecoder().decode(JournalEntry.self, from: data)
        if mode == "restore-after-move", entry.status == .restored { try FixtureBarrier.checkpoint("restore-after-move") }
        try data.write(to: url, options: .atomic)
        if mode == "after-moved-record", entry.status == .moved { try FixtureBarrier.checkpoint("after-moved-record") }
        if mode == "restore-before-move", entry.status == .restoring { try FixtureBarrier.checkpoint("restore-before-move") }
    })
    let items = [CleanItem(url: original, size: 19), CleanItem(url: second, size: 20)]
    var result: TrashResult
    if mode.hasPrefix("restore-") || mode == "normal-conflict" || mode == "unknown-destination" || mode == "permission-refusal" {
        result = TrashService.moveToTrash([items[0]], journal: journal, trashRoot: trash, move: { source in
            if mode == "permission-refusal" { throw CocoaError(.fileWriteNoPermission) }
            let destination = trash.appendingPathComponent(source.lastPathComponent)
            try fm.moveItem(at: source, to: destination)
            return mode == "unknown-destination" ? nil : destination
        })
    } else {
        result = TrashService.moveToTrash(mode == "batch-second-planned" ? items : [items[0]], before: { selected in
            if mode == "before-move" || (mode == "batch-second-planned" && selected.first?.url == second) {
                try! FixtureBarrier.checkpoint(mode)
            }
        }, journal: journal, trashRoot: trash, move: { source in
            let destination = trash.appendingPathComponent(source.lastPathComponent)
            try fm.moveItem(at: source, to: destination)
            if mode == "after-move" { try FixtureBarrier.checkpoint("after-move") }
            return destination
        })
    }
    let listing = try journal.listing()
    // Record ids before restore checkpoints. Move checkpoints are inspected by source path after a kill.
    if let entry = listing.entries.first(where: { $0.originalURL == original }) {
        try JSONEncoder().encode(["id": entry.id.uuidString]).write(to: stateURL, options: .atomic)
        if mode.hasPrefix("restore-") || mode == "normal-conflict" {
            if mode == "normal-conflict" { try Data("keep concurrent original".utf8).write(to: original) }
            let restored = try journal.restoreResult(entry.id, trashRoot: trash)
            try output(["destination": restored.destination.path, "warning": restored.warning ?? "", "entries": entries(journal)])
            exit(0)
        }
    }
    try output(["moved": result.trashed.count, "failed": result.failed.count, "pending": result.needsAdmin.count,
                "warnings": result.warnings, "reasons": result.failed.map(\.reason), "entries": entries(journal)])
} catch {
    fputs("Recovery fixture error: \(error)\n", stderr)
    exit(1)
}
