// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation

let root = FileManager.default.temporaryDirectory.appendingPathComponent("sweeply-hosts-checks-" + UUID().uuidString)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)

let before = root.appendingPathComponent("before")
let after = root.appendingPathComponent("after")
var checks = 0
var failures = 0
func check(_ condition: Bool, _ label: String) {
    checks += 1
    if !condition {
        failures += 1
        print("FAIL: \(label)")
    }
}

let old = Data("# baseline\r\n127.0.0.1 localhost\r\n192.0.2.2 old.example\r\n192.0.2.1 duplicate.example\r\n192.0.2.1 duplicate.example\r\n".utf8)
let new = Data("  # changed comment\n\t \n192.0.2.1 duplicate.example\n127.0.0.1 localhost\n192.0.2.3 new.example # note\n".utf8)
try old.write(to: before)
try new.write(to: after)
let comparison = try HostsComparison.compare(before: before, after: after)
check(comparison.added.count == 1 && comparison.added.preview == ["192.0.2.3 new.example # note"], "only the exact added line is shown")
check(comparison.removed.count == 2 && comparison.removed.preview == ["192.0.2.2 old.example", "192.0.2.1 duplicate.example"], "one removed duplicate is retained in the diff")
let savedOld = try Data(contentsOf: before)
let savedNew = try Data(contentsOf: after)
check(savedOld == old && savedNew == new, "the comparison leaves both inputs byte-identical")
let identical = try HostsComparison.compare(before: before, after: before)
check(identical.added.count == 0 && identical.removed.count == 0, "identical snapshots give an empty result")

let symlink = root.appendingPathComponent("symlink")
try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: after)
let pipe = root.appendingPathComponent("fifo")
guard mkfifo(pipe.path, 0o600) == 0 else { throw POSIXError(.EIO) }
for (url, description) in [(symlink, "symlink"), (pipe, "named pipe"), (root, "directory")] {
    do {
        _ = try HostsComparison.compare(before: before, after: url)
        check(false, "\(description) rejected")
    } catch HostsComparison.ReadError.unreadable {
        check(true, "\(description) rejected")
    }
}

try Data(repeating: 65, count: HostsComparison.maximumBytes + 1).write(to: after)
do {
    _ = try HostsComparison.compare(before: before, after: after)
    check(false, "oversize snapshot rejected")
} catch HostsComparison.ReadError.tooLarge {
    check(true, "oversize snapshot rejected")
}
try Data([0xff]).write(to: after)
do {
    _ = try HostsComparison.compare(before: before, after: after)
    check(false, "invalid UTF-8 rejected")
} catch HostsComparison.ReadError.invalidText {
    check(true, "invalid UTF-8 rejected")
}
try Data("192.0.2.5 example.test\u{202e}x".utf8).write(to: after)
do {
    _ = try HostsComparison.compare(before: before, after: after)
    check(false, "directional overrides rejected")
} catch HostsComparison.ReadError.invalidText {
    check(true, "directional overrides rejected")
}
let count = HostsComparison.previewLimit + 7
try Data((0..<count).map { "192.0.2.1 fixture-\($0).example" }.joined(separator: "\n").utf8).write(to: after)
let bounded = try HostsComparison.compare(before: before, after: after)
check(bounded.added.count == count && bounded.added.preview.count == HostsComparison.previewLimit, "preview cap preserves exact total")

print("Hosts comparison: \(checks) checks, \(failures) failures")
try FileManager.default.removeItem(at: root)
exit(failures == 0 ? 0 : 1)
