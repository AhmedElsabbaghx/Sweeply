// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum ScanCacheKey: String, Codable, Sendable { case junk, large, duplicates }
struct CachedScan<Value: Codable & Sendable>: Codable {
    let schema: Int
    let configuration: String
    let exclusions: [String]
    let report: ScanReport<Value>
}

/// Bounded, atomic snapshots. Restored results are review-only until a new scan.
actor ScanCache {
    static let shared = ScanCache()
    let directory: URL
    private let maximumBytes = 20 * 1024 * 1024
    init(directory: URL = FS.library.appendingPathComponent("Application Support/Sweeply/Scans")) {
        self.directory = directory
    }
    func save<Value: Codable & Sendable>(_ report: ScanReport<Value>, key: ScanCacheKey,
                              configuration: String, exclusions: ExclusionPolicy) throws {
        guard report.outcome != .cancelled else { return }
        guard report.exclusions == exclusions else { throw CocoaError(.fileWriteUnknown) }
        // Each duplicate item repeats the group's peer URLs in Codable. Refuse an
        // already-oversized lower bound before JSONEncoder allocates the whole report.
        // This targets peer amplification; the final encoded-byte limit still applies.
        if let groups = report.value as? [CleanGroup] {
            var remaining = maximumBytes
            for group in groups {
                for item in group.items {
                    guard let proof = item.duplicateProof else { continue }
                    for peer in proof.peers {
                        // An absolute URL encodes at least its string bytes. Relative URLs
                        // can encode their base separately, so count their actual small encoding.
                        let bytes = peer.baseURL == nil ? peer.absoluteString.utf8.count : try JSONEncoder().encode(peer).count
                        guard bytes <= remaining else { throw CocoaError(.fileWriteOutOfSpace) }
                        remaining -= bytes
                    }
                }
            }
        }
        let value = CachedScan(schema: 1, configuration: configuration, exclusions: exclusions.paths, report: report)
        let data = try JSONEncoder().encode(value)
        guard data.count <= maximumBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        try data.write(to: directory.appendingPathComponent(key.rawValue + ".json"), options: .atomic)
    }
    func load<Value: Codable & Sendable>(_ type: Value.Type, key: ScanCacheKey,
                              configuration: String, exclusions: ExclusionPolicy) throws -> ScanReport<Value>? {
        let url = directory.appendingPathComponent(key.rawValue + ".json")
        let attributes: [FileAttributeKey: Any]
        do { attributes = try FileManager.default.attributesOfItem(atPath: url.path) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError { return nil }
        guard (attributes[.size] as? NSNumber)?.intValue ?? Int.max <= maximumBytes,
              attributes[.type] as? FileAttributeType == .typeRegular else { throw CocoaError(.fileReadCorruptFile) }
        let cached = try JSONDecoder().decode(CachedScan<Value>.self, from: Data(contentsOf: url))
        guard cached.schema == 1, cached.configuration == configuration,
              cached.exclusions == exclusions.paths, cached.report.exclusions == exclusions, cached.report.outcome != .cancelled,
              cached.report.finishedAt <= Date() else { return nil }
        return cached.report
    }
}

extension ScanCoordinator where Value: Codable & Sendable {
    func restoreCached(key: ScanCacheKey, configuration: String) async {
        guard !isRunning, report == nil else { return }
        let policy = ExclusionPolicy.current
        let revision = generation
        do {
            if let saved = try await ScanCache.shared.load(Value.self, key: key, configuration: configuration, exclusions: policy),
               generation == revision, policy == .current {
                restore(saved, exclusions: policy)
            }
        } catch { persistenceMessage = AppLanguage.text("تعذرت قراءة النتيجة المحفوظة؛ تقدر تبدأ فحص جديد. ", "Could not read the saved result. You can start a new scan. ") + error.localizedDescription }
    }
    func runCached(key: ScanCacheKey, configuration: String,
                   _ operation: @escaping @Sendable (ScanContext) -> Value) async -> ScanReport<Value> {
        let policy = ExclusionPolicy.current
        let result = await run(exclusions: policy, operation)
        do { try await ScanCache.shared.save(result, key: key, configuration: configuration, exclusions: result.exclusions) }
        catch { persistenceMessage = AppLanguage.text("الفحص متاح حاليًا، لكن تعذر حفظه للجلسة الجاية. ", "The scan is available, but could not be saved for the next session. ") + error.localizedDescription }
        return result
    }
}
