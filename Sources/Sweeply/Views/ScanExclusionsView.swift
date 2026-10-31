import SwiftUI
import AppKit

struct ScanExclusionsView: View {
    @ObservedObject private var exclusions = ScanExclusions.shared
    @State private var expanded = false
    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                Text("المسارات دي ومحتوياتها بتتخطى الفحص، ونقل أي مجلد يحتوي عليها بيتمنع كمان. تغييرها يحتاج فحص جديد. الاستثناءات ما بتمنحش صلاحيات قراءة.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !exclusions.paths.isEmpty {
                ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                ForEach(exclusions.paths, id: \.self) { path in
                    HStack {
                        Text(path).font(.caption).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                            .environment(\.layoutDirection, .leftToRight)
                        Spacer()
                        Button("إزالة الاستثناء") { exclusions.remove(path) }
                    }
                }
                }
                }.frame(height: min(180, CGFloat(exclusions.paths.count) * 50))
                }
                Button("استثني ملف أو مجلد") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = true; panel.canChooseDirectories = true; panel.allowsMultipleSelection = true
                    if panel.runModal() == .OK { exclusions.add(panel.urls) }
                }
            }.padding(.top, 10)
        } label: { Label("استثناءات الفحص: \(exclusions.paths.count)", systemImage: "line.3.horizontal.decrease.circle") }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20).padding(.vertical, 10)
    }
}
