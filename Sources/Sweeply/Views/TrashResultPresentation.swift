import Foundation

/// Describe the executor's actual outcome; journal warnings do not undo a successful move.
enum TrashResultPresentation {
    static func title(for result: TrashResult) -> String {
        if !result.trashed.isEmpty {
            if !result.failed.isEmpty || !result.needsAdmin.isEmpty || !result.uncertain.isEmpty { return "اتنقل جزء من العناصر" }
            return result.warnings.isEmpty ? "اتنقلوا للسلة" : "اتنقلوا للسلة مع تحذير"
        }
        if !result.uncertain.isEmpty { return "نتيجة النقل غير مؤكدة" }
        if !result.needsAdmin.isEmpty {
            return result.failed.isEmpty ? "النقل محتاج موافقتك" : "فيه عناصر متنقلتش"
        }
        return result.failed.isEmpty ? "مفيش عناصر اتنقلت" : "النقل متنفّذش"
    }
}
