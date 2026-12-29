// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

actor Calls {
    var count = 0
    func add() { count += 1 }
    func value() -> Int { count }
}

@main struct Checks {
    static func main() async throws {
        var total = 0, failures = 0
        func check(_ ok: Bool, _ label: String) { total += 1; if !ok { failures += 1; print("FAIL " + label) } else { print("PASS " + label) } }
        let fm = FileManager.default
        let root = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build/checks/session-restore-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let oldHome = AdminTrash.workerHome, oldPolicy = AdminTrash.workerExclusions
        AdminTrash.workerHome = root; AdminTrash.workerExclusions = .init(urls: [])
        defer { AdminTrash.workerHome = oldHome; AdminTrash.workerExclusions = oldPolicy; try? fm.removeItem(at: root) }
        let journal = OperationJournal(directory: root.appendingPathComponent("history"))
        let trash = root.appendingPathComponent(".Trash")
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
        func entries(_ batch: UUID) throws -> [JournalEntry] { try journal.listing().entries.filter { $0.batchID == batch } }
        func plan(_ batch: UUID) throws -> SessionRestorePlan { .make(batchID: batch, listing: try journal.listing()) }
        func batch(_ names: [String], unfinished: Bool = false) throws -> UUID {
            let id = UUID(), folder = root.appendingPathComponent("Library/Caches/" + id.uuidString)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            var items: [CleanItem] = []
            for name in names {
                let url = folder.appendingPathComponent(name)
                try Data(("fixture-" + name).utf8).write(to: url)
                items.append(.init(url: url, size: Int64(name.utf8.count + 8)))
            }
            if unfinished { try journal.beginSession(items, id: id) }
            for item in items {
                let entry = try journal.plan(item, batchID: id)
                let destination = trash.appendingPathComponent(UUID().uuidString + "-" + item.name)
                try fm.moveItem(at: item.url, to: destination)
                try journal.moved(entry, destination: destination)
            }
            return id
        }
        func run(_ p: SessionRestorePlan, store: OperationJournal? = nil) async -> SessionRestoreReport {
            let j = store ?? journal
            return await SessionRestoreExecutor.run(p, restore: { try j.restoreReviewed($0, trashRoot: trash) })
        }
        let normal = try batch(["a.txt", "b.txt"]), reviewed = try plan(normal)
        check(reviewed.targets.count == 2 && reviewed.omitted.isEmpty, "legacy checkpoints can be reviewed without trusting missing summary fields")
        let conflictTarget = reviewed.targets[0]
        try Data("keep existing".utf8).write(to: conflictTarget.url)
        let success = await run(reviewed)
        check(success.restoredCount == 2 && success.failedCount == 0, "whole session restores two independent fixtures")
        check(try Data(contentsOf: conflictTarget.url) == Data("keep existing".utf8), "existing original is never overwritten")
        check(success.outcomes.contains { $0.url == conflictTarget.url && $0.destination != conflictTarget.url }, "conflict returns an alternate destination")
        check(try entries(normal).allSatisfy { $0.status == .restored }, "each completed restore is durable in its own journal")
        check(try plan(normal).targets.isEmpty && plan(normal).omitted.count == 2, "restored items are not offered for a second attempt")

        let changedID = try batch(["changed.txt"]), changedPlan = try plan(changedID)
        let changedTarget = changedPlan.targets[0]
        try Data("changed since review".utf8).write(to: changedTarget.entry.trashURL!)
        let changed = await run(changedPlan)
        check(changed.restoredCount == 0 && changed.failedCount == 1 && fm.fileExists(atPath: changedTarget.entry.trashURL!.path), "source change after review refuses the actual move")
        check(try plan(changedID).targets.isEmpty, "changed Trash identity is excluded from a new plan")

        let retargetID = try batch(["reviewed.txt", "other.txt"]), retargetPlan = try plan(retargetID)
        let expected = retargetPlan.targets[0], other = retargetPlan.targets[1]
        let entryFile = journal.directory.appendingPathComponent(expected.id.uuidString + ".json")
        var raw = try JSONSerialization.jsonObject(with: Data(contentsOf: entryFile)) as! [String: Any]
        let otherFile = journal.directory.appendingPathComponent(other.id.uuidString + ".json")
        let otherRaw = try JSONSerialization.jsonObject(with: Data(contentsOf: otherFile)) as! [String: Any]
        for key in ["originalURL", "originalSnapshot", "trashURL", "trashSnapshot"] { raw[key] = otherRaw[key] }
        try JSONSerialization.data(withJSONObject: raw).write(to: entryFile)
        let retargeted = await run(.init(batchID: retargetID, targets: [expected], omitted: [], unreadableRecords: 0))
        check(retargeted.failedCount == 1 && retargeted.restoredCount == 0, "a journal retargeted after review cannot authorize another file")
        check(expected.entry.trashSnapshot!.matchesTrashItem(expected.entry.trashURL!) && other.entry.trashSnapshot!.matchesTrashItem(other.entry.trashURL!), "both reviewed and retargeted fixtures remain in fixture Trash")

        let excludedID = try batch(["excluded.txt"]), excludedPlan = try plan(excludedID)
        AdminTrash.workerExclusions = .init(urls: [excludedPlan.targets[0].url])
        let excluded = await run(excludedPlan)
        AdminTrash.workerExclusions = .init(urls: [])
        check(excluded.failedCount == 1 && excluded.restoredCount == 0, "new exclusion is rechecked at execution")

        let cancelledID = try batch(["one.txt", "two.txt", "three.txt"]), cancelPlan = try plan(cancelledID)
        let calls = Calls()
        let cancelled = await SessionRestoreExecutor.run(cancelPlan, restore: { target in
            await calls.add(); return try journal.restoreReviewed(target, trashRoot: trash)
        }, shouldCancel: { await calls.value() > 0 })
        check(cancelled.restoredCount == 1 && cancelled.cancelledCount == 2, "cancel stops starting subsequent files after completing the current one")
        check(await calls.value() == 1, "cancelled entries never invoke a mover")
        let never = Calls()
        let preCancelled = await SessionRestoreExecutor.run(try plan(cancelledID), restore: { target in
            await never.add(); return try journal.restoreReviewed(target, trashRoot: trash)
        }, shouldCancel: { true })
        check(await never.value() == 0 && preCancelled.cancelledCount == 2, "cancel before execution leaves every remaining source untouched")

        let unknownID = try batch(["unknown.txt"]), unknownPlan = try plan(unknownID)
        let unknown = await SessionRestoreExecutor.run(unknownPlan, restore: { target in
            try journal.restoreReviewed(target, trashRoot: trash, move: { source, destination in
                try FileManager.default.moveItem(at: source, to: destination); throw POSIXError(.EIO)
            })
        })
        check(unknown.uncertainCount == 1 && unknown.restoredCount == 0, "move then error stays uncertain rather than a confirmed refusal")
        check(try entries(unknownID)[0].status == .restoring && plan(unknownID).targets.isEmpty, "uncertain checkpoint persists and blocks blind batch retry")

        let permissionID = try batch(["permission.txt"]), permissionPlan = try plan(permissionID)
        let permission = await SessionRestoreExecutor.run(permissionPlan, restore: { target in
            try journal.restoreReviewed(target, trashRoot: trash, move: { _,_ in throw POSIXError(.EACCES) })
        })
        check(permission.individualCount == 1 && permission.restoredCount == 0, "permission refusal requests individual review without automatic authorization")
        check(try entries(permissionID)[0].status == .moved, "definite permission refusal preserves source and existing individual retry route")

        let writeID = try batch(["final-write.txt"]), writePlan = try plan(writeID)
        let failsFinal = OperationJournal(directory: journal.directory, writeRecord: { data, url in
            if (try? JSONDecoder().decode(JournalEntry.self, from: data).status) == .restored { throw POSIXError(.EIO) }
            try data.write(to: url, options: .atomic)
        })
        let finalWrite = await run(writePlan, store: failsFinal)
        check(finalWrite.restoredCount == 1 && finalWrite.outcomes[0].message.contains("تحديث سجل"), "post-move journal error preserves real success and its warning")
        check(try plan(writeID).targets.isEmpty, "failed final journal checkpoint cannot be retried automatically")

        let unfinishedID = try batch(["unfinished.txt"], unfinished: true)
        check(try plan(unfinishedID).targets.isEmpty && plan(unfinishedID).omitted.count == 1, "unfinished transfer session must be reviewed individually first")
        let missingID = try batch(["missing.txt"]), missingEntry = try entries(missingID)[0]
        try fm.moveItem(at: missingEntry.trashURL!, to: root.appendingPathComponent("externally-moved"))
        check(try plan(missingID).targets.isEmpty, "missing recorded location is not silently searched or guessed")

        let depID = UUID(), parent = root.appendingPathComponent("Library/Caches/parent-" + depID.uuidString)
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let child = parent.appendingPathComponent("child.txt"); try Data("child".utf8).write(to: child)
        let childItem = CleanItem(url: child, size: 5)
        let childEntry = try journal.plan(childItem, batchID: depID)
        let childTrash = trash.appendingPathComponent("child-" + depID.uuidString)
        try fm.moveItem(at: child, to: childTrash); try journal.moved(childEntry, destination: childTrash)
        let parentEntry = try journal.plan(CleanItem(url: parent, size: 0), batchID: depID)
        let parentTrash = trash.appendingPathComponent("parent-" + depID.uuidString)
        try fm.moveItem(at: parent, to: parentTrash); try journal.moved(parentEntry, destination: parentTrash)
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        try Data("keep parent".utf8).write(to: parent.appendingPathComponent("keep.txt"))
        let depPlan = try plan(depID), dependent = await run(depPlan)
        check(depPlan.targets.first?.id == parentEntry, "parent directories are processed before descendants")
        check(dependent.restoredCount == 1 && dependent.dependentCount == 1, "child is not mixed into a conflicting original parent")
        check(try Data(contentsOf: parent.appendingPathComponent("keep.txt")) == Data("keep parent".utf8) && fm.fileExists(atPath: childTrash.path), "conflicting parent and deferred child are both preserved")
        check(try plan(depID).targets.isEmpty, "child below alternate restored parent remains excluded from a fresh batch plan")

        var protected = try entries(permissionID)[0]
        let snapshot = protected.trashSnapshot!
        let service = UninstallService(plist: URL(fileURLWithPath: "/Library/LaunchDaemons/test.sweeply.synthetic.plist"), snapshot: snapshot,
            label: "test.sweeply.synthetic", program: root.appendingPathComponent("Synthetic.app/helper"), programSnapshot: snapshot,
            scope: .system, evidence: "metadata-only fixture", refusal: nil)
        protected.originalUninstallProof = .init(ownerURL: root.appendingPathComponent("Synthetic.app"), ownerBundleID: "test.sweeply.synthetic",
            ownerSnapshot: snapshot, infoSnapshot: snapshot, applicationRoots: [root], library: root, place: "LaunchDaemons", match: .service,
            services: [service])
        let protectedPlan = SessionRestorePlan.make(batchID: permissionID, listing: .init(entries: [protected], unreadableCount: 0))
        check(protectedPlan.targets.isEmpty && protectedPlan.omitted.count == 1, "protected service requires the existing individual restore flow")
        let badTarget = SessionRestoreTarget(entry: protected)
        check(!badTarget.matches(protected), "bulk reviewed-record gate cannot accept a protected service even if metadata matches")
        var serviceStop = protected; serviceStop.serviceAction = true; serviceStop.status = .serviceStopped
        check(SessionRestorePlan.make(batchID: permissionID, listing: .init(entries: [serviceStop], unreadableCount: 0)).targets.isEmpty, "service-stop event never becomes a file restore or service restart")
        let unreadablePlan = SessionRestorePlan.make(batchID: normal, listing: .init(entries: [], unreadableCount: 1))
        check(unreadablePlan.unreadableRecords == 1 && unreadablePlan.targets.isEmpty, "unreadable records cannot create restore authority")
        print("\(total) checks, \(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }
}
