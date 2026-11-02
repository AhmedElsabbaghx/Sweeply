import SwiftUI
import AppKit

struct ScanExclusionsView: View {
    @ObservedObject private var exclusions = ScanExclusions.shared
    @State private var expanded = false
    var body: some View {
        HStack {
            Button { expanded = true } label: {
                Label("استثناءات الفحص: \(exclusions.paths.count)", systemImage: "line.3.horizontal.decrease.circle")
            }
            .buttonStyle(.borderless)
            Spacer()
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        // Inline disclosure content can inflate NavigationSplitView's fitting height on macOS.
        // A bounded sheet keeps settings reachable without changing the scan pane's size.
        .sheet(isPresented: $expanded) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Label("استثناءات الفحص", systemImage: "line.3.horizontal.decrease.circle").font(.title2.bold())
                    Spacer()
                    Button("تم") { expanded = false }.keyboardShortcut(.cancelAction)
                }
                Text("المسارات دي ومحتوياتها بتتخطى الفحص، ونقل أي مجلد يحتوي عليها بيتمنع كمان. تغييرها يحتاج فحص جديد. الاستثناءات ما بتمنحش صلاحيات قراءة.")
                    .font(.callout).foregroundStyle(.secondary)
                Divider()
                if exclusions.paths.isEmpty {
                    Text("لسه مفيش مسارات مستثناة.").foregroundStyle(.secondary)
                    Spacer()
                } else {
                    KeyboardScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(exclusions.paths, id: \.self) { path in
                                HStack(alignment: .top) {
                                    Text(path).font(.caption).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                                        .environment(\.layoutDirection, .leftToRight)
                                    Spacer(minLength: 10)
                                    Button("إزالة الاستثناء") { exclusions.remove(path) }
                                        .accessibilityLabel("إزالة استثناء \(path)")
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Divider()
                Button("استثني ملف أو مجلد") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = true; panel.canChooseDirectories = true; panel.allowsMultipleSelection = true
                    if panel.runModal() == .OK { exclusions.add(panel.urls) }
                }
            }
            .padding(24).frame(width: 560, height: 400)
            .glassSheet()
            .environment(\.layoutDirection, .rightToLeft)
        }
    }
}
