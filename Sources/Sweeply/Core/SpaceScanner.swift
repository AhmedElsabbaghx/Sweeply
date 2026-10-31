import Foundation

struct SpaceEntry: Identifiable, Sendable {
    var id: String { url.standardizedFileURL.path }
    let url: URL
    let isDirectory: Bool
    let size: Int64
    let item: CleanItem
    let complete: Bool
}

enum SpaceScanner {
    static func scan(_ directory: URL, context: ScanContext) -> [SpaceEntry] {
        context.setPhase("بقرأ محتوى " + directory.lastPathComponent)
        var entries: [SpaceEntry] = []
        for url in FS.children(directory, context: context) {
            guard !context.isCancelled else { break }
            context.setPhase("بحسب حجم " + url.lastPathComponent)
            let values: URLResourceValues
            do { values = try url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]) }
            catch { context.record(url, error: error); continue }
            guard values.isSymbolicLink != true else { continue }
            let before = context.snapshot.issueCount
            // Identity is captured before measuring, never manufactured at button-click time.
            let identity = try? FileSnapshot.read(url)
            let size = FS.size(of: url, context: context)
            guard !context.isCancelled else { break }
            let complete = context.snapshot.issueCount == before
            entries.append(.init(url: url, isDirectory: values.isDirectory == true && values.isPackage != true,
                size: size, item: CleanItem(url: url, size: size, recommended: false, snapshot: identity), complete: complete))
        }
        return entries.sorted { $0.size > $1.size }
    }
}
