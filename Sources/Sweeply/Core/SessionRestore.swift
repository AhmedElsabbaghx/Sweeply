// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// A reviewed journal checkpoint, never authority supplied by a session summary.
struct SessionRestoreTarget: Identifiable, Sendable {
    let entry: JournalEntry
    var id: UUID { entry.id }
    var url: URL { entry.originalURL }

    func matches(_ current: JournalEntry) -> Bool {
        current.id == entry.id && current.batchID == entry.batchID && current.status == .moved
            && !current.isServiceAction && !current.isSystemServiceMove
            && current.originalURL == entry.originalURL && current.originalSnapshot == entry.originalSnapshot
            && current.trashURL == entry.trashURL && current.trashSnapshot == entry.trashSnapshot
            && current.originalUninstallProof == entry.originalUninstallProof
            && current.serviceContentDigest == entry.serviceContentDigest
            && current.serviceRecoveryURL == entry.serviceRecoveryURL
    }
}

struct SessionRestoreNotice: Identifiable, Sendable {
    var id: String { url.standardizedFileURL.path }
    let url: URL
    let reason: String
}

struct SessionRestorePlan: Identifiable, Sendable {
    let id = UUID()
    let batchID: UUID
    let targets: [SessionRestoreTarget]
    let omitted: [SessionRestoreNotice]
    let unreadableRecords: Int

    static func make(batchID: UUID, listing: JournalListing) -> Self {
        let entries = listing.entries.filter { $0.batchID == batchID && !$0.isServiceAction }
        let groups = Dictionary(grouping: entries, by: { $0.originalURL.standardizedFileURL.path })
        let record = listing.sessions.first { $0.id == batchID }
        var targets: [SessionRestoreTarget] = []
        var omitted: [SessionRestoreNotice] = []
        for path in groups.keys.sorted() {
            let attempts = groups[path]!
            let latest = attempts.max { $0.updatedAt < $1.updatedAt }!
            let moved = attempts.filter(\.canRestore)
            let reason: String?
            if record?.finished == false {
                reason = AppLanguage.text("نهاية عملية النقل مش مسجلة؛ راجع حالة الملفات الأول. الاسترجاع الجماعي مش هيعيد محاولة غير محسومة.", "No transfer completion recorded. Review file states first. Batch restore cannot retry uncertain operations.")
            } else if attempts.contains(where: { [.planned, .restoring, .untracked].contains($0.status) }) {
                reason = AppLanguage.text("فيه محاولة نتيجتها غير محسومة لنفس المسار؛ راجع تفاصيلها ومكان الملف الأول.", "Another attempt for this path has an uncertain outcome. Review its details and file locations first.")
            } else if moved.count > 1 {
                reason = AppLanguage.text("أكتر من سجل نقل لنفس المسار؛ راجع كل عنصر لوحده لتجنب استرجاع غير مقصود.", "Multiple transfer records reference this path. Review each individually to avoid an unintended restore.")
            } else if let entry = moved.first {
                if entry.isSystemServiceMove {
                    reason = AppLanguage.text("ملف خدمة محمي؛ كمّل استرجاعه الفردي وخطوة فايندر أو صلاحية المدير حسب الحاجة. الاسترجاع مش بيعيد تشغيل الخدمة.", "Protected service file. Complete individual recovery using Finder or administrator authorization as needed. Restoring does not restart the service.")
                } else if let presence = JournalTrashPresence.read(entry), presence != .matching {
                    reason = presence.message
                } else {
                    targets.append(.init(entry: entry)); reason = nil
                }
            } else {
                reason = latest.status == .restored ? AppLanguage.text("العنصر اترجع قبل كده؛ مش هنرجعه مرتين.", "Already restored. It will not be restored twice.") : AppLanguage.text("مفيش نقل مؤكد قابل للاسترجاع للعنصر ده.", "No confirmed restorable transfer for this item.")
            }
            if let reason { omitted.append(.init(url: latest.originalURL, reason: reason)) }
        }
        // Display-only summary paths without an action checkpoint cannot authorize a restore.
        for item in record?.items ?? [] where groups[item.id] == nil {
            omitted.append(.init(url: item.url, reason: item.reason ?? AppLanguage.text("مفيش سجل نقل مؤكّد للعنصر؛ مش هيتحرك من ملخص العملية وحده.", "No confirmed transfer record. An operation summary alone cannot authorize moving this file.")))
        }
        targets.sort { $0.url.standardizedFileURL.pathComponents.count < $1.url.standardizedFileURL.pathComponents.count }
        var candidatePaths = Set(targets.map { $0.url.standardizedFileURL.path })
        targets = targets.filter { target in
            let path = target.url.standardizedFileURL.path
            let blocking = groups.values.contains { attempts in
                guard let latest = attempts.max(by: { $0.updatedAt < $1.updatedAt }),
                      attempts.contains(where: { $0.originalSnapshot?.isDirectory == true || $0.trashSnapshot?.isDirectory == true }) else { return false }
                let ancestor = latest.originalURL.standardizedFileURL.path
                guard path.hasPrefix(ancestor + "/"), !candidatePaths.contains(ancestor) else { return false }
                guard latest.status == .restored, latest.restoredURL?.standardizedFileURL == latest.originalURL.standardizedFileURL,
                      let expected = latest.trashSnapshot, let current = try? FileSnapshot.read(latest.originalURL),
                      current.isDirectory, !current.isSymbolicLink, expected.identityKey == current.identityKey, expected.mode == current.mode else { return true }
                return false
            }
            if blocking { candidatePaths.remove(path); omitted.append(.init(url: target.url, reason: AppLanguage.text("المجلد الأب مش متاح للاسترجاع الجماعي لمساره الأصلي؛ راجع مساره الأول.", "Parent folder is unavailable for batch restoration to its original path. Review its location first."))) }
            return !blocking
        }
        targets.sort {
            let left = $0.url.standardizedFileURL.pathComponents.count, right = $1.url.standardizedFileURL.pathComponents.count
            return left == right ? $0.url.path < $1.url.path : left < right
        }
        return .init(batchID: batchID, targets: targets, omitted: omitted, unreadableRecords: listing.unreadableCount)
    }
}

struct SessionRestoreOutcome: Identifiable, Sendable {
    enum State: String, Sendable { case restored, failed, uncertain, needsIndividual, cancelled, dependent }
    let id: UUID
    let url: URL
    let state: State
    let destination: URL?
    let message: String
    var title: String {
        switch state {
        case .restored: AppLanguage.text("اترجع", "Restored")
        case .failed: AppLanguage.text("مترجعش", "Not restored")
        case .uncertain: AppLanguage.text("النتيجة محتاجة مراجعة؛ مفيش إعادة محاولة تلقائية", "Outcome needs review. Automatic retry unavailable")
        case .needsIndividual: AppLanguage.text("محتاج استرجاع فردي بصلاحية المدير", "Needs individual administrator restoration")
        case .cancelled: AppLanguage.text("متجربش بسبب الإلغاء", "Not attempted after cancellation")
        case .dependent: AppLanguage.text("متجربش لحماية مسار المجلد الأب", "Not attempted to protect parent-folder path")
        }
    }
}

struct SessionRestoreReport: Sendable {
    let outcomes: [SessionRestoreOutcome]
    let omitted: [SessionRestoreNotice]
    var restoredCount: Int { outcomes.filter { $0.state == .restored }.count }
    var failedCount: Int { outcomes.filter { $0.state == .failed }.count }
    var uncertainCount: Int { outcomes.filter { $0.state == .uncertain }.count }
    var cancelledCount: Int { outcomes.filter { $0.state == .cancelled }.count }
    var individualCount: Int { outcomes.filter { $0.state == .needsIndividual }.count }
    var dependentCount: Int { outcomes.filter { $0.state == .dependent }.count }
}

enum SessionRestoreExecutor {
    static func run(_ plan: SessionRestorePlan,
                    restore: @Sendable (SessionRestoreTarget) async throws -> RestoreResult,
                    shouldCancel: @Sendable () async -> Bool = { false },
                    progress: @Sendable (Int, Int, String) async -> Void = { _, _, _ in }) async -> SessionRestoreReport {
        var outcomes: [SessionRestoreOutcome] = []
        for target in plan.targets {
            let cancelled = await shouldCancel() || Task.isCancelled
            if cancelled {
                outcomes.append(.init(id: target.id, url: target.url, state: .cancelled, destination: nil,
                                      message: AppLanguage.text("الإلغاء وقف بدء العنصر ده؛ مفيش محاولة استرجاع اتنفّذت له.", "Cancellation prevented starting this item. No restore attempt ran.")))
                continue
            }
            let blockedParent = plan.targets.first { parent in
                guard parent.id != target.id, parent.entry.trashSnapshot?.isDirectory == true else { return false }
                let ancestor = parent.url.standardizedFileURL.path
                return target.url.standardizedFileURL.path.hasPrefix(ancestor + "/")
                    && outcomes.first(where: { $0.id == parent.id }).map {
                        $0.state != .restored || $0.destination?.standardizedFileURL != parent.url.standardizedFileURL
                    } == true
            }
            if blockedParent != nil {
                outcomes.append(.init(id: target.id, url: target.url, state: .dependent, destination: nil,
                                      message: AppLanguage.text("المجلد الأب مترجعش لمساره الأصلي بشكل مؤكد؛ راجع وجهته قبل استرجاع ملفات جواه.", "Parent folder was not verified at its original path. Review its destination before restoring children.")))
                continue
            }
            await progress(outcomes.count, plan.targets.count, target.url.lastPathComponent)
            do {
                let result = try await restore(target)
                outcomes.append(.init(id: target.id, url: target.url, state: .restored, destination: result.destination,
                                      message: result.message))
            } catch {
                let state: SessionRestoreOutcome.State = error is UncertainAdminRestore ? .uncertain
                    : TrashService.isPermissionError(error as NSError) ? .needsIndividual : .failed
                outcomes.append(.init(id: target.id, url: target.url, state: state, destination: nil, message: error.localizedDescription))
            }
        }
        await progress(outcomes.count, plan.targets.count, "")
        return .init(outcomes: outcomes, omitted: plan.omitted)
    }
}
