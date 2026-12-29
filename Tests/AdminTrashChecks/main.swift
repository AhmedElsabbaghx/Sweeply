// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

if AdminTrash.runWorkerIfRequested() { exit(0) }
var checks = 0, failures = 0
func expect(_ condition: Bool, _ name: String) { checks += 1; if condition { print("PASS", name) } else { failures += 1; print("FAIL", name) } }
func refused(_ name: String, _ body: () throws -> Void) { do { try body(); expect(false, name) } catch { expect(true, name) } }
let fm = FileManager.default
let root = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".admin-fixture-" + UUID().uuidString)
try fm.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: root) }
let home = root.appendingPathComponent("home"), parent = root.appendingPathComponent("vendor"), trash = home.appendingPathComponent(".Trash")
try fm.createDirectory(at: trash, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
try fm.createDirectory(at: parent, withIntermediateDirectories: true)
let app = parent.appendingPathComponent("Fixture's $(touch NEVER)\nتجربة.app")
try fm.createDirectory(at: app, withIntermediateDirectories: true)
try Data("owned fixture".utf8).write(to: app.appendingPathComponent("contents"))
func request(_ item: CleanItem, destination: URL? = nil, restoring: Bool = false, exclusions: ExclusionPolicy = .init(urls: [])) throws -> AdminTrash.Request {
 .init(uid: getuid(), home: home, item: item, selection: [item], destination: destination ?? trash.appendingPathComponent(item.name), restoring: restoring, exclusions: exclusions, preferences: root.appendingPathComponent("missing.plist"), preferencesSnapshot: nil, parent: try FileSnapshot.read(parent), trash: try FileSnapshot.read(trash))
}
let item = CleanItem(url: app, size: 13), r = try request(item)
// Low-level exclusive transfer is deliberately exercised without authorization/root and only
// inside this generated root. The actual production worker requires root and validates policy.
let occupied = trash.appendingPathComponent(item.name)
try Data("keep existing".utf8).write(to: occupied)
let moved = try AdminTrash.transfer(r)
expect(moved != occupied && moved.deletingLastPathComponent().path == trash.path, "conflict chooses a distinct direct Trash child")
expect(try Data(contentsOf: occupied) == Data("keep existing".utf8), "conflict preserves existing bytes")
expect(item.snapshot!.matchesTrashItem(moved), "transfer preserves inode/type/content metadata")
expect(!fm.fileExists(atPath: app.path), "source is absent after transfer")
let restoreItem = CleanItem(url: moved, size: 13)
let restore = try request(restoreItem, destination: app, restoring: true)
let restored = try AdminTrash.transfer(restore)
expect(restored == app && item.snapshot!.matchesTrashItem(app), "same primitive restores without changing ownership/mode")
let stale = try request(CleanItem(url: app, size: 13))
try Data("edit".utf8).write(to: app.appendingPathComponent("new-child"))
refused("changed directory refuses before move") { _ = try AdminTrash.transfer(stale) }
expect(fm.fileExists(atPath: app.path), "changed directory remains in place")
let fresh = try request(CleanItem(url: app, size: 13))
let hinted = URL(fileURLWithPath: app.path, isDirectory: true)
let unhinted = URL(fileURLWithPath: app.path, isDirectory: false)
expect(AdminTrash.confirms(.init(destination:unhinted,error:nil),destination:hinted,snapshot:fresh.item.snapshot), "restore confirmation accepts a directory URL hint difference")
expect(!AdminTrash.confirms(.init(destination:trash,error:nil),destination:hinted,snapshot:fresh.item.snapshot), "restore confirmation refuses a different destination")
expect(!AdminTrash.confirms(.init(destination:URL(string:"https://invalid.example")!,error:nil),destination:hinted,snapshot:fresh.item.snapshot), "restore confirmation refuses non-file replies")
expect(!AdminTrash.confirms(.init(destination:hinted,error:nil),destination:hinted,snapshot:item.snapshot), "restore confirmation refuses stale restored metadata")
let fd = try AdminTrash.openDirectory(trash)
expect(fcntl(fd, F_GETFL) & O_EXEC == O_EXEC, "directory descriptors request search only, never enumeration")
close(fd)
if geteuid() != 0 {
 refused("unprivileged process cannot request root rename") { _ = try AdminTrash.transfer(fresh, privilegedUID: getuid()) }
 expect(fm.fileExists(atPath: app.path), "failed elevation leaves original in place")
}
let originalTrash = home.appendingPathComponent("old-trash")
try fm.moveItem(at: trash, to: originalTrash)
try fm.createSymbolicLink(at: trash, withDestinationURL: originalTrash)
refused("symlinked Trash refuses at descriptor open") { _ = try AdminTrash.transfer(fresh) }
try fm.removeItem(at: trash); try fm.moveItem(at: originalTrash, to: trash)
let blocked = try request(CleanItem(url: app, size: 13), exclusions: .init(urls: [trash]))
refused("excluded destination refuses") { _ = try AdminTrash.transfer(blocked) }
expect(fm.fileExists(atPath: app.path), "excluded source stays put")
let escaped = AdminTrash.shellQuote("a'\n$(touch NEVER);\\\"b")
expect(escaped == "'a'\\''\n$(touch NEVER);\\\"b'", "shell data is single-quoted including apostrophes and line breaks")
let command = "printf '%s' " + escaped
let proc = Process(), pipe = Pipe(); proc.executableURL = URL(fileURLWithPath: "/bin/sh");proc.arguments = ["-c",command];proc.standardOutput = pipe
try proc.run(); let out = pipe.fileHandleForReading.readDataToEndOfFile();proc.waitUntilExit()
expect(String(data:out,encoding:.utf8)=="a'\n$(touch NEVER);\\\"b", "shell metacharacters roundtrip as data")
expect(!fm.fileExists(atPath: fm.currentDirectoryPath + "/NEVER"), "no injected command executes")
// Production guard always refuses ordinary user-owned apps, system paths and stale identities.
refused("user-owned app is ineligible for administrator move") { try AdminTrash.validate(try AdminTrash.request(item: CleanItem(url:app,size:13), selection:[])) }
try fm.removeItem(at: root)
print("\(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
