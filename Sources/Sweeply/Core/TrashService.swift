// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

struct TrashResult {
    var trashed: [URL] = []
    var failed: [(url: URL, reason: String)] = []
    var uncertain: [(url: URL, reason: String)] = []
    var freed: Int64 = 0
    var warnings: [String] = []
    /// Items macOS refused for lack of permission (e.g. apps installed as root); root-owned applications can be explicitly retried with temporary system authorization.
    var needsAdmin: [CleanItem] = []

    /// An explicit retry is still the same reviewed uninstall. Preserve the
    /// ordinary phase's successes, failures, uncertainty and service warnings.
    func completingAdministratorRetry(with retry: TrashResult) -> TrashResult {
        var combined = retry
        combined.trashed = trashed + retry.trashed
        combined.failed = failed + retry.failed
        combined.uncertain = uncertain + retry.uncertain
        combined.freed += freed
        combined.warnings = warnings + retry.warnings
        return combined
    }
}

enum TrashService {
    /// Confirmed moves trigger a read-only health refresh, including partial batches and admin retries.
    static let didMoveItemsNotification = Notification.Name("Sweeply.didMoveItemsToTrash")
    /// The original places of the moved items, as [URL].
    static let movedItemsKey = "moved"

    static var trashURL: URL { FS.home.appendingPathComponent(".Trash") }

    /// Moves items to the Trash. Nothing is ever deleted permanently here.
    static func moveToTrash(_ items: [CleanItem],
                            before: (@Sendable ([CleanItem]) -> Void)? = nil,
                            journal: OperationJournal = .shared,
                            trashRoot: URL = trashURL,
                            move: ((URL) throws -> URL?)? = nil,
                            serviceRunner: LoginItemsService.Runner = UninstallServices.runCommand,
                            systemAuthorizationComplete: Bool = false, batchID: UUID = UUID()) -> TrashResult {
        var result = TrashResult()
        defer {
            if !result.trashed.isEmpty {
                NotificationCenter.default.post(name: didMoveItemsNotification, object: nil, userInfo: [movedItemsKey: result.trashed])
            }
        }
        let selection = FileActionValidator.normalized(items)
        let preparation = UninstallServices.prepare(items, journal: journal, runner: serviceRunner, batchID: batchID,
                                                       systemAuthorizationComplete: systemAuthorizationComplete)
        result.warnings += preparation.warnings
        for reviewed in selection {
            var item = reviewed
            // A confirmed earlier service-plist move is the only accepted reason
            // for that entry to disappear from this batch's service inventory.
            if item.uninstallProof?.match != .service {
                item.uninstallProof?.services?.removeAll { service in result.trashed.contains(service.plist) }
            }
            let serviceBlock = items.compactMap { related -> String? in
                guard FileActionValidator.covers(item.url, related.url),
                      let owner = related.uninstallProof?.ownerURL.path else { return nil }
                return preparation.blocked[owner]
            }.first
            if let reason = serviceBlock {
                let requiresSystemAuthorization = items.contains { related in
                    FileActionValidator.covers(item.url, related.url)
                        && related.uninstallProof.map { preparation.administration.contains($0.ownerURL.path) } == true
                }
                if requiresSystemAuthorization { result.needsAdmin.append(item) }
                else {
                    if let id = try? journal.plan(item, batchID: batchID) { try? journal.failed(id, message: reason) }
                    result.failed.append((item.url, reason))
                }
                continue
            }
            if let why = operationReason(item) ?? FileActionValidator.identityReason(item) {
                result.failed.append((item.url, why)); continue
            }
            let entryID: UUID
            do { entryID = try journal.plan(item, batchID: batchID) }
            catch {
                result.failed.append((item.url, AppLanguage.text("مقدرناش نحفظ سجل العملية، فالنقل متنفذش: ", "Could not save the operation checkpoint. No move occurred: ") + error.localizedDescription))
                continue
            }
            var attempted = false
            do {
                before?([item])
                if let why = UninstallServices.executionRefusal(item, selection: items, runner: serviceRunner)
                    ?? operationReason(item) ?? FileActionValidator.reason(item, selection: items) {
                    throw JournalError(text: why)
                }
                let destination: URL?
                attempted = true
                if let move { destination = try move(item.url) }
                else {
                    var trashedURL: NSURL?
                    try FS.fm.trashItem(at: item.url, resultingItemURL: &trashedURL)
                    destination = trashedURL as URL?
                }
                recordMoveReply(item, destination: destination, error: nil, entryID: entryID,
                                journal: journal, trashRoot: trashRoot, result: &result)
            } catch {
                if attempted {
                    recordMoveReply(item, destination: nil, error: error, entryID: entryID,
                                    journal: journal, trashRoot: trashRoot, result: &result)
                } else {
                    do { try journal.failed(entryID, message: error.localizedDescription) }
                    catch { result.warnings.append(AppLanguage.text("تعذر تحديث نتيجة عنصر في السجل.", "Could not update a file outcome in History.")) }
                    result.failed.append((item.url, error.localizedDescription))
                }
            }
        }
        return result
    }

    private static func operationReason(_ item: CleanItem) -> String? {
        if SystemServiceCapability.service(item) != nil {
            return SafetyGuard.actionReason(item) ?? SafetyGuard.criticalInsideReason(item.url)
        }
        return operationReason(item.url)
    }

    private static func operationReason(_ url: URL) -> String? {
        if let reason = SafetyGuard.reason(url) ?? SafetyGuard.criticalInsideReason(url) { return reason }
        return SafetyGuard.runningApplicationReason(url, runningBundles:
            NSWorkspace.shared.runningApplications.compactMap(\.bundleURL))
    }

    static func isPermissionError(_ error: NSError) -> Bool {
        if error.domain == NSCocoaErrorDomain,
           [NSFileWriteNoPermissionError, NSFileReadNoPermissionError].contains(error.code) { return true }
        if error.domain == NSPOSIXErrorDomain, [Int(EACCES), Int(EPERM)].contains(error.code) { return true }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError { return isPermissionError(underlying) }
        return false
    }

    /// Retries through AppKit's Finder-style recycle operation; the OS decides whether to show UI.
    /// Sweeply never sees the password, and the items still go to the Trash, not deleted.
    struct FinderReply: Sendable { let destination: URL?; let error: String? }

    @MainActor
    static func moveToTrashWithFinder(_ items: [CleanItem], journal: OperationJournal = .shared,
                                     trashRoot: URL = trashURL,
                                     recycle: ((URL) async -> FinderReply)? = nil, batchID: UUID = UUID()) async -> TrashResult {
        var result = TrashResult()
        defer {
            if !result.trashed.isEmpty {
                NotificationCenter.default.post(name: didMoveItemsNotification, object: nil, userInfo: [movedItemsKey: result.trashed])
            }
        }
        let selection = FileActionValidator.normalized(items)
        for item in selection {
            let refusal = await Task.detached {
                UninstallServices.executionRefusal(item, selection: items, runner: UninstallServices.runCommand)
                    ?? operationReason(item) ?? FileActionValidator.reason(item, selection: items)
            }.value
            if let why = refusal { result.failed.append((item.url, why)); continue }
            let entryID: UUID
            do { entryID = try journal.plan(item, batchID: batchID) }
            catch { result.failed.append((item.url, AppLanguage.text("حفظ سجل العملية فشل؛ النقل متنفذش.", "Could not save the operation checkpoint. Moving did not run."))); continue }
            if let reason = FileActionValidator.identityReason(item) {
                try? journal.failed(entryID, message: reason)
                result.failed.append((item.url, reason)); continue
            }
            // AppKit returns an explicit source -> Trash URL mapping. Finder AppleScript can
            // perform the move and then fail while converting its result to a string.
            let reply: FinderReply
            if let recycle { reply = await recycle(item.url) }
            else {
                reply = await withCheckedContinuation { continuation in
                    NSWorkspace.shared.recycle([item.url]) { destinations, error in
                        continuation.resume(returning: FinderReply(destination: destinations[item.url],
                                                                    error: error?.localizedDescription))
                    }
                }
            }
            recordMoveReply(item, destination: reply.destination,
                            error: reply.error.map { JournalError(text: $0) }, entryID: entryID,
                            journal: journal, trashRoot: trashRoot, result: &result)
        }
        return result
    }

    /// A successful callback alone is not filesystem evidence. Both ordinary and external
    /// moves require the reviewed identity at a confined destination and ENOENT at source.
    /// The injectable root is fixture-only; production callers use the user's Trash.
    private static func recordMoveReply(_ item: CleanItem, destination: URL?, error: Error?, entryID: UUID,
                                        journal: OperationJournal, trashRoot: URL, result: inout TrashResult) {
        let sourceState = Result { try FileSnapshot.read(item.url) }
        let unchanged = (try? sourceState.get()) == item.snapshot
        let missing: Bool
        if case .failure(let error) = sourceState, let posix = error as? POSIXError, posix.code == .ENOENT {
            missing = true
        } else { missing = false }
        if missing, let destination, destination.isFileURL, trashRoot.isFileURL,
           trashRoot.standardizedFileURL.path == trashRoot.resolvingSymlinksInPath().path,
           (try? FileSnapshot.read(trashRoot))?.isDirectory == true,
           FileActionValidator.covers(trashRoot, destination), !FileActionValidator.covers(destination, trashRoot),
           item.snapshot?.matchesTrashItem(destination) == true {
            result.trashed.append(item.url); result.freed += item.size
            do { try journal.moved(entryID, destination: destination) }
            catch { result.warnings.append(AppLanguage.text("اتنقل العنصر، لكن تحديث سجل الاسترجاع فشل؛ راجع الوجهة قبل أي محاولة تانية.", "The item moved, but its recovery record could not be updated. Review the destination before another attempt.")) }
        } else if unchanged {
            let message = error?.localizedDescription ?? AppLanguage.text("النقل متأكدش؛ العنصر لسه في مكانه من غير تغيير.", "Move not verified. The item remains unchanged at its original location.")
            do { try journal.failed(entryID, message: message) }
            catch { result.warnings.append(AppLanguage.text("تعذر تحديث نتيجة عنصر في السجل.", "Could not update a file outcome in History.")) }
            if let error, isPermissionError(error as NSError) { result.needsAdmin.append(item) }
            else { result.failed.append((item.url, message)) }
        } else {
            let message = AppLanguage.text("نتيجة النقل غير مؤكدة؛ راجع السلة والسجل قبل أي إعادة محاولة. ", "Move outcome uncertain. Review Trash and History before retrying. ") + (error?.localizedDescription ?? AppLanguage.text("مقدرناش نثبت هوية العنصر في وجهة داخل السلة.", "Could not verify the original item's identity at a destination inside Trash."))
            do { try journal.uncertain(entryID, message: message) }
            catch { result.warnings.append(AppLanguage.text("تعذر تحديث السجل؛ احتفظنا بنقطة العملية السابقة.", "Could not update History. The previous checkpoint was preserved.")) }
            result.uncertain.append((item.url, message))
        }
    }

    /// Explicitly authenticated retry. The caller supplies only items refused for permissions.
    /// All normal checks run again, and the one-shot child repeats them after authentication.
    @MainActor
    static func moveToTrashAsAdministrator(_ items: [CleanItem], journal: OperationJournal = .shared,
                                          authorize: ((AdminTrash.Request) -> AdminTrash.Reply)? = nil,
                                          handlingSystemServices: Bool = false, batchID: UUID = UUID()) async -> TrashResult {
        if !handlingSystemServices, items.contains(where: { $0.uninstallProof?.services?.contains(where: \.requiresAdministrator) == true }) {
            return await SystemServiceRemoval.move(items, journal: journal, authorize: authorize ?? AdminTrash.authenticate, batchID: batchID)
        }
        var result = TrashResult()
        defer {
            if !result.trashed.isEmpty {
                NotificationCenter.default.post(name: didMoveItemsNotification, object: nil, userInfo: [movedItemsKey: result.trashed])
            }
        }
        for item in FileActionValidator.normalized(items) {
            if let why = UninstallServices.executionRefusal(item, selection: items, runner: UninstallServices.runCommand)
                ?? operationReason(item) ?? FileActionValidator.reason(item, selection: items) {
                result.failed.append((item.url, why)); continue
            }
            let id: UUID
            let request: AdminTrash.Request
            do {
                request = try AdminTrash.request(item: item, selection: items)
                try AdminTrash.validate(request)
                id = try journal.plan(item, batchID: batchID)
            } catch { result.failed.append((item.url, error.localizedDescription)); continue }
            // The GUI is blocked by the modal system authorization; there is no policy editor
            // running concurrently here. The child also rejects a changed preference file.
            let reply = (authorize ?? AdminTrash.authenticate)(request)
            if let destination = reply.destination,
               destination.isFileURL, destination.deletingLastPathComponent().path == trashURL.path,
               request.trash.matchesIdentity(trashURL),
               !sourceExists(item.url), item.snapshot?.matchesTrashItem(destination) == true {
                result.trashed.append(item.url); result.freed += item.size
                do { try journal.moved(id, destination: destination) }
                catch { result.warnings.append(AppLanguage.text("اتنقل التطبيق، لكن تحديث سجل الاسترجاع فشل؛ راجع الوجهة قبل أي محاولة تانية.", "The app moved, but its recovery record could not be updated. Review its destination before retrying.")) }
            } else if reply.definitelyRefused || item.snapshot?.matches(item.url) == true {
                let message = reply.error ?? AppLanguage.text("مقدرناش نؤكد النقل؛ التطبيق لسه في مكانه.", "Move unconfirmed. The app remains in its original location.")
                do { try journal.failed(id, message: message) }
                catch { result.warnings.append(AppLanguage.text("تعذر حفظ نتيجة الرفض في السجل.", "Could not record the refusal outcome.")) }
                result.failed.append((item.url, message))
            } else {
                let message = AppLanguage.text("نتيجة النقل غير مؤكدة؛ راجع السلة والسجل قبل أي إعادة محاولة.", "Move outcome uncertain. Review Trash and History before retrying.")
                do { try journal.uncertain(id, message: message) }
                catch { result.warnings.append(AppLanguage.text("تعذر تحديث السجل؛ احتفظنا بنقطة العملية السابقة.", "Could not update History. The previous checkpoint was preserved.")) }
                result.uncertain.append((item.url, message))
            }
        }
        return result
    }

    private static func sourceExists(_ url: URL) -> Bool {
        do { _ = try FileSnapshot.read(url); return true }
        catch let error as POSIXError { return error.code != .ENOENT }
        catch { return true }
    }

    /// Size of ~/.Trash, or nil when macOS doesn't let us read it (needs Full Disk Access).
    static func trashSize(context: ScanContext = ScanContext()) -> Int64? {
        context.describeScope(AppLanguage.text("قياس حجم سلة المهملات لحساب المستخدم الحالي.", "Measuring Trash size for the current account."), paths: [trashURL])
        context.setPhase(AppLanguage.text("بحسب حجم السلة", "Measuring Trash"))
        let before = context.snapshot.issueCount
        let size = FS.size(of: trashURL, context: context)
        return !context.isCancelled && context.snapshot.issueCount == before ? size : nil
    }

    /// Asks Finder to empty the Trash. This is the only permanent deletion in the app,
    /// and the UI asks for an explicit confirmation before calling it.
    @MainActor
    static func emptyTrash() -> String? {
        runFinder("tell application \"Finder\" to empty trash")
    }

    @MainActor
    static func revealTrash() {
        _ = runFinder("tell application \"Finder\"\nactivate\nopen trash\nend tell")
    }

    @MainActor
    private static func runFinder(_ source: String) -> String? {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return AppLanguage.text("تعذر تجهيز أمر النظام.", "Could not prepare the system command.") }
        script.executeAndReturnError(&error)
        return error?[NSAppleScript.errorMessage] as? String
    }
}
