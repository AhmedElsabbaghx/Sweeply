// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

var total = 0, failed = 0
func expect(_ ok: @autoclosure () -> Bool, _ name: String) {
    total += 1
    if ok() { print("PASS " + name) } else { failed += 1; print("FAIL " + name) }
}
let label = "test.sweeply.scoped." + UUID().uuidString.lowercased()
let path = SystemServiceCapability.root.appendingPathComponent(label + ".plist")
var safe = stat()
safe.st_mode = UInt16(S_IFREG) | 0o644
safe.st_uid = 0; safe.st_nlink = 1; safe.st_flags = 0
expect(SystemServiceCapability.pathReason(path,label:label,metadata:safe) == nil, "pure capability allows one exact root-owned daemon file shape")
expect(SafetyGuard.reason(path) != nil, "URL-only system protection remains closed")
let unproved = CleanItem(url:path,size:0,captureIdentity:false)
expect(SafetyGuard.actionReason(unproved) != nil, "raw path never grants scoped service permission")
expect(SystemServiceCapability.pathReason(URL(fileURLWithPath:"/Library/Preferences/" + label + ".plist"),label:label,metadata:safe) != nil, "preferences stay outside capability")
expect(SystemServiceCapability.pathReason(URL(fileURLWithPath:"/Library/LaunchAgents/" + label + ".plist"),label:label,metadata:safe) != nil, "shared-user service files require separate session proof")
expect(SystemServiceCapability.pathReason(URL(fileURLWithPath:"/System/Library/LaunchDaemons/" + label + ".plist"),label:label,metadata:safe) != nil, "SIP service directory stays protected")
expect(SystemServiceCapability.pathReason(SystemServiceCapability.root.appendingPathComponent("nested/" + label + ".plist"),label:label,metadata:safe) != nil, "nested descendants refused")
expect(SystemServiceCapability.pathReason(SystemServiceCapability.root,label:label,metadata:safe) != nil, "entire daemon folder refused")
expect(SystemServiceCapability.pathReason(path,label:"com.apple.fixture",metadata:safe) != nil, "Apple label protected")
expect(SystemServiceCapability.pathReason(SystemServiceCapability.root.appendingPathComponent("com.apple.fixture.plist"),label:label,metadata:safe) != nil, "Apple filename protected independently")
var unsafe = safe
unsafe.st_uid = getuid()
expect(SystemServiceCapability.pathReason(path,label:label,metadata:unsafe) != nil, "user-owned service file does not grant root operations")
unsafe = safe; unsafe.st_mode |= 0o020
expect(SystemServiceCapability.pathReason(path,label:label,metadata:unsafe) != nil, "group-writable service file refused")
unsafe = safe; unsafe.st_mode |= 0o002
expect(SystemServiceCapability.pathReason(path,label:label,metadata:unsafe) != nil, "world-writable service file refused")
unsafe = safe; unsafe.st_nlink = 2
expect(SystemServiceCapability.pathReason(path,label:label,metadata:unsafe) != nil, "hard-linked service file refused")
unsafe = safe; unsafe.st_mode = UInt16(S_IFLNK) | 0o777
expect(SystemServiceCapability.pathReason(path,label:label,metadata:unsafe) != nil, "symlink service file refused")
for flag in [SF_RESTRICTED,SF_IMMUTABLE,SF_APPEND,UF_IMMUTABLE,UF_APPEND] {
    unsafe = safe; unsafe.st_flags = UInt32(flag)
    expect(SystemServiceCapability.pathReason(path,label:label,metadata:unsafe) != nil, "SIP/immutable/append flag refuses")
}
expect(SystemServiceCapability.pathReason(path,label:"bad/service",metadata:safe) != nil, "service label cannot inject another target")
let cancelled = AdminTrash.Reply(destination:nil,error:"cancelled",definitelyRefused:true)
let roundtrip = try JSONDecoder().decode(AdminTrash.Reply.self,from:JSONEncoder().encode(cancelled))
expect(roundtrip.definitelyRefused && roundtrip.serviceStopped != true, "cancelled authorization cannot confirm a service stop")
let olderReply = Data(#"{"destination":null,"error":null,"definitelyRefused":false}"#.utf8)
let oldDecoded = try JSONDecoder().decode(AdminTrash.Reply.self,from:olderReply)
expect(oldDecoded.serviceStopped == nil, "old replies cannot invent service-stop confirmation")
let root = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build/system-cap-fixture-" + UUID().uuidString)
try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
defer { try? FileManager.default.removeItem(at:root) }
func make(_ name:String,_ id:String,declared:Bool = false) throws -> InstalledApplication {
    let app = root.appendingPathComponent(name + ".app")
    try FileManager.default.createDirectory(at:app.appendingPathComponent("Contents/MacOS"),withIntermediateDirectories:true)
    var info:[String:Any] = ["CFBundleIdentifier":id]
    if declared { info["SMPrivilegedExecutables"] = [label:"identifier test.sweeply.helper"] }
    try PropertyListSerialization.data(fromPropertyList:info,format:.xml,options:0).write(to:app.appendingPathComponent("Contents/Info.plist"))
    try Data("fixture".utf8).write(to:app.appendingPathComponent("Contents/MacOS/helper"))
    return try ApplicationInventory.metadata(app)!
}
let owner = try make("Owner","test.sweeply.owner")
let program = owner.url.appendingPathComponent("Contents/MacOS/helper")
let service = UninstallService(plist:path,snapshot:owner.infoSnapshot,label:label,program:program,
    programSnapshot:try FileSnapshot.read(program),scope:.system,evidence:"fixture",refusal:nil)
let proof = UninstallProof(ownerURL:owner.url,ownerBundleID:owner.bundleID,ownerSnapshot:owner.snapshot,
    infoSnapshot:owner.infoSnapshot,applicationRoots:[root],library:root,place:"LaunchDaemons",match:.service,
    services:[service],serviceRoots:[.init(url:SystemServiceCapability.root,scope:.system)],serviceCoverageComplete:true)
expect(SystemServiceCapability.exclusiveOwnerReason(proof,service:service) == nil, "sole known owner passes declaration conflict check")
_ = try make("Other","test.sweeply.other",declared:true)
expect(SystemServiceCapability.exclusiveOwnerReason(proof,service:service) != nil, "another app declaring same helper blocks root service capability")
let forged = CleanItem(url:path,size:0,snapshot:service.snapshot,uninstallProof:proof)
expect(SafetyGuard.actionReason(forged) != nil, "forged review cannot replace an actual root-file identity check")
var authorizationCalls = 0
let journal = OperationJournal(directory:root.appendingPathComponent("history"))
let refused = await TrashService.moveToTrashAsAdministrator([forged],journal:journal,authorize:{ _ in
    authorizationCalls += 1
    return .init(destination:nil,error:"should not be called")
})
expect(authorizationCalls == 0 && refused.trashed.isEmpty && !refused.failed.isEmpty,
       "invalid root capability refuses before any authorization")
let wrongRestore = CleanItem(url:root.appendingPathComponent("unrelated"),size:0,captureIdentity:false,uninstallProof:proof)
expect(SystemServiceCapability.restoreReason(item:wrongRestore,destination:path) != nil, "restore rejects missing/changed original owner and Trash data")

let trash = root.appendingPathComponent(".Trash")
try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: false)
let reviewed = trash.appendingPathComponent(label + ".plist")
let payload = try PropertyListSerialization.data(fromPropertyList: [
    "Label": label, "ProgramArguments": [program.path]
], format: .xml, options: 0)
try payload.write(to: reviewed)
let context = ScanContext(exclusions: .init(urls: []))
let read = BrowserFileIO.readIndex(reviewed, home: trash, maxBytes: 1_048_576,
                                   context: context, searchOnlyParent: true)
expect((try? read.get()) == payload, "search-only read verifies the exact reviewed plist")
let nested = BrowserFileIO.readIndex(reviewed, home: root, maxBytes: 1_048_576,
                                     context: context, searchOnlyParent: true)
expect(nested == .failure(.unsafePath), "search-only read cannot escape its direct parent")
let excluded = BrowserFileIO.readIndex(reviewed, home: trash, maxBytes: 1_048_576,
                                       context: ScanContext(exclusions: .init(urls: [reviewed])),
                                       searchOnlyParent: true)
expect(excluded == .failure(.excluded), "search-only read honors the exact path exclusion")
let link = trash.appendingPathComponent("link.plist")
try FileManager.default.createSymbolicLink(at: link, withDestinationURL: reviewed)
let symlink = BrowserFileIO.readIndex(link, home: trash, maxBytes: 1_048_576,
                                      context: context, searchOnlyParent: true)
expect(symlink == .failure(.unsafePath), "search-only read refuses a substituted symlink")

let reviewedSnapshot = try FileSnapshot.read(reviewed)
let recordedAt = Date()
var entry = JournalEntry(schemaVersion: 1, id: UUID(), batchID: UUID(), originalURL: path,
                         originalSnapshot: reviewedSnapshot, size: reviewedSnapshot.size,
                         createdAt: recordedAt, updatedAt: recordedAt, status: .moved,
                         trashURL: reviewed, trashSnapshot: reviewedSnapshot, originalUninstallProof: proof)
expect(entry.verifiedServiceTrashURL(in: trash) == reviewed, "Finder reveals the exact recorded service only")
expect(entry.verifiedServiceTrashURL(in: root) == nil, "Finder refuses items outside the direct Trash root")
entry.status = .restoring
expect(entry.verifiedServiceTrashURL(in: trash) == nil, "Finder does not offer a move with an uncertain restore outcome")
entry.status = .moved
entry.originalUninstallProof = nil
expect(entry.verifiedServiceTrashURL(in: trash) == nil, "ordinary journal entries do not use service recovery")
entry.originalUninstallProof = proof
entry.trashURL = link
expect(entry.verifiedServiceTrashURL(in: trash) == nil, "Finder refuses a symbolic-link replacement")
entry.trashURL = reviewed
try Data("changed service".utf8).write(to: reviewed)
expect(entry.verifiedServiceTrashURL(in: trash) == nil, "Finder refuses changed service contents")

do {
    let previousHome = AdminTrash.workerHome
    AdminTrash.workerHome = root
    defer { AdminTrash.workerHome = previousHome }
    let prepareFile = trash.appendingPathComponent("prepare.plist")
    try payload.write(to: prepareFile)
    let snapshot = try FileSnapshot.read(prepareFile)
    let id = UUID()
    let preparationJournal = OperationJournal(directory: root.appendingPathComponent("preparation-history"))
    let preparationEntry = JournalEntry(schemaVersion: 1, id: id, batchID: UUID(), originalURL: path,
        originalSnapshot: snapshot, size: snapshot.size, createdAt: recordedAt, updatedAt: recordedAt,
        status: .moved, trashURL: prepareFile, trashSnapshot: snapshot, originalUninstallProof: proof,
        serviceContentDigest: try SystemServiceCapability.contentDigest(CleanItem(url: prepareFile, size: snapshot.size, snapshot: snapshot)))
    try FileManager.default.createDirectory(at: preparationJournal.directory, withIntermediateDirectories: true)
    let record = preparationJournal.directory.appendingPathComponent(id.uuidString + ".json")
    try JSONEncoder().encode(preparationEntry).write(to: record)
    let prepared = try preparationJournal.prepareServiceRecovery(id)
    let reopened = OperationJournal(directory: preparationJournal.directory)
    let saved = try reopened.listing().entries.first!
    expect(saved.serviceRecoveryURL?.path == prepared.folder.appendingPathComponent(prepareFile.lastPathComponent).path,
           "Finder destination checkpoint survives journal reopen before any move")
    expect((try? reopened.hasPreparedServiceRecovery(id)) == false && snapshot.matchesTrashItem(prepareFile),
           "empty prepared folder does not claim the service moved")
    try FileManager.default.moveItem(at: prepareFile, to: saved.serviceRecoveryURL!)
    expect((try? OperationJournal(directory: preparationJournal.directory).hasPreparedServiceRecovery(id)) == true,
           "reopened journal recognizes only the moved original with matching digest")
    let id2 = UUID()
    var refusedEntry = preparationEntry
    // Re-encode a distinct entry through its initializer to retain its immutable identity.
    let stillInTrash = trash.appendingPathComponent("prepare-refusal.plist")
    try payload.write(to: stillInTrash)
    let snapshot2 = try FileSnapshot.read(stillInTrash)
    refusedEntry = JournalEntry(schemaVersion: 1, id: id2, batchID: UUID(), originalURL: path,
        originalSnapshot: snapshot2, size: snapshot2.size, createdAt: recordedAt, updatedAt: recordedAt,
        status: .moved, trashURL: stillInTrash, trashSnapshot: snapshot2, originalUninstallProof: proof,
        serviceContentDigest: preparationEntry.serviceContentDigest)
    let secondRecord = preparationJournal.directory.appendingPathComponent(id2.uuidString + ".json")
    try JSONEncoder().encode(refusedEntry).write(to: secondRecord)
    let failing = OperationJournal(directory: preparationJournal.directory, writeRecord: { _, _ in throw CocoaError(.fileWriteUnknown) })
    var refused = false
    do { _ = try failing.prepareServiceRecovery(id2) } catch { refused = true }
    expect(refused && snapshot2.matchesTrashItem(stillInTrash),
           "failed preparation checkpoint cannot present a completed preparation or move the file")
    let afterFailure = try OperationJournal(directory: preparationJournal.directory).listing().entries.first(where: { $0.id == id2 })
    expect(afterFailure?.serviceRecoveryURL == nil,
           "failed preparation preserves the original durable record")
}
let privateID = UUID()
let privateFolder = SystemServiceCapability.recoveryFolder(home: root, id: privateID)
try FileManager.default.createDirectory(at: privateFolder, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
let privateSnapshot = try SystemServiceCapability.recoveryFolderSnapshot(privateFolder, home: root, uid: getuid())
expect(privateSnapshot.matchesIdentity(privateFolder), "recovery accepts a dedicated private per-record folder")
expect((try? SystemServiceCapability.recoveryFolderSnapshot(root, home: root, uid: getuid())) == nil,
       "administrator restore refuses an arbitrary parent")
let linkedFolder = SystemServiceCapability.recoveryFolder(home: root, id: UUID())
try FileManager.default.createSymbolicLink(at: linkedFolder, withDestinationURL: privateFolder)
expect((try? SystemServiceCapability.recoveryFolderSnapshot(linkedFolder, home: root, uid: getuid())) == nil,
       "administrator restore refuses a linked recovery directory")
let recovering = privateFolder.appendingPathComponent(label + ".plist")
try payload.write(to: recovering)
let recorded = CleanItem(url: recovering, size: Int64(payload.count))
let digest = try SystemServiceCapability.contentDigest(recorded)
expect(digest.count == 64, "service recovery records a SHA-256 content digest")
try Data(repeating: 0x31, count: payload.count).write(to: recovering)
let replacement = CleanItem(url: recovering, size: Int64(payload.count))
expect((try? SystemServiceCapability.contentDigest(replacement)) != digest,
       "same-length replacement has a different recorded digest")
expect((try? SystemServiceCapability.contentDigest(recorded)) == nil, "changed snapshot refuses digest capture")
try payload.write(to: recovering)
let readySnapshot = try FileSnapshot.read(recovering)
let routeEntry = JournalEntry(schemaVersion: 1, id: privateID, batchID: UUID(), originalURL: path,
    originalSnapshot: readySnapshot, size: readySnapshot.size, createdAt: recordedAt, updatedAt: recordedAt,
    status: .moved, trashURL: reviewed, trashSnapshot: readySnapshot, originalUninstallProof: proof,
    serviceContentDigest: digest)
try FileManager.default.createDirectory(at: journal.directory, withIntermediateDirectories: true)
try JSONEncoder().encode(routeEntry).write(to: journal.directory.appendingPathComponent(privateID.uuidString + ".json"))
do {
    let previousHome = AdminTrash.workerHome
    AdminTrash.workerHome = root
    defer { AdminTrash.workerHome = previousHome }
    expect((try? journal.hasPreparedServiceRecovery(privateID)) == nil,
           "prepared restore refuses simultaneous recorded Trash and recovery paths")
    try FileManager.default.removeItem(at: reviewed)
    expect((try? journal.hasPreparedServiceRecovery(privateID)) == true,
           "one restore action selects the exact prepared file")
    var alteredRecord = routeEntry
    alteredRecord.serviceRecoveryURL = root.appendingPathComponent("wrong-slot")
    try JSONEncoder().encode(alteredRecord).write(to: journal.directory.appendingPathComponent(privateID.uuidString + ".json"))
    expect((try? journal.hasPreparedServiceRecovery(privateID)) == nil,
           "persisted recovery path cannot redirect the prepared slot")
    alteredRecord.serviceRecoveryURL = recovering
    alteredRecord.serviceContentDigest = String(repeating: "0", count: 64)
    try JSONEncoder().encode(alteredRecord).write(to: journal.directory.appendingPathComponent(privateID.uuidString + ".json"))
    expect((try? journal.hasPreparedServiceRecovery(privateID)) == nil,
           "prepared identity alone cannot bypass recorded content digest")
    try JSONEncoder().encode(routeEntry).write(to: journal.directory.appendingPathComponent(privateID.uuidString + ".json"))
    try Data("different".utf8).write(to: recovering)
    expect((try? journal.hasPreparedServiceRecovery(privateID)) == nil,
           "one restore action refuses a different file in the prepared slot")
    try FileManager.default.moveItem(at: recovering, to: privateFolder.appendingPathComponent("other-name"))
    expect((try? journal.hasPreparedServiceRecovery(privateID)) == false,
           "an empty prepared slot leaves the direct restore route available")
}
print("\(total) checks, \(failed) failures")
exit(failed == 0 ? 0 : 1)
