import SwiftUI

/// Replaces inert cleanup controls only for restored review-only results.
/// Starts the existing read-only scan; never changes selection or execution eligibility.
struct SavedResultActionBar: View {
    let rescan: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) { explanation; Spacer(minLength: 12); rescanButton }
            VStack(alignment: .leading, spacing: 12) { explanation; rescanButton }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.secondary.opacity(0.25)))
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("الاختيار مقفول لحد فحص جديد", systemImage: "lock.circle")
                .font(.headline)
            Text("دي نتيجة محفوظة والملفات ممكن تكون اتغيّرت. بعد الفحص تقدر تراجع العناصر المتاحة وتختار؛ مفيش نقل تلقائي للسلة.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var rescanButton: some View {
        Button(action: rescan) {
            Label("افحص من جديد عشان تختار", systemImage: "arrow.clockwise")
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.borderedProminent).controlSize(.large)
        .accessibilityHint("بيبدأ فحص جديد فقط، من غير اختيار أو نقل ملفات تلقائيًا.")
    }
}
