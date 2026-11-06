import Foundation

// The checks never use the shared log location; this keeps the scan engine out of the build.
enum FS {
    static var library: URL { URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("runaway-checks-library") }
}
