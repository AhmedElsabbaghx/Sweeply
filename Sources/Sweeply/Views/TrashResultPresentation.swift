// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Describe the executor's actual outcome; journal warnings do not undo a successful move.
enum TrashResultPresentation {
    static func title(for result: TrashResult) -> String {
        if !result.trashed.isEmpty {
            if !result.failed.isEmpty || !result.needsAdmin.isEmpty || !result.uncertain.isEmpty { return AppLanguage.text("اتنقل جزء من العناصر", "Some items moved") }
            return result.warnings.isEmpty ? AppLanguage.text("اتنقلوا للسلة", "Moved to Trash") : AppLanguage.text("اتنقلوا للسلة مع تحذير", "Moved to Trash with a warning")
        }
        if !result.uncertain.isEmpty { return AppLanguage.text("نتيجة النقل غير مؤكدة", "Move outcome uncertain") }
        if !result.needsAdmin.isEmpty {
            return result.failed.isEmpty ? AppLanguage.text("النقل محتاج موافقتك", "Move needs your approval") : AppLanguage.text("فيه عناصر متنقلتش", "Some items did not move")
        }
        return result.failed.isEmpty ? AppLanguage.text("مفيش عناصر اتنقلت", "No items moved") : AppLanguage.text("النقل متنفّذش", "Move did not run")
    }
}
