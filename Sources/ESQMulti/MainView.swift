import SwiftUI
import AppKit
import ESQCore

enum Page: String, CaseIterable, Identifiable {
    case panel = "Panel", library = "Library", editor = "Graphs", multi = "Mixer", setup = "Setup", log = "MIDI Log"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .panel: return "pianokeys"
        case .library: return "books.vertical"
        case .editor: return "slider.horizontal.3"
        case .multi: return "square.stack.3d.up"
        case .setup: return "gearshape"
        case .log: return "list.bullet.rectangle"
        }
    }
}

struct MainView: View {
    @EnvironmentObject var m: AppModel
    @StateObject private var ui = MainViewUI()

    var body: some View {
        NavigationSplitView {
            PanelList(items: Page.allCases.filter { $0 != .multi || m.runningMode == .multi }, selection: ui.page.id, select: { ui.page = $0 }) { p in
                HStack(spacing: 10) {
                    Image(systemName: p.icon).font(.system(size: 13)).frame(width: 20)
                    Text(p.rawValue)
                }
            }
            .pageLook()
            .background(MetalPlate(narrow: true).ignoresSafeArea())
            .navigationSplitViewColumnWidth(170)
        } detail: {
            VStack(spacing: 0) {
                if ui.page != .panel {
                    DisplayHead()
                    Groove()
                }
                Group {
                    switch ui.page {
                    case .panel: PanelView(openSetup: { ui.page = .setup })
                    case .library: LibraryView(onEdit: { ui.page = .editor })
                    case .editor: EditorView()
                    case .multi: MultiView()
                    case .setup: SetupView()
                    case .log: LogView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .pageLook()
            .background(MetalPlate().ignoresSafeArea())      // one plate, up to the top of the window
        }
        .toolbarBackground(.hidden, for: .windowToolbar)
        .preferredColorScheme(.dark)
        .environmentObject(m.panel)
        .onChange(of: ui.page) { _, p in if p != .panel { m.panel.leavePanel(toMixer: p == .multi) } }
        .onChange(of: m.display) { _, v in if m.ready { m.panel.flash(v) } }
    }
}

struct LogView: View {
    @EnvironmentObject var d: ESQDevice
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Toggle("Log every message", isOn: $d.verboseLog)
                Spacer()
                Button("Clear") { d.log.removeAll() }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(d.log) { l in
                            Text("\(l.time.formatted(date: .omitted, time: .standard))  \(l.text)")
                                .font(.system(size: 12, design: .monospaced))      // columns of bytes line up
                                .foregroundStyle(l.isError ? .orange : Face.vfd)
                                .textSelection(.enabled).id(l.id)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
                .background(Glass())
                .onChange(of: d.log.count) { _, _ in if let l = d.log.last { proxy.scrollTo(l.id, anchor: .bottom) } }
            }
        }
        .padding(16)
    }
}

/// Lets the metal of the pages show through the app window's title bar. (A plug-in's window belongs to its host.)
struct ClearTitleBar: NSViewRepresentable {
    final class V: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.titlebarAppearsTransparent = true
            window?.titlebarSeparatorStyle = .none
        }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {}
}

final class MainViewUI: ObservableObject {
    @Published var page : Page = .panel
}
