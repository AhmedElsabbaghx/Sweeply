import SwiftUI

/// Actual disk allocation, not a health or cleanup score. No idle timer/animation.
struct DiskSpaceVisual: View {
    let reading: DashboardDiskReading
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().stroke(Theme.subtle, lineWidth: 12)
                if let fraction = reading.usedFraction {
                    Circle().trim(from: 0, to: 1 - fraction)
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: fraction)
                }
                VStack(spacing: 6) {
                    Image(systemName: "internaldrive").font(.system(size: 28, weight: .light)).foregroundStyle(Theme.accent)
                    Text(reading.usedFraction == nil ? "غير متاح" : reading.free.bytes)
                        .font(.system(size: 21, weight: .semibold)).monospacedDigit()
                    Text("متاح على القرص").font(.caption).foregroundStyle(Theme.secondaryText)
                }
            }
            .frame(width: 158, height: 158)
            .padding(8)
            Text(reading.usedFraction == nil ? "مقدرناش نقرا مساحة القرص" : "من " + reading.total.bytes)
                .font(.caption).foregroundStyle(Theme.secondaryText).monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reading.usedFraction == nil ? "مساحة القرص غير متاحة" : "متاح على القرص \(reading.free.bytes) من \(reading.total.bytes). القوس يمثل المساحة المتاحة، مش تقدير للتنظيف.")
        .environment(\.layoutDirection, .leftToRight)
    }
}

struct ScanEvidencePill: View {
    let evidence: DashboardEvidence
    var body: some View {
        Label(evidence.title, systemImage: evidence.symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(evidence.needsAttention ? Theme.warningText : Theme.accent)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(evidence.needsAttention ? Theme.warningText.opacity(0.09) : Theme.accent.opacity(0.09), in: Capsule())
    }
}

struct ScanWorkflowStrip: View {
    let evidence: DashboardEvidence
    var body: some View {
        HStack(spacing: 12) {
            step("١", "فحص", active: !evidence.hasCurrentResult)
            Rectangle().fill(Theme.border).frame(height: 1).accessibilityHidden(true)
            step("٢", "مراجعة", active: evidence.hasCurrentResult)
            Rectangle().fill(Theme.border).frame(height: 1).accessibilityHidden(true)
            step("٣", "قرارك", active: false)
        }
        .padding(16)
        .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
    private func step(_ number: String, _ title: String, active: Bool) -> some View {
        HStack(spacing: 7) {
            Text(number).font(.caption.bold()).frame(width: 24, height: 24)
                .background(active ? Theme.accent : Theme.card, in: Circle())
                .foregroundStyle(active ? Theme.onAccent : Theme.secondaryText)
            Text(title).font(.callout.weight(active ? .semibold : .regular))
                .foregroundStyle(active ? Color.primary : Theme.secondaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title + (active ? "، الخطوة الحالية" : ""))
    }
}
