import Foundation
enum FS { static var library: URL { URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("manual-process-checks-library") } }
enum DiskInfo { static func current() -> (total: Int64, free: Int64) { (100, 50) } }
