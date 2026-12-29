// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

// The checks never use the shared log location; this keeps the scan engine out of the build.
enum FS {
    static var library: URL { URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("runaway-checks-library") }
}
