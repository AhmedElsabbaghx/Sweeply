// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

// Optional bounded before/after experiment on 512 generated files only.
@main struct Benchmark {
    static func legacy(_ root: URL) throws -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        let fm = FileManager.default
        var total: Int64 = 0
        let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: Array(keys))!
        while let file = enumerator.nextObject() as? URL {
            let values = try file.resourceValues(forKeys: keys)
            if values.isRegularFile == true, values.isSymbolicLink != true {
                total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
            }
        }
        return total
    }
    static func main() async throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/cache-benchmark-" + UUID().uuidString).resolvingSymlinksInPath()
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for i in 0..<512 { try Data(repeating: 7, count: 4096).write(to: root.appendingPathComponent("file-\(i)")) }
        var rows = [[String: Any]]()
        var expected: Int64?
        for mode in ["legacy", "paced", "paced", "legacy"] {
            let start = ProcessInfo.processInfo.systemUptime
            let cpu = clock()
            let bytes: Int64?
            if mode == "legacy" { bytes = try legacy(root) }
            else { bytes = await BackgroundCacheSizer.read(root) }
            let wall = ProcessInfo.processInfo.systemUptime - start
            let used = Double(clock() - cpu) / Double(CLOCKS_PER_SEC)
            guard let bytes else { fatalError("Unexpected incomplete synthetic read") }
            if let expected { guard bytes == expected else { fatalError("Totals differ") } }
            else { expected = bytes }
            rows.append(["mode": mode, "files": 512, "bytes": bytes, "wallSeconds": wall, "processCPUSeconds": used, "averageOneCoreCPUPercent": used / wall * 100])
        }
        print(String(decoding: try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
    }
}
