// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

var checks = 0, failures = 0
func expect(_ value: Bool, _ title: String) {
    checks += 1
    if value { print("PASS \(title)") } else { failures += 1; print("FAIL \(title)") }
}
let fm = FileManager.default
let home = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".test-browser-io-\(UUID().uuidString)")
try fm.createDirectory(at: home, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: home) }
func write(_ path: String, _ data: Data = Data("valid data".utf8)) throws -> URL {
    let file = home.appendingPathComponent(path)
    try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: file)
    return file
}
func read(_ file: URL, cap: Int = 1024, context: ScanContext = .init(), hooks: BrowserFileIO.Hooks = .init()) -> Result<Data, BrowserFileIO.Failure> {
    BrowserFileIO.readIndex(file, home: home, maxBytes: cap, context: context, hooks: hooks)
}
func failed(_ result: Result<Data, BrowserFileIO.Failure>, _ failure: BrowserFileIO.Failure) -> Bool {
    if case .failure(let actual) = result { return actual == failure }
    return false
}
let normal = try write("normal/index")
expect(try read(normal).get() == Data("valid data".utf8), "Regular bounded index bytes are exact")
expect(try read(normal, cap: 10).get().count == 10, "An index exactly at the byte cap succeeds")
expect(failed(read(normal, cap: 9), .limit), "An oversized index is refused before allocation")
expect(failed(read(normal, cap: -1), .limit), "A negative byte cap cannot become a huge allocation")
expect(failed(read(home.appendingPathComponent("missing")), .missing), "Missing index remains distinct from unreadable")
let empty = try write("empty/index", Data())
expect(try read(empty, cap: 0).get().isEmpty, "Empty file and zero byte cap are supported")
let excluded = ScanContext(exclusions: .init(urls: [normal.deletingLastPathComponent()]))
expect(failed(read(normal, context: excluded), .excluded), "Excluded metadata is never read")
let cancelled = ScanContext(); cancelled.cancel()
expect(failed(read(normal, context: cancelled), .cancelled), "Cancelled index read exits before opening")
let link = home.appendingPathComponent("index-link")
try fm.createSymbolicLink(at: link, withDestinationURL: normal)
expect(failed(read(link), .unsafePath), "Final index symlink is refused")
let parentLink = home.appendingPathComponent("linked-parent")
try fm.createSymbolicLink(at: parentLink, withDestinationURL: normal.deletingLastPathComponent())
expect(failed(read(parentLink.appendingPathComponent("index")), .unsafePath), "Linked index parent is refused")
expect(failed(read(home.deletingLastPathComponent().appendingPathComponent("outside-index")), .unsafePath), "Index path cannot escape its home anchor")
expect(failed(read(normal.deletingLastPathComponent()), .invalidType), "A directory is not an index")
let fifo = home.appendingPathComponent("fifo")
expect(mkfifo(fifo.path, 0o600) == 0, "FIFO fixture created")
expect(failed(read(fifo), .invalidType), "FIFO substitution cannot block an index open")
let locked = try write("locked/index")
try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
expect(failed(read(locked), .io(EACCES)), "Unreadable index is not mistaken for absent")
try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: locked.path)

let growing = try write("grow/index", Data(repeating: 1, count: 32))
var maximumObserved = 0
let growth = read(growing, cap: 64, hooks: .init(openedIndex: {
    let handle = try! FileHandle(forWritingTo: growing)
    try! handle.seekToEnd(); try! handle.write(contentsOf: Data(repeating: 2, count: 8192)); try! handle.close()
}, readChunk: { maximumObserved = max(maximumObserved, $0) }))
expect(failed(growth, .limit) && maximumObserved == 65, "Post-stat growth reads at most cap plus one byte")
let replacing = try write("replace/index")
let replacement = try write("replace/new", Data("other data".utf8))
let replace = read(replacing, hooks: .init(openedIndex: { try! fm.moveItem(at: replacing, to: replacing.appendingPathExtension("old")); try! fm.moveItem(at: replacement, to: replacing) }))
expect(failed(replace, .changed), "A replaced path cannot validate the old open descriptor")
let switching = try write("switch/index")
let switched = read(switching, hooks: .init(openedIndex: { try! fm.moveItem(at: switching, to: switching.appendingPathExtension("old")); try! fm.createSymbolicLink(at: switching, withDestinationURL: normal) }))
expect(failed(switched, .unsafePath) || failed(switched, .changed), "A symlink substituted after open cannot publish bytes")
let ancestor = try write("ancestor/index")
let oldParent = home.appendingPathComponent("ancestor-old")
let newParent = home.appendingPathComponent("ancestor-new")
try fm.createDirectory(at: newParent, withIntermediateDirectories: true)
try Data("valid data".utf8).write(to: newParent.appendingPathComponent("index"))
let swappedParent = read(ancestor, hooks: .init(openedIndex: {
    try! fm.moveItem(at: ancestor.deletingLastPathComponent(), to: oldParent)
    try! fm.createSymbolicLink(at: ancestor.deletingLastPathComponent(), withDestinationURL: newParent)
}))
expect(failed(swappedParent, .unsafePath), "Parent replacement after open cannot redirect a verified read")
let truncating = try write("truncate/index", Data(repeating: 1, count: 90_000))
var truncated = false
let truncation = read(truncating, cap: 100_000, hooks: .init(readChunk: { _ in
    if !truncated { truncated = true; let h = try! FileHandle(forWritingTo: truncating); try! h.truncate(atOffset: 100); try! h.close() }
}))
expect(failed(truncation, .changed), "Truncation during read cannot publish partial index bytes")
let mutating = try write("mutate/index")
let mutation = read(mutating, hooks: .init(openedIndex: {
    usleep(1000)
    let h = try! FileHandle(forWritingTo: mutating); try! h.write(contentsOf: Data("other data".utf8)); try! h.close()
}))
expect(failed(mutation, .changed), "Same-size edit during read is rejected")
let cancelRead = ScanContext()
let cancellation = read(truncating, cap: 100_000, context: cancelRead, hooks: .init(readChunk: { _ in cancelRead.cancel() }))
expect(failed(cancellation, .cancelled), "Cancellation during a chunk read discards data")

let dense = home.appendingPathComponent("dense")
try fm.createDirectory(at: dense, withIntermediateDirectories: true)
for n in (0..<300).reversed() { _ = try write("dense/name-\(String(format: "%03d", n))") }
let budget = BrowserFileIO.Budget(400), context = ScanContext()
var names = BrowserFileIO.Names(limit: 5), retainedMaximum = 0
let discovery = BrowserFileIO.enumerate(dense, home: home, budget: budget, context: context) { entry in
    names.insert(entry.name); retainedMaximum = max(retainedMaximum, names.values.count)
}
expect(discovery == nil && budget.visited == 300, "Dense directory is streamed completely within the budget")
expect(names.values == (0..<5).map { "name-\(String(format: "%03d", $0))" } && retainedMaximum == 5, "Retention is bounded while lexical ordering stays deterministic")
let tinyBudget = BrowserFileIO.Budget(12)
var tinyCount = 0
let tiny = BrowserFileIO.enumerate(dense, home: home, budget: tinyBudget, context: ScanContext()) { _ in tinyCount += 1 }
expect(tiny == .limit && tinyBudget.visited == 12 && tinyCount == 12 && tinyBudget.limitReached, "Discovery stops at the actual entry work cap")
let exactBudget = BrowserFileIO.Budget(300)
expect(BrowserFileIO.enumerate(dense, home: home, budget: exactBudget, context: ScanContext(), visit: { _ in }) == nil && !exactBudget.limitReached, "Exactly-full directory is not falsely reported as truncated")
let zeroBudget = BrowserFileIO.Budget(-1)
expect(BrowserFileIO.enumerate(dense, home: home, budget: zeroBudget, context: ScanContext(), visit: { _ in }) == .limit && zeroBudget.visited == 0, "Nonpositive discovery cap cannot leak entries")
let stopDiscovery = ScanContext()
var callbacks = 0
let stopped = BrowserFileIO.enumerate(dense, home: home, budget: .init(400), context: stopDiscovery,
    hooks: .init(directoryEntry: { _ in callbacks += 1; stopDiscovery.cancel() }), visit: { _ in callbacks += 100 })
expect(stopped == .cancelled && callbacks == 1, "Directory cancellation stops before publishing the next entry")
let changing = home.appendingPathComponent("changing-dir")
_ = try write("changing-dir/first")
var injected = false
let changedDirectory = BrowserFileIO.enumerate(changing, home: home, budget: .init(400), context: .init(),
    hooks: .init(directoryEntry: { _ in if !injected { injected = true; _ = try! write("changing-dir/later") } }), visit: { _ in })
expect(changedDirectory == .changed, "Directory mutation is detected before accepting discovery")
let deniedDirectory = home.appendingPathComponent("denied-dir")
try fm.createDirectory(at: deniedDirectory, withIntermediateDirectories: true)
try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: deniedDirectory.path)
expect(BrowserFileIO.enumerate(deniedDirectory, home: home, budget: .init(400), context: .init(), visit: { _ in }) == .io(EACCES), "Unreadable directory reports failure rather than empty")
try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: deniedDirectory.path)
let excludedDirectory = ScanContext(exclusions: .init(urls: [dense]))
expect(BrowserFileIO.enumerate(dense, home: home, budget: .init(400), context: excludedDirectory, visit: { _ in }) == .excluded, "Excluded directory never yields metadata")
expect(BrowserFileIO.enumerate(parentLink, home: home, budget: .init(400), context: .init(), visit: { _ in }) == .unsafePath, "Directory symlink is not followed")

func fdCount() -> Int { (try? fm.contentsOfDirectory(atPath: "/dev/fd").count) ?? 0 }
let descriptorsBefore = fdCount()
for _ in 0..<60 { _ = read(normal); _ = read(link); _ = BrowserFileIO.enumerate(dense, home: home, budget: .init(1), context: .init(), visit: { _ in }) }
expect(fdCount() <= descriptorsBefore + 1, "Repeated success and early failure close all descriptors")

// exit() skips the defer above.
try? fm.removeItem(at: home)
print("\(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
