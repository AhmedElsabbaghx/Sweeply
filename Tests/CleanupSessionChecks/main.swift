// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

@main struct Checks {
    static func main() async throws {
        var count = 0
        var failures = 0
        func check(_ condition: Bool, _ label: String) {
            count += 1
            if !condition { failures += 1; print("FAIL " + label) } else { print("PASS " + label) }
        }
        let fm = FileManager.default
        let root = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build/checks/session-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func file(_ name: String) throws -> CleanItem {
            let url = root.appendingPathComponent(name)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("synthetic content".utf8).write(to: url)
            return CleanItem(url: url, size: 17)
        }
        let journal = OperationJournal(directory: root.appendingPathComponent("History"))
        let trash = root.appendingPathComponent("fixture-trash")
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
        func session(_ id: UUID) throws -> CleanupSessionSummary {
            try CleanupSessionSummary.groups(journal.listing()).first { $0.id == id }!
        }
        let child = try file("parent/child.txt")
        let parent = CleanItem(url: child.url.deletingLastPathComponent(), size: 17)
        let nestedID = UUID()
        try journal.beginSession([parent, child, child], id: nestedID)
        var summary = try session(nestedID)
        check(summary.selectedCount == 2 && summary.count(.skipped) == 1 && summary.count(.unresolved) == 1, "unique selection and parent-covered child counted separately")
        check(summary.needsReview, "unfinished session never claims completion")
        do { try journal.beginSession([child], id: nestedID); check(false, "existing session must not be replaced") }
        catch { check(try session(nestedID).selectedCount == 2, "existing session is preserved") }
        let parentResult = TrashService.moveToTrash([parent, child], journal: journal, trashRoot: trash,
            move: { url in let dest = trash.appendingPathComponent("parent"); try fm.moveItem(at: url, to: dest); return dest }, batchID: nestedID)
        try journal.finishSession(nestedID, result: parentResult)
        summary = try session(nestedID)
        check(summary.count(.moved) == 1 && summary.count(.skipped) == 1 && summary.movedBytes == 17, "nested child does not double count transferred size")

        let a = try file("partial/a.txt"), b = try file("partial/b.txt"), c = try file("partial/c.txt")
        let partialID = UUID(); try journal.beginSession([a,b,c], id: partialID)
        let partial = TrashService.moveToTrash([a,b,c], journal: journal, trashRoot: trash, move: { url in
            if url == b.url { throw POSIXError(.EIO) }
            let dest = url == c.url ? root.appendingPathComponent("unconfirmed-c") : trash.appendingPathComponent("a.txt")
            try fm.moveItem(at: url, to: dest)
            return url == c.url ? nil : dest
        }, batchID: partialID)
        try journal.finishSession(partialID, result: partial)
        summary = try session(partialID)
        check(summary.selectedCount == 3 && summary.count(.moved) == 1 && summary.count(.failed) == 1 && summary.count(.uncertain) == 1, "partial session distinguishes success refusal and uncertainty")
        check(summary.needsReview && summary.movedBytes == 17, "uncertain transfer is not counted as moved bytes")
        check(b.snapshot?.matches(b.url) == true && fm.fileExists(atPath: root.appendingPathComponent("unconfirmed-c").path), "partial failure preserves refused and unconfirmed fixtures")
        check(summary.entries.allSatisfy { $0.batchID == partialID }, "file journals retain the session id")

        let changed = try file("changed.txt"), changedID = UUID()
        try journal.beginSession([changed], id: changedID)
        try Data("edited synthetic content".utf8).write(to: changed.url)
        let rejected = TrashService.moveToTrash([changed], journal: journal, trashRoot: trash, move: { _ in fatalError("changed item must never move") }, batchID: changedID)
        try journal.finishSession(changedID, result: rejected)
        summary = try session(changedID)
        check(summary.count(.failed) == 1 && summary.entries.isEmpty && summary.unjournaledItems.count == 1, "preflight refusal remains visible even without a per-file plan")

        let denied = try file("retry.txt"), retryID = UUID()
        try journal.beginSession([denied], id: retryID)
        let pending = TrashService.moveToTrash([denied], journal: journal, trashRoot: trash, move: { _ in throw POSIXError(.EACCES) }, batchID: retryID)
        try journal.finishSession(retryID, result: pending)
        check(try session(retryID).count(.needsAdministrator) == 1, "permission-pending result is explicit")
        try journal.resumeSession(retryID)
        check(try session(retryID).needsReview, "interrupted administrator retry remains an unfinished session")
        let retried = await TrashService.moveToTrashWithFinder(pending.needsAdmin, journal: journal, trashRoot: trash, recycle: { url in
            let destination = trash.appendingPathComponent("retry.txt")
            do { try fm.moveItem(at: url, to: destination); return .init(destination: destination, error: nil) }
            catch { return .init(destination: nil, error: error.localizedDescription) }
        }, batchID: retryID)
        try journal.finishSession(retryID, result: pending.completingAdministratorRetry(with: retried))
        summary = try session(retryID)
        check(summary.selectedCount == 1 && summary.count(.moved) == 1 && summary.count(.failed) == 0 && summary.entries.count == 2, "retry stays in one session and does not double count the old refusal")
        let movedEntry = summary.entries.first { $0.status == .moved }!
        _ = try journal.restore(movedEntry.id, trashRoot: trash)
        summary = try session(retryID)
        check(summary.count(.moved) == 1 && summary.restoredCount == 1, "restore updates current history without erasing the original transferred count")
        check(try Data(contentsOf: denied.url) == Data("synthetic content".utf8), "same fixture content restored")

        let decline = try file("decline.txt"), declineID = UUID()
        try journal.beginSession([decline], id: declineID)
        var permission = TrashResult(); permission.needsAdmin = [decline]
        try journal.finishSession(declineID, result: permission)
        try journal.declineSessionAdministrator(declineID)
        check(try session(declineID).count(.skipped) == 1 && session(declineID).count(.needsAdministrator) == 0, "declined administrator request is recorded as skipped")
        check(decline.snapshot?.matches(decline.url) == true, "decline never moves the file")

        let cut = try file("interrupted.txt"), cutID = UUID()
        try journal.beginSession([cut], id: cutID)
        _ = TrashService.moveToTrash([cut], journal: journal, trashRoot: trash, move: { url in
            let destination = trash.appendingPathComponent("interrupted.txt"); try fm.moveItem(at: url, to: destination); return destination
        }, batchID: cutID)
        summary = try CleanupSessionSummary.groups(OperationJournal(directory: journal.directory).listing()).first { $0.id == cutID }!
        check(summary.count(.moved) == 1 && summary.needsReview, "restart preserves confirmed file result but keeps missing session completion uncertain")

        let legacy = try file("legacy.txt"), legacyID = UUID()
        _ = try journal.plan(legacy, batchID: legacyID)
        summary = try session(legacyID)
        check(summary.record == nil && summary.selectedCount == nil && summary.count(.uncertain) == 1, "legacy session does not invent selection skipped or completed outcomes")
        let corrupt = journal.directory.appendingPathComponent("Sessions/" + UUID().uuidString + ".json")
        try Data("broken".utf8).write(to: corrupt)
        check(try journal.listing().unreadableCount == 1 && Data(contentsOf: corrupt) == Data("broken".utf8), "corrupt summary is reported and retained")

        let failingJournal = OperationJournal(directory: root.appendingPathComponent("no-write"), writeRecord: { _,_ in throw POSIXError(.EIO) })
        do { try failingJournal.beginSession([decline], id: UUID()); check(false, "session start write failure is surfaced") }
        catch { check(decline.snapshot?.matches(decline.url) == true, "session start write failure leaves the selected file untouched") }
        var stopRecord = movedEntry
        stopRecord.status = .serviceStopped; stopRecord.serviceAction = true
        let stopSummary = CleanupSessionSummary.groups(.init(entries: [stopRecord], unreadableCount: 0)).first!
        check(stopSummary.serviceStoppedCount == 1 && stopSummary.items.isEmpty && stopSummary.count(.moved) == 0,
              "service-stop checkpoints are not counted as transferred files")
        let late = try file("late-final-write.txt"), lateID = UUID()
        try journal.beginSession([late], id: lateID)
        let movedLate = TrashService.moveToTrash([late], journal: journal, trashRoot: trash, move: { url in
            let destination = trash.appendingPathComponent("late-final-write.txt"); try fm.moveItem(at: url, to: destination); return destination
        }, batchID: lateID)
        let refusesFinalSummary = OperationJournal(directory: journal.directory, writeRecord: { _,_ in throw POSIXError(.EIO) })
        do { try refusesFinalSummary.finishSession(lateID, result: movedLate); check(false, "final summary write failure must be surfaced") }
        catch {
            let preserved = try session(lateID)
            check(preserved.needsReview && preserved.count(.moved) == 1 && preserved.record?.finished == false,
                  "failed final summary write preserves durable confirmed move and unfinished session")
        }
        check(Set(try CleanupSessionSummary.groups(journal.listing()).map(\.id)).contains(partialID),
              "corrupt unrelated summaries do not hide readable operation groups")
        var state = stat(); check(lstat(denied.url.path, &state) == 0 && state.st_uid == getuid(), "fixtures retain user ownership without chmod or root services")
        print("\(count) checks, \(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }
}
