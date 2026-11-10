import Foundation

/// Opportunistic health evidence, not the user-requested scan. Bounded work and
/// cooperative pauses keep a large cache from becoming an unbounded startup job.
enum BackgroundCacheSizer {
    struct Limits: Sendable {
        var entries = 20_000
        var seconds: TimeInterval = 30
        var batch = 32
        var pause: TimeInterval = 0.05
    }

    static func read(_ root: URL, limits: Limits = .init(),
                     sleep: @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) async -> Int64? {
        guard limits.entries > 0, limits.seconds > 0, limits.batch > 0,
              limits.pause >= 0, !Task.isCancelled else { return nil }
        let start = ProcessInfo.processInfo.systemUptime
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let original = try? root.resourceValues(forKeys: keys), original.isDirectory == true,
              original.isSymbolicLink != true else { return nil }
        // Enumerate only a real directory; aliases anywhere in its parent chain are refused.
        guard root.standardizedFileURL.path == root.resolvingSymlinksInPath().path else { return nil }
        let fm = FileManager.default
        guard let attributes = try? fm.attributesOfItem(atPath: root.path),
              let inode = attributes[.systemFileNumber] as? NSNumber,
              let device = attributes[.systemNumber] as? NSNumber else { return nil }
        var failed = false
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in failed = true; return false }) else { return nil }
        var visited = 0
        var size: Int64 = 0
        func expired() -> Bool { Task.isCancelled || ProcessInfo.processInfo.systemUptime - start >= limits.seconds }
        while true {
            guard !failed, !expired() else { return nil }
            guard let file = enumerator.nextObject() as? URL else { break }
            visited += 1
            guard visited <= limits.entries else { return nil }
            guard let values = try? file.resourceValues(forKeys: keys) else { return nil }
            if values.isSymbolicLink == true { enumerator.skipDescendants() }
            else if values.isRegularFile == true {
                guard let bytes = values.totalFileAllocatedSize ?? values.fileAllocatedSize, bytes >= 0 else { return nil }
                let sum = size.addingReportingOverflow(Int64(bytes))
                guard !sum.overflow else { return nil }
                size = sum.partialValue
            }
            if visited % limits.batch == 0 {
                do { try await sleep(limits.pause) } catch { return nil }
            }
        }
        guard !failed, !expired(), let current = try? fm.attributesOfItem(atPath: root.path),
              current[.systemFileNumber] as? NSNumber == inode,
              current[.systemNumber] as? NSNumber == device,
              root.standardizedFileURL.path == root.resolvingSymlinksInPath().path else { return nil }
        return size
    }
}
