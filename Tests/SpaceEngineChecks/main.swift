// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

// Compiled with the Core sources by test-space-engine.sh. Works only inside its own temporary fixture folder.
var failures = 0, checks = 0
func expect(_ condition: Bool, _ name: String) {
    checks += 1
    if condition { print("PASS \(name)") } else { failures += 1; print("FAIL \(name)") }
}

let fm = FileManager.default
let base = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sweeply-space-\(UUID().uuidString)").resolvingSymlinksInPath()
try fm.createDirectory(at: base, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: base) }

func folder(_ name: String, in parent: URL = base) -> URL {
    let url = parent.appendingPathComponent(name)
    try? fm.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
func file(_ name: String, in parent: URL, bytes: Int = 8192) {
    fm.createFile(atPath: parent.appendingPathComponent(name).path, contents: Data(repeating: 7, count: bytes))
}
func scan(_ url: URL, exclusions: [URL] = [], limits: SpaceLimits = .init()) -> (SpaceListing, ScanReport<Int>) {
    let context = ScanContext(exclusions: .init(urls: exclusions))
    let listing = SpaceScanner.scanListing(url, context: context, limits: limits)
    return (listing, ScanReport(value: listing.entries.count, context: context))
}
func entry(_ listing: SpaceListing, _ name: String) -> SpaceEntry? { listing.entries.first { $0.url.lastPathComponent == name } }

// Normal folder: sizes agree with the app's other measurement.
let normal = folder("normal")
let inner = folder("a/b/c", in: normal)
for index in 0..<20 { file("f\(index)", in: inner, bytes: 5000 + index * 4096) }
file("top.bin", in: normal, bytes: 123_456)
let normalResult = scan(normal)
expect(normalResult.1.outcome == .completed, "A readable folder completes")
expect(normalResult.0.entries.count == 2, "Direct children are listed")
expect(entry(normalResult.0, "a")?.size == FS.size(of: normal.appendingPathComponent("a")), "Folder size matches the existing measurement")
expect(entry(normalResult.0, "top.bin")?.size == FS.size(of: normal.appendingPathComponent("top.bin")), "File size matches the existing measurement")
expect(normalResult.0.entries.first?.size ?? 0 >= normalResult.0.entries.last?.size ?? 0, "Entries are sorted largest first")
expect(normalResult.0.entries.allSatisfy { $0.item.snapshot != nil && !$0.item.recommended }, "Fresh entries keep identity and are never preselected")
expect(entry(normalResult.0, "a")?.isDirectory == true && entry(normalResult.0, "top.bin")?.isDirectory == false, "Folders and files are told apart")

// Extended data must not make the map smaller than the rest of the app reports.
let forked = folder("forked")
let forkedInner = folder("in", in: forked)
file("data.bin", in: forkedInner, bytes: 4096)
let forkPath = forkedInner.appendingPathComponent("data.bin").path
let forkBytes = [UInt8](repeating: 1, count: 300_000)
expect(setxattr(forkPath, "com.apple.ResourceFork", forkBytes, forkBytes.count, 0, 0) == 0, "The fixture has a resource fork")
expect(entry(scan(forked).0, "in")?.size == FS.size(of: forkedInner), "A resource fork is measured like the existing measurement")

// Empty and zero.
let empty = folder("empty")
let emptyResult = scan(empty)
expect(emptyResult.0.entries.isEmpty && emptyResult.1.outcome == .completed, "An empty folder completes with no entries")
let zero = folder("zero")
_ = folder("nested/empty", in: zero)
file("none", in: zero, bytes: 0)
let zeroResult = scan(zero)
expect(zeroResult.0.entries.count == 2 && zeroResult.0.entries.allSatisfy { $0.size == 0 && $0.complete }, "Zero sizes are complete, not errors")

// Partial: a denied folder taints its parent and is never offered for review.
let partial = folder("partial")
let holder = folder("holder", in: partial)
file("readable", in: holder)
let denied = folder("denied", in: holder)
chmod(denied.path, 0)
let partialResult = scan(partial)
chmod(denied.path, 0o700)
expect(partialResult.1.outcome == .partial, "A denied subfolder makes the scan partial")
expect(entry(partialResult.0, "holder")?.complete == false, "Its parent is marked partial")
expect(!partialResult.0.trashableIDs.contains(entry(partialResult.0, "holder")?.id ?? ""), "A partial entry cannot be reviewed")
expect(partialResult.1.progress.issues.contains { $0.kind == .permission }, "The denial is reported as a permission issue")
let deniedRoot = folder("denied-root")
chmod(deniedRoot.path, 0)
let deniedRootResult = scan(deniedRoot)
chmod(deniedRoot.path, 0o700)
expect(deniedRootResult.1.outcome == .partial && deniedRootResult.0.entries.isEmpty, "An unreadable root is partial, not empty")
// The context deduplicates issues, so a second failure on the same path must still taint its own folder.
let context = ScanContext()
context.record(denied, error: POSIXError(.EACCES))
chmod(denied.path, 0)
let repeated = SpaceScanner.scanListing(partial, context: context)
chmod(denied.path, 0o700)
expect(entry(repeated, "holder")?.complete == false, "A repeated issue still marks the folder partial")

// Cancelled.
let wide = folder("wide")
for top in 0..<12 {
    let sub = folder("t\(top)", in: wide)
    for index in 0..<400 { file("f\(index)", in: sub, bytes: 0) }
}
let stopped = ScanContext(); stopped.cancel()
expect(SpaceScanner.scanListing(wide, context: stopped).entries.isEmpty, "A cancelled context reads nothing")
var cancelLimits = SpaceLimits(); cancelLimits.concurrentFolders = 1
let midway = ScanContext()
DispatchQueue.global().async { while midway.snapshot.inspected < 300 { usleep(50) }; midway.cancel() }
let midwayListing = SpaceScanner.scanListing(wide, context: midway, limits: cancelLimits)
expect(ScanReport(value: 0, context: midway).outcome == .cancelled, "Cancelling midway is reported as cancelled")
expect(midwayListing.entries.count < 12 && midway.snapshot.inspected < 4812, "Cancelling midway stops the remaining work")
expect(midwayListing.entries.allSatisfy { $0.size == FS.size(of: $0.url) }, "Entries kept after cancelling were fully measured")

// Exclusions, including an alias of the excluded path.
let excludedRoot = folder("excl")
let kept = folder("kept", in: excludedRoot)
let skipped = folder("skipped", in: kept)
file("hidden", in: skipped, bytes: 900_000)
file("hidden-file", in: kept, bytes: 800_000)
file("visible", in: kept)
let plain = FS.size(of: kept.appendingPathComponent("visible"))
expect(entry(scan(excludedRoot, exclusions: [skipped, kept.appendingPathComponent("hidden-file")]).0, "kept")?.size == plain, "Excluded folders and files inside a folder are not counted")
let aliasParent = base.appendingPathComponent("excl-alias")
try fm.createSymbolicLink(at: aliasParent, withDestinationURL: excludedRoot)
expect(entry(scan(aliasParent, exclusions: [skipped]).0, "kept")?.size != nil, "A root reached through an alias can be scanned")
expect((entry(scan(aliasParent, exclusions: [skipped, kept.appendingPathComponent("hidden-file")]).0, "kept")?.size ?? -1) == plain, "Canonical exclusions apply through an aliased root")
expect(scan(excludedRoot, exclusions: [excludedRoot]).0.entries.isEmpty, "An excluded root reads nothing")
let filter = SpaceExclusionFilter(policy: .init(urls: [skipped]), root: aliasParent)
let neighbor = aliasParent.appendingPathComponent("kept/skipped-neighbor").path
expect(!filter.excludes(neighbor) && filter.excludes(aliasParent.appendingPathComponent("kept/skipped/x").path), "Exclusion matching respects path boundaries")
expect(ExclusionPolicy(urls: [skipped]).excludes(URL(fileURLWithPath: neighbor)) == filter.excludes(neighbor), "The fast filter agrees with the shared policy")

// Links.
let links = folder("links")
let linked = folder("linked", in: links)
file("original", in: linked, bytes: 200_000)
try fm.linkItem(at: linked.appendingPathComponent("original"), to: linked.appendingPathComponent("second"))
try fm.createSymbolicLink(at: linked.appendingPathComponent("symlink"), withDestinationURL: normal)
try fm.createSymbolicLink(at: links.appendingPathComponent("top-symlink"), withDestinationURL: normal)
let linksResult = scan(links)
expect(entry(linksResult.0, "linked")?.size == FS.allocated(linked.appendingPathComponent("original")), "A hard link inside a folder counts once and symlinks are not followed")
expect(entry(linksResult.0, "top-symlink") == nil, "A direct symlink is not listed")

// Long names.
let longNames = folder("long")
let longArabic = String(repeating: "مساحة", count: 25) + ".bin"
let longFolder = folder(String(repeating: "a", count: 250), in: longNames)
file(longArabic, in: longFolder)
file(longArabic, in: longNames)
let longResult = scan(longNames)
expect(longResult.1.outcome == .completed && longResult.0.entries.count == 2, "Long Arabic and English names are read")
expect(longResult.0.entries.allSatisfy { $0.size > 0 } && fm.fileExists(atPath: entry(longResult.0, longArabic)?.url.path ?? ""), "Long names keep a working path")

// Deep nesting past common descriptor limits.
var deepest = folder("deep")
let deepRoot = deepest
for level in 0..<200 { deepest = folder("d\(level % 10)", in: deepest) }
file("end", in: deepest)
let deepResult = scan(deepRoot)
expect(deepResult.1.outcome == .completed && deepResult.0.entries.first?.size ?? 0 > 0, "Very deep folders are measured")

// Dense folders stay bounded with exact totals.
let dense = folder("dense")
for index in 0..<300 { file("n\(index)", in: dense, bytes: 4096 * (index % 5 + 1)) }
var denseLimits = SpaceLimits(); denseLimits.keptEntries = 50
let denseResult = scan(dense, limits: denseLimits)
let denseAll = scan(dense).0
expect(denseResult.0.entries.count == 50 && denseResult.0.omittedCount == 250, "A dense folder keeps a bounded list and counts the rest")
expect(denseResult.0.entries.reduce(0) { $0 + $1.size } + denseResult.0.omittedSize == denseAll.entries.reduce(0) { $0 + $1.size }, "Nothing is lost from the measured total")
expect(denseResult.0.entries.last?.size ?? 0 >= denseAll.entries.map(\.size).sorted(by: >)[49], "The largest items are the ones kept")
let pinned = folder("pinned")
for index in 0..<20 { file("big\(index)", in: pinned, bytes: 500_000) }
let pinnedHolder = folder("small-partial", in: pinned)
let pinnedDenied = folder("no", in: pinnedHolder)
chmod(pinnedDenied.path, 0)
var pinnedLimits = SpaceLimits(); pinnedLimits.keptEntries = 3
let pinnedResult = scan(pinned, limits: pinnedLimits)
chmod(pinnedDenied.path, 0o700)
expect(entry(pinnedResult.0, "small-partial")?.complete == false, "A small partial item is not hidden by the limit")

// Work limit.
var workLimits = SpaceLimits(); workLimits.visited = 300; workLimits.concurrentFolders = 1
let limited = scan(wide, limits: workLimits)
expect(limited.0.workLimitReached && limited.1.outcome == .partial, "Reaching the work limit is partial")
expect(limited.1.progress.inspected < 4000, "The work limit stops the walk")
expect(limited.0.entries.allSatisfy { !$0.complete || $0.size == FS.size(of: $0.url) }, "Entries called complete were fully measured")

// Previews and reuse.
let tree = folder("tree")
let branch = folder("branch", in: tree)
let leaf = folder("leaf", in: branch)
file("x", in: leaf, bytes: 70_000)
file("y", in: branch, bytes: 30_000)
let app = folder("Thing.app/Contents", in: tree)
file("z", in: app)
let treeResult = scan(tree).0
let policy = ExclusionPolicy(urls: [])
expect(treeResult.previews[branch.path]?.first { $0.name == "leaf" }?.size == FS.size(of: leaf), "A folder's previews carry measured subtree sizes")
expect(treeResult.previews[branch.path]?.first { $0.name == "y" }?.isDirectory == false, "Previews tell files from folders")
expect(entry(treeResult, "Thing.app")?.isDirectory == false, "A package is not browsed as a folder")
expect(treeResult.previews[tree.appendingPathComponent("Thing.app").path] == nil, "A package has no previews")
var tight = SpaceLimits(); tight.previewsPerFolder = 1
expect(scan(tree, limits: tight).0.previews[branch.path] == nil, "Too many children means no preview, never a truncated one")

var cache = SpaceResultCache()
let start = Date()
cache.store(treeResult, policy: policy, now: start)
let reused = cache.lookup(branch, policy: policy, now: start.addingTimeInterval(5))
expect(reused?.entries.count == 2 && reused?.age == 5, "Drilling in can reuse measured previews")
expect(reused?.entries.allSatisfy(\.isReused) == true, "Previews are marked as reused")
expect(cache.lookup(tree, policy: policy, now: start)?.entries.allSatisfy(\.isReused) == true, "A reused direct listing is marked too")
expect(treeResult.entries.allSatisfy { !$0.isReused }, "Fresh entries are not marked as reused")
expect(cache.lookup(branch, policy: policy, now: start.addingTimeInterval(601)) == nil, "Old results expire")
cache.store(treeResult, policy: policy, now: start)
expect(cache.lookup(branch, policy: policy, now: start.addingTimeInterval(-5)) == nil, "A future timestamp is not trusted")
cache.store(treeResult, policy: policy, now: start)
expect(cache.lookup(tree, policy: .init(urls: [branch]), now: start) == nil && cache.folderCount == 0, "Changing exclusions clears every result")
var small = SpaceResultCache(); small.maxFolders = 2
for index in 0..<4 {
    var listing = SpaceListing(directory: base.appendingPathComponent("c\(index)"))
    listing.previews = [:]
    small.store(listing, policy: policy, now: start)
}
expect(small.folderCount == 2 && small.lookup(base.appendingPathComponent("c0"), policy: policy, now: start) == nil, "The cache is bounded")

// Integration regressions: cache identity must remain unusable even outside the view's review filter.
cache.store(treeResult, policy: policy, now: start)
let cachedItems = cache.lookup(branch, policy: policy, now: start)?.entries.map(\.item) ?? []
expect(!cachedItems.isEmpty && cachedItems.allSatisfy { $0.snapshot == nil }, "Reused entries never manufacture fresh execution identities")
expect(cachedItems.allSatisfy { FileActionValidator.reason($0, selection: cachedItems) != nil }, "The executor refuses every display-only cached item")
var moveAttempts = 0
let cacheMove = TrashService.moveToTrash(cachedItems, journal: OperationJournal(directory: base.appendingPathComponent("cache-journal")), move: { _ in moveAttempts += 1; return nil })
expect(moveAttempts == 0 && cacheMove.trashed.isEmpty, "Cached items cannot reach a mover even if handed directly to execution")

// Joining an aliased filesystem root must not introduce a double slash and bypass exclusions.
let filesystemAlias = base.appendingPathComponent("filesystem-root-alias")
try fm.createSymbolicLink(at: filesystemAlias, withDestinationURL: URL(fileURLWithPath: "/"))
let rootFilter = SpaceExclusionFilter(policy: .init(urls: [URL(fileURLWithPath: "/Users")]), root: filesystemAlias)
expect(rootFilter.excludes(filesystemAlias.appendingPathComponent("Users/hidden").path), "Canonical root exclusions work through a filesystem-root alias")
expect(!rootFilter.excludes(filesystemAlias.appendingPathComponent("Users-neighbor/file").path), "Canonical root alias matching keeps component boundaries")

// Every encountered directory entry consumes the work budget, even if excluded or a symlink.
let symlinkOnly = folder("symlink-budget")
let individuallyExcluded = folder("excluded-budget")
var excludedNames: [URL] = []
for index in 0..<100 {
    try fm.createSymbolicLink(at: symlinkOnly.appendingPathComponent("s\(index)"), withDestinationURL: normal)
    file("x\(index)", in: individuallyExcluded, bytes: 0)
    excludedNames.append(individuallyExcluded.appendingPathComponent("x\(index)"))
}
var tinyWork = SpaceLimits(); tinyWork.visited = 5
let linkBudget = scan(symlinkOnly, limits: tinyWork)
expect(linkBudget.0.workLimitReached && linkBudget.1.outcome == .partial && linkBudget.1.progress.inspected <= 6, "Symlink-only folders respect the enumeration budget")
let excludeBudget = scan(individuallyExcluded, exclusions: excludedNames, limits: tinyWork)
expect(excludeBudget.0.workLimitReached && excludeBudget.1.outcome == .partial && excludeBudget.1.progress.inspected <= 6, "Excluded entries also consume the enumeration budget")
expect(linksResult.0.previews[linked.path]?.contains { $0.name == "symlink" } != true, "Display previews omit physical-walk symlinks too")

var noLinkTracking = SpaceLimits(); noLinkTracking.hardLinks = 0
let limitedLinks = scan(links, limits: noLinkTracking)
expect(limitedLinks.1.outcome == .partial && entry(limitedLinks.0, "linked")?.complete == false, "A hard-link tracking ceiling produces a partial lower bound")
expect(entry(limitedLinks.0, "linked")?.size == 0 && limitedLinks.0.trashableIDs.isEmpty, "Untracked hard links are not double-counted or reviewable")
let directLinks = folder("direct-links")
file("one", in: directLinks)
try fm.linkItem(at: directLinks.appendingPathComponent("one"), to: directLinks.appendingPathComponent("two"))
let limitedDirectLinks = scan(directLinks, limits: noLinkTracking)
expect(limitedDirectLinks.1.outcome == .partial && limitedDirectLinks.0.entries.allSatisfy { !$0.complete && $0.size == 0 }, "Direct hard-link limits also stay partial and preserve lower bounds")

let packageRoot = folder("package-preview")
let packageParent = folder("outer", in: packageRoot)
let package = folder("Nested.app/Contents", in: packageParent)
file("data", in: package)
let packageListing = scan(packageRoot).0
var packageCache = SpaceResultCache(); packageCache.store(packageListing, policy: policy, now: start)
expect(packageListing.previews[packageParent.path]?.first { $0.name == "Nested.app" }?.isDirectory == false, "Preview package classification is captured on the scanner worker")
try fm.removeItem(at: packageParent.appendingPathComponent("Nested.app"))
expect(packageCache.lookup(packageParent, policy: policy, now: start)?.entries.first?.isDirectory == false, "Reused package type does not depend on rereading a stale filesystem path")

print("\(checks) checks, \(failures) failures")
if failures > 0 { try? fm.removeItem(at: base); exit(1) }
