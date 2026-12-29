// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

// Read-only benchmark; use only owned synthetic homes, separate process per measured run.
let home = URL(fileURLWithPath: CommandLine.arguments[1])
let context = ScanContext()
let started = ProcessInfo.processInfo.systemUptime
let report = BrowserCacheScanner.scan(context: context,
    environment: .init(home: home, isInstalled: { _ in false }, runningBundleIDs: { [] }, actionReason: { _ in nil }))
let elapsed = ProcessInfo.processInfo.systemUptime - started
var usage = rusage()
getrusage(RUSAGE_SELF, &usage)
let object: [String: Any] = ["wallSeconds": elapsed, "peakRSSBytes": usage.ru_maxrss,
    "inspected": context.snapshot.inspected, "items": report.items.count,
    "bytes": report.items.reduce(Int64(0)) { $0 + $1.size }, "limitReached": report.workLimitReached,
    "chromePartial": report.browsers.first { $0.browser.id == "chrome" }?.status == .partial]
let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
print(String(decoding: data, as: UTF8.self))
