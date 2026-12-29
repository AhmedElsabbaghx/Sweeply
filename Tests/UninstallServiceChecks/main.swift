// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Darwin

setbuf(stdout, nil)
let fm = FileManager.default
var checks = 0, failures = 0
func expect(_ ok: @autoclosure () -> Bool, _ title: String) {
    checks += 1
    if ok() { print("PASS " + title) }
    else { failures += 1; print("FAIL " + title) }
}
let root = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build/uninstall-service-fixture-" + UUID().uuidString)
try fm.createDirectory(at: root, withIntermediateDirectories: true)
// Only this generated tree is removed; no real Trash or user service touched.
defer { try? fm.removeItem(at: root) }
func folder(_ path: String) throws -> URL {
    let url = root.appendingPathComponent(path)
    try fm.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
func plist(_ dict: [String: Any], _ url: URL) throws {
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0).write(to: url)
}
func makeApp(_ name: String, id: String) throws -> AppInfo {
    let url = try folder("Applications/" + name + ".app")
    try plist(["CFBundleIdentifier":id,"CFBundleShortVersionString":"1"],url.appendingPathComponent("Contents/Info.plist"))
    let program = url.appendingPathComponent("Contents/MacOS/helper")
    try fm.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("synthetic executable bytes".utf8).write(to: program)
    let m = try ApplicationInventory.metadata(url)!
    return AppInfo(url:url,name:name,bundleID:id,version:"1",size:32,snapshot:m.snapshot,infoSnapshot:m.infoSnapshot)
}
let app = try makeApp("Fixture", id:"test.sweeply.fixture")
let apps = root.appendingPathComponent("Applications")
let library = try folder("Library")
let agents = try folder("Library/LaunchAgents")
let systemAgents = try folder("SystemFixture/LaunchDaemons")
let serviceURL = agents.appendingPathComponent("test.sweeply.agent.plist")
let executable = app.url.appendingPathComponent("Contents/MacOS/helper")
func writeService(_ url: URL = serviceURL, program: URL = executable, associations: [String] = ["test.sweeply.fixture"]) throws {
    try plist(["Label":"test.sweeply.agent","ProgramArguments":[program.path],
               "AssociatedBundleIdentifiers":associations,"RunAtLoad":true],url)
}
try writeService()
let cache = try folder("Library/Caches/test.sweeply.fixture")
try Data("cache".utf8).write(to: cache.appendingPathComponent("payload"))
let nameOnly = try folder("Library/Caches/Fixture")
let support = try folder("Library/Application Support/test.sweeply.fixture")
try Data("my project".utf8).write(to:support.appendingPathComponent("project.prproj"))
let roots = [UninstallServiceRoot(url:agents,scope:.user), .init(url:systemAgents,scope:.system)]
func scan() -> AppRemovalPlan {
    let current = try! ApplicationInventory.metadata(app.url)!
    let freshApp = AppInfo(url:app.url,name:app.name,bundleID:app.bundleID,version:"1",size:32,
        snapshot:current.snapshot,infoSnapshot:current.infoSnapshot)
    return AppRemovalPlan.inspect(freshApp,library:library,applicationRoots:[apps],serviceRoots:roots)
}
let plan = scan()
expect(plan.servicesComplete, "complete bounded synthetic coverage")
expect(plan.ownershipCoverage == .complete, "complete application ownership inventory")
let damaged = try folder("Applications/Vendor/Tools/Damaged.app")
let limitedPlan = scan()
expect(limitedPlan.ownershipCoverage == .limited && limitedPlan.items.contains { $0.url.path == cache.path },
       "deep gap is advisory and verified data stays selectable")
let shallow = apps.appendingPathComponent("Vendor/Damaged.app")
try fm.moveItem(at: damaged, to: shallow)
let withheldPlan = scan()
expect(withheldPlan.ownershipCoverage == .leftoversWithheld
       && !withheldPlan.items.contains { $0.url.path == cache.path } && withheldPlan.items.contains { $0.url.path == app.url.path },
       "blocking ownership gap withholds data without withholding the verified app")
try fm.removeItem(at: shallow)
expect(plan.services.count == 1 && plan.services[0].canStop, "inside-bundle executable proves service ownership")
expect(plan.items.contains { $0.url.path == cache.path }, "dedicated exact-ID cache can be reviewed")
expect(plan.items.contains { $0.url == serviceURL }, "owned user service plist can be reviewed")
expect(plan.items.allSatisfy { !$0.recommended }, "all items require explicit selection")
expect(!plan.items.contains { $0.url.path == nameOnly.path }, "display-name-only candidate unavailable")
expect(plan.observations.contains { $0.url.path == nameOnly.path }, "uncertain ownership has an explanation")
expect(!plan.items.contains { $0.url.path == support.path }, "support folder with personal project is preserved")
expect(plan.observations.contains { $0.url.path == support.path }, "personal data protection visible")
try Data("saved project".utf8).write(to:cache.appendingPathComponent("work.aep"))
let protectedCache = scan()
expect(!protectedCache.items.contains { $0.url.path == cache.path }, "project inside cache stays informational")
let previouslyReviewedCache = plan.items.first { $0.url.path == cache.path }!
expect(previouslyReviewedCache.uninstallProof?.refusal(for:previouslyReviewedCache) != nil, "project added after scan blocks execution")
try fm.removeItem(at:cache.appendingPathComponent("work.aep"))
let service = plan.services[0]
expect(UninstallServices.registeredPath("path = /one\npath = /two",key:"path") == nil, "ambiguous registration output refused")
expect(UninstallServices.registeredPath("other = /one",key:"path") == nil, "unknown registration output refused")
final class FakeLaunchd: @unchecked Sendable {
    private let lock = NSLock()
    var loaded = true
    var refuse = false
    var verifyError = false
    var wrongPath = false
    var bootouts = 0
    let service: UninstallService
    init(_ s: UninstallService) { service = s }
    func run(_ args:[String]) -> LaunchctlResult? {
        lock.lock(); defer { lock.unlock() }
        if args.first == "bootout" {
            bootouts += 1
            if refuse { return .init(status:1,output:"denied") }
            loaded = false; return .init(status:0,output:"")
        }
        if args == ["print",service.domain] { return .init(status:0,output:"") }
        if args == ["print",service.domain + "/" + service.label] {
            if loaded {
                return .init(status:0,output:"path = " + (wrongPath ? "/wrong.plist" : service.plist.path)
                    + "\nprogram = " + service.program.path + "\nstate = not running")
            }
            return .init(status:verifyError ? 1 : 113,output:"")
        }
        return nil
    }
}
let d = FakeLaunchd(service)
expect(UninstallServices.stop(service,runner:d.run) == nil, "bootout path and verified absence succeed")
expect(d.bootouts == 1, "exactly one bootout, no kill or sudo")
expect(UninstallServices.stop(service,runner:d.run) == nil && d.bootouts == 1, "already absent service is no extra stop")
let denied = FakeLaunchd(service); denied.refuse = true
expect(UninstallServices.stop(service,runner:denied.run) != nil, "permission refusal blocks stop")
let unknown = FakeLaunchd(service); unknown.verifyError = true
expect(UninstallServices.stop(service,runner:unknown.run) != nil, "nonzero verification is not assumed absence")
let activeOutput = "path = " + service.plist.path + "\nprogram = " + service.program.path + "\nstate = running\npid = 424242"
let fakeProcess = UninstallServiceProcess(pid:424242,uid:getuid(),path:service.program.path,seconds:1,micros:2)
let runningState = FakeLaunchd(service)
let activeRunner: LoginItemsService.Runner = { args in
    if args == ["print",service.domain + "/" + service.label], runningState.loaded {
        return .init(status:0,output:activeOutput)
    }
    return runningState.run(args)
}
expect(UninstallServices.stop(service,runner:activeRunner,process:{ _ in nil },gone:{ _ in true }) != nil,
       "unreadable active PID cannot be stopped")
expect(runningState.bootouts == 0, "PID identity failure sends no bootout")
expect(UninstallServices.stop(service,runner:activeRunner,process:{ _ in fakeProcess },gone:{ _ in false }) != nil,
       "deregistered but surviving process blocks file removal")
let collision = FakeLaunchd(service); collision.wrongPath = true
expect(UninstallServices.stop(service,runner:collision.run) != nil && collision.bootouts == 0, "same label with another registered path untouched")

try writeService(associations:["test.sweeply.fixture","test.vendor.other"])
let shared = scan()
expect(shared.services.first?.canStop == false, "multiple associated owners protected")
expect(!shared.items.contains { $0.url == serviceURL }, "shared service unselectable")
try writeService()
try writeService(systemAgents.appendingPathComponent("test.sweeply.system.plist"))
let systemPlan = scan()
expect(systemPlan.services.contains { $0.scope == .system && !$0.canStop }, "system service reported without widening system privileges")
expect(systemPlan.observations.contains { $0.url.deletingLastPathComponent().path == systemAgents.path }, "system refusal visible")
let systemJournal = OperationJournal(directory:root.appendingPathComponent("system-history"))
let systemResult = TrashService.moveToTrash(systemPlan.items.filter { $0.url == app.url },journal:systemJournal,
    trashRoot:root.appendingPathComponent("no-trash"),move:{ _ in fatalError("system gate bypass") },serviceRunner:d.run)
expect(systemResult.trashed.isEmpty && systemResult.failed.count == 1, "system-service limit blocks app removal truthfully")
try fm.removeItem(at:systemAgents.appendingPathComponent("test.sweeply.system.plist"))
let stale = scan()
try Data("changed".utf8).write(to:serviceURL)
expect(stale.items.first(where:{$0.url.path==cache.path})!.uninstallProof!.refusal(for:stale.items.first(where:{$0.url.path==cache.path})!) != nil, "changed plist invalidates cached proof")
try writeService()
let beforeNew = scan()
try writeService(agents.appendingPathComponent("new.plist"))
let oldApp = beforeNew.items.first { $0.url == app.url }!
expect(oldApp.uninstallProof!.refusal(for:oldApp) != nil, "new service invalidates app review")
try fm.removeItem(at:agents.appendingPathComponent("new.plist"))

let roundTrip = scan()
let journal = OperationJournal(directory:root.appendingPathComponent("history"))
let trash = try folder("TrashFixture")
let moveGate = FakeLaunchd(roundTrip.services[0])
let result = TrashService.moveToTrash(roundTrip.items,journal:journal,trashRoot:trash,move:{ source in
    let dest = trash.appendingPathComponent(UUID().uuidString + "-" + source.lastPathComponent)
    try fm.moveItem(at:source,to:dest)
    return dest
},serviceRunner:moveGate.run)
expect(result.failed.isEmpty && result.uncertain.isEmpty, "owned service and files form a successful fixture batch")
expect(result.trashed.count == roundTrip.items.count, "only chosen items counted as moved")
expect(moveGate.bootouts == 1, "one service stop for multi-file batch")
let records = try journal.listing().entries
expect(records.contains { $0.status == .serviceStopped && !$0.canRestore }, "stop has durable distinct History record")
expect(records.filter(\.canRestore).count == roundTrip.items.count, "verified moved files retain History restore")
for entry in records.filter(\.canRestore) {
    _ = try journal.restore(entry.id,trashRoot:trash)
}
expect(fm.fileExists(atPath:app.url.path) && fm.fileExists(atPath:serviceURL.path), "History restores selected application and service file")
expect(fm.fileExists(atPath:support.appendingPathComponent("project.prproj").path), "personal project survives removal and restore")
expect(result.warnings.contains { $0.contains("تلقائيًا") }, "no implied service re-registration on restore")
let refreshed = scan()
let failureJournal = OperationJournal(directory:root.appendingPathComponent("failure-history"))
let failStop = FakeLaunchd(refreshed.services[0]); failStop.refuse = true
var moveCalls = 0
let failed = TrashService.moveToTrash(refreshed.items,journal:failureJournal,trashRoot:trash,move:{ _ in
    moveCalls += 1; return nil
},serviceRunner:failStop.run)
expect(moveCalls == 0 && failed.trashed.isEmpty && failed.failed.count == refreshed.items.count, "stop failure prevents every selected file move")
let failureEntries = try failureJournal.listing().entries
expect(failureEntries.contains { $0.status == .planned }, "uncertain stop remains a durable checkpoint")

let freshDenied = FakeLaunchd(refreshed.services[0])
let permission = TrashService.moveToTrash(refreshed.items.filter { $0.url == app.url },journal:journal,trashRoot:trash,
    move:{ _ in throw CocoaError(.fileWriteNoPermission) },serviceRunner:freshDenied.run)
expect(permission.needsAdmin.count == 1 && permission.trashed.isEmpty, "file permission refusal preserves explicit administrator retry")
expect(fm.fileExists(atPath:app.url.path), "permission-refused application stays in place")
expect(SafetyGuard.reason(URL(fileURLWithPath:"/System/Applications/Finder.app")) != nil, "system paths stay protected")
expect(SafetyGuard.reason(URL(fileURLWithPath:"/Library/LaunchDaemons/com.apple.test.plist")) != nil, "administrator cannot bypass shared-system gate")
if ProcessInfo.processInfo.environment["SWEEPLY_UNINSTALL_SERVICE_REAL"] == "1" {
    // A separate unique launchd label and generated binary. No system or user app.
    let nativeApp = try makeApp("NativeServiceFixture", id:"test.sweeply.native.fixture")
    let binary = nativeApp.url.appendingPathComponent("Contents/MacOS/helper")
    let compiler = Process()
    compiler.executableURL = URL(fileURLWithPath:"/usr/bin/clang")
    compiler.arguments = ["Tests/UninstallServiceNative/burner.c", "-o", binary.path]
    try compiler.run(); compiler.waitUntilExit()
    guard compiler.terminationStatus == 0 else { fatalError("fixture compiler failed") }
    let label = "test.sweeply.fixture." + UUID().uuidString.lowercased()
    let nativePlist = agents.appendingPathComponent(label + ".plist")
    try plist(["Label":label, "ProgramArguments":[binary.path],"RunAtLoad":true,"KeepAlive":true,
               "AssociatedBundleIdentifiers":[nativeApp.bundleID]],nativePlist)
    let domain = "gui/\(getuid())"
    // Cleanup only our unique label, even if a validation fails.
    defer { _ = UninstallServices.runCommand(["bootout",domain,nativePlist.path]) }
    let bootstrap = UninstallServices.runCommand(["bootstrap",domain,nativePlist.path])
    expect(bootstrap?.status == 0, "REAL unique fixture registration succeeds")
    let metadata = try ApplicationInventory.metadata(nativeApp.url)!
    var nativeScan = UninstallServices.inspect(owner:metadata,roots:[.init(url:agents,scope:.user)],context:ScanContext())
    expect(nativeScan.services.count == 1 && nativeScan.services[0].canStop, "REAL service is attributed to its exact fixture executable")
    let nativeService = nativeScan.services[0]
    var job: LaunchctlResult?
    for _ in 0..<40 {
        job = UninstallServices.runCommand(["print",domain + "/" + label])
        if let output = job?.output, UninstallServices.registeredPath(output,key:"pid") != nil { break }
        Thread.sleep(forTimeInterval:0.05)
    }
    expect(job?.status == 0 && UninstallServices.registeredPath(job?.output ?? "",key:"pid") != nil, "REAL fixture process started")
    let reason = UninstallServices.stop(nativeService,runner:UninstallServices.runCommand)
    if let reason { print("REAL refusal: " + reason) }
    expect(reason == nil, "REAL bootout verifies registration and process exit")
    expect(UninstallServices.absent(nativeService,runner:UninstallServices.runCommand), "REAL only the synthetic service is unregistered")
    nativeScan = UninstallServices.inspect(owner:metadata,roots:[.init(url:agents,scope:.user)],context:ScanContext())
    expect(nativeScan.services.count == 1, "REAL stopped service file remains for separate reviewed Trash action")
}
let ancestorPlan = scan()
let ancestor = CleanItem(url:apps,size:0)
let ancestorGate = FakeLaunchd(ancestorPlan.services[0]); ancestorGate.refuse = true
let ancestorResult = TrashService.moveToTrash([ancestor] + ancestorPlan.items.filter { $0.url == app.url },
    journal:journal,trashRoot:trash,move:{ _ in fatalError("ancestor bypassed service gate") },serviceRunner:ancestorGate.run)
expect(ancestorResult.trashed.isEmpty && ancestorResult.failed.count == 1, "ancestor normalization cannot bypass a child's service refusal")
let partialPlan = scan()
let partialGate = FakeLaunchd(partialPlan.services[0])
let partialJournal = OperationJournal(directory:root.appendingPathComponent("partial-history"))
let choices = partialPlan.items.filter { $0.url.path == cache.path || $0.url == serviceURL }
let partial = TrashService.moveToTrash(choices,journal:partialJournal,trashRoot:trash,move:{ source in
    if source.path == cache.path { throw CocoaError(.fileWriteUnknown) }
    let dest = trash.appendingPathComponent("partial-" + source.lastPathComponent)
    try fm.moveItem(at:source,to:dest)
    return dest
},serviceRunner:partialGate.run)
expect(partial.trashed.count == 1 && partial.failed.count == 1, "mixed file outcomes remain a truthful partial batch")
let movedRecord = try partialJournal.listing().entries.first { $0.status == .moved }!
try Data("existing name".utf8).write(to:serviceURL)
let restoredWithConflict = try partialJournal.restore(movedRecord.id,trashRoot:trash)
expect(restoredWithConflict.path != serviceURL.path && fm.fileExists(atPath:serviceURL.path),
       "service file restore preserves an existing same-name file")
let declaredApp = try makeApp("DeclaredHelperFixture",id:"test.sweeply.declared")
let helperLabel = "test.sweeply.privilegedhelper"
try plist(["CFBundleIdentifier":declaredApp.bundleID,"SMPrivilegedExecutables":[helperLabel:"identifier test.sweeply.privilegedhelper"]],
    declaredApp.url.appendingPathComponent("Contents/Info.plist"))
let externalHelper = root.appendingPathComponent("PrivilegedHelperTools/helper")
try fm.createDirectory(at:externalHelper.deletingLastPathComponent(),withIntermediateDirectories:true)
try Data("external shared helper".utf8).write(to:externalHelper)
let declaredPlist = systemAgents.appendingPathComponent(helperLabel + ".plist")
try plist(["Label":helperLabel,"Program":externalHelper.path],declaredPlist)
let declaredMetadata = try ApplicationInventory.metadata(declaredApp.url)!
let declaredReport = UninstallServices.inspect(owner:declaredMetadata,roots:roots,context:ScanContext())
expect(declaredReport.services.contains { $0.label == helperLabel && !$0.canStop },
    "declared privileged helper discovered without assuming exclusive ownership")
expect(declaredReport.observations.contains { $0.url.path == externalHelper.path },
    "external helper is visible and protected even without an association key")
var initialResult = TrashResult()
initialResult.trashed = [cache]; initialResult.freed = 12
initialResult.failed = [(support,"preserved")]
initialResult.uncertain = [(nameOnly,"uncertain")]
initialResult.warnings = ["service stopped, not re-registered on restore"]
initialResult.needsAdmin = [oldApp]
var retryResult = TrashResult()
retryResult.trashed = [app.url]; retryResult.freed = 20
let combinedResult = initialResult.completingAdministratorRetry(with:retryResult)
expect(combinedResult.trashed.count == 2 && combinedResult.freed == 32,
    "administrator retry preserves earlier confirmed counts")
expect(combinedResult.failed.count == 1 && combinedResult.uncertain.count == 1 && combinedResult.warnings.count == 1,
    "administrator retry preserves partial failures and service warnings")
expect(combinedResult.needsAdmin.isEmpty, "resolved administrator items are not offered again")
let runningOwnerGate = FakeLaunchd(service)
let runningOwner = UninstallServices.prepare(plan.items,journal:journal,runner:runningOwnerGate.run,runningBundles:{[app.url]})
expect(runningOwner.blocked[app.url.path] != nil && runningOwnerGate.bootouts == 0,
    "running app is refused before any service action")
print("\(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
