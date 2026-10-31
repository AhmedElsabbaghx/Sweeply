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
        } catch { persistenceMessage = "تعذرت قراءة النتيجة المحفوظة؛ تقدر تبدأ فحص جديد. " + error.localizedDescription }
    }
    func runCached(key: ScanCacheKey, configuration: String,
                   _ operation: @escaping @Sendable (ScanContext) -> Value) async -> ScanReport<Value> {
        let policy = ExclusionPolicy.current
        let result = await run(exclusions: policy, operation)
        do { try await ScanCache.shared.save(result, key: key, configuration: configuration, exclusions: result.exclusions) }
        catch { persistenceMessage = "الفحص متاح حاليًا، لكن تعذر حفظه للجلسة الجاية. " + error.localizedDescription }
        return result
    }
}
