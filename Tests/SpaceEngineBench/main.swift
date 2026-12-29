// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

// Usage: space-engine-bench <legacy|engine> <folder> [cancel-after-ms] [excluded-path]
// One measurement per process, so peak memory belongs to this run alone.
let args = CommandLine.arguments
let engine = args[1], root = URL(fileURLWithPath: args[2])
let cancelAfter = args.count > 3 ? Int(args[3]) ?? 0 : 0
let excluded = args.count > 4 ? [URL(fileURLWithPath: args[4])] : []
let context = ScanContext(exclusions: .init(urls: excluded))
var cancelledAt: DispatchTime?
if cancelAfter > 0 {
    DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(cancelAfter)) {
        cancelledAt = .now(); context.cancel()
    }
}

/// The 0.7.2 engine, kept here so before and after run under the same conditions.
func legacyScan(_ directory: URL, context: ScanContext) -> [SpaceEntry] {
    var entries: [SpaceEntry] = []
    for url in FS.children(directory, context: context) {
        guard !context.isCancelled else { break }
        context.setPhase("بحسب حجم " + url.lastPathComponent)
        let values: URLResourceValues
        do { values = try url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]) }
        catch { context.record(url, error: error); continue }
        guard values.isSymbolicLink != true else { continue }
        let before = context.snapshot.issueCount
        let identity = try? FileSnapshot.read(url)
        let size = FS.size(of: url, context: context)
        guard !context.isCancelled else { break }
        entries.append(.init(url: url, isDirectory: values.isDirectory == true && values.isPackage != true,
            size: size, item: CleanItem(url: url, size: size, recommended: false, snapshot: identity),
            complete: context.snapshot.issueCount == before))
    }
    return entries.sorted { $0.size > $1.size }
}

let start = DispatchTime.now()
let listing = engine == "legacy" ? nil : SpaceScanner.scanListing(root, context: context)
let entries = listing?.entries ?? legacyScan(root, context: context)
let measuredTotal = entries.reduce(Int64(0)) { $0 + $1.size } + (listing?.omittedSize ?? 0)
let end = DispatchTime.now()
var usage = rusage(); getrusage(RUSAGE_SELF, &usage)
let seconds = { (a: DispatchTime, b: DispatchTime) in Double(b.uptimeNanoseconds &- a.uptimeNanoseconds) / 1e9 }
let cpu = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
print(String(format: "%@ wall=%.3f cpu=%.3f rssMB=%.1f entries=%d total=%lld visited=%d issues=%d cancelLatency=%@",
    engine, seconds(start, end), cpu, Double(usage.ru_maxrss) / 1048576, entries.count,
    measuredTotal, context.snapshot.inspected, context.snapshot.issueCount,
    cancelledAt.map { String(format: "%.3f", seconds($0, end)) } ?? "-"))
