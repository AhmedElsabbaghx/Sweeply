import AppKit

struct TrashResult {
    var trashed: [URL] = []
    var failed: [(url: URL, reason: String)] = []
    var uncertain: [(url: URL, reason: String)] = []
    var freed: Int64 = 0
    var warnings: [String] = []
    /// Items macOS refused for lack of permission (e.g. apps installed as root); they can be retried through Finder.
    var needsAdmin: [CleanItem] = []
}

enum TrashService {
    static var trashURL: URL { FS.home.appendingPathComponent(".Trash") }

    /// Moves items to the Trash. Nothing is ever deleted permanently here.
    static func moveToTrash(_ items: [CleanItem],
                            before: (@Sendable ([CleanItem]) -> Void)? = nil,
                            journal: OperationJournal = .shared,
                            move: ((URL) throws -> URL?)? = nil) -> TrashResult {
        var result = TrashResult()
        let selection = FileActionValidator.normalized(items)
        let batchID = UUID()
        for item in selection {
            if let why = operationReason(item.url) ?? FileActionValidator.identityReason(item) {
                result.failed.append((item.url, why)); continue
            }
            let entryID: UUID
            do { entryID = try journal.plan(item, batchID: batchID) }
            catch {
                result.failed.append((item.url, "مقدرناش نحفظ سجل العملية، فالنقل متنفذش: " + error.localizedDescription))
                continue
            }
            do {
                before?([item])
                if let why = operationReason(item.url) ?? FileActionValidator.reason(item, selection: items) {
                    throw JournalError(text: why)
                }
                let destination: URL?
                if let move { destination = try move(item.url) }
                else {
                    var trashedURL: NSURL?
                    try FS.fm.trashItem(at: item.url, resultingItemURL: &trashedURL)
                    destination = trashedURL as URL?
                }
                result.trashed.append(item.url)
                result.freed += item.size
                do { try journal.moved(entryID, destination: destination) }
                catch { result.warnings.append("اتنقل \(item.name)، لكن تحديث سجل الاسترجاع فشل: " + error.localizedDescription) }
            } catch {
                do { try journal.failed(entryID, message: error.localizedDescription) }
                catch { result.warnings.append("تعذر تحديث نتيجة عنصر في السجل.") }
                if isPermissionError(error as NSError) { result.needsAdmin.append(item) }
                else { result.failed.append((item.url, error.localizedDescription)) }
            }
        }
        return result
    }

    private static func operationReason(_ url: URL) -> String? {
        if let reason = SafetyGuard.reason(url) ?? SafetyGuard.criticalInsideReason(url) { return reason }
        return SafetyGuard.runningApplicationReason(url, runningBundles:
            NSWorkspace.shared.runningApplications.compactMap(\.bundleURL))
    }

    private static func isPermissionError(_ error: NSError) -> Bool {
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
                                     recycle: ((URL) async -> FinderReply)? = nil) async -> TrashResult {
        var result = TrashResult()
        let selection = FileActionValidator.normalized(items)
        let batchID = UUID()
        for item in selection {
            let refusal = await Task.detached { operationReason(item.url) ?? FileActionValidator.reason(item, selection: items) }.value
            if let why = refusal { result.failed.append((item.url, why)); continue }
            let entryID: UUID
            do { entryID = try journal.plan(item, batchID: batchID) }
            catch { result.failed.append((item.url, "حفظ سجل العملية فشل؛ النقل متنفذش.")); continue }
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
            let sourceState = Result { try FileSnapshot.read(item.url) }
            let sourceUnchanged = (try? sourceState.get()) == item.snapshot
            let sourceMissing: Bool
            if case .failure(let error) = sourceState, let posix = error as? POSIXError, posix.code == .ENOENT {
                sourceMissing = true
            } else { sourceMissing = false }
            if let destination = reply.destination, destination.isFileURL, sourceMissing {
                guard FileActionValidator.covers(trashURL, destination), !FileActionValidator.covers(destination, trashURL) else {
                    let message = "وجهة النقل غير متوقعة؛ العملية محتاجة مراجعة يدوية."
                    try? journal.uncertain(entryID, message: message)
                    result.uncertain.append((item.url, message)); continue
                }
                result.trashed.append(item.url); result.freed += item.size
                do { try journal.moved(entryID, destination: destination) }
                catch { result.warnings.append("اتنقل العنصر، لكن سجل الاسترجاع محتاج مراجعة.") }
            } else {
                // An external command can move the file and then fail while forming its reply.
                // Only an unchanged original supports a definite non-move; absence proves neither
                // a successful Trash destination nor a failed operation.
                let detail = reply.error ?? "مقدرناش نؤكد وجهة النقل."
                let message = sourceUnchanged ? detail : "نتيجة النقل غير مؤكدة. راجع السلة والسجل. " + detail
                if sourceUnchanged {
                    try? journal.failed(entryID, message: message)
                    result.failed.append((item.url, message))
                } else {
                    try? journal.uncertain(entryID, message: message)
                    result.uncertain.append((item.url, message))
                }
            }
        }
        return result
    }

    /// Size of ~/.Trash, or nil when macOS doesn't let us read it (needs Full Disk Access).
    static func trashSize(context: ScanContext = ScanContext()) -> Int64? {
        context.setPhase("بحسب حجم السلة")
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
        guard let script = NSAppleScript(source: source) else { return "تعذر تجهيز أمر النظام." }
        script.executeAndReturnError(&error)
        return error?[NSAppleScript.errorMessage] as? String
    }
}
