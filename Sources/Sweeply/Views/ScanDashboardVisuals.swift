import SwiftUI

/// Actual disk allocation, not a health or cleanup score. No idle timer/animation.
struct DiskSpaceVisual: View {
    let reading: DashboardDiskReading

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                DiskDots(freeFraction: reading.usedFraction.map { 1 - $0 })
                VStack(spacing: 4) {
                    Text(reading.usedFraction == nil ? "غير متاح" : reading.free.bytes)
                        .font(.system(size: 21, weight: .semibold)).monospacedDigit()
                    Text("متاح على القرص").font(.caption).foregroundStyle(Theme.secondaryText)
                }
                .environment(\.layoutDirection, .rightToLeft)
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

/// One dot per step of the disk; lit dots are the measured free space.
private struct DiskDots: View {
    let freeFraction: Double?
    var body: some View {
        Canvas { context, size in
            let count = 72
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - 4
            for index in 0..<count {
                let angle = Double(index) / Double(count) * 2 * .pi - .pi / 2
                let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
                let lit = freeFraction.map { Double(index) / Double(count) < $0 } ?? false
                let r: CGFloat = lit ? 2.3 : 1.4
                context.fill(Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)),
                             with: .color(lit ? Theme.accent : Color.primary.opacity(0.24)))
            }
        }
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
