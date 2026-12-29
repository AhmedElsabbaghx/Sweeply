// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
enum FS { static var library: URL { URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("manual-process-checks-library") } }
enum DiskInfo { static func current() -> (total: Int64, free: Int64) { (100, 50) } }
