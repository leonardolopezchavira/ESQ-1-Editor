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
            .background(Face.panel.ignoresSafeArea())
            .navigationSplitViewColumnWidth(170)
        } detail: {
            VStack(spacing: 0) {
                if ui.page != .panel {
                    DisplayBar()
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
            .background { if ui.page != .panel { Steel() } }
        }
        .toolbarBackground(Face.panel, for: .windowToolbar)
        .toolbarBackground(.visible, for: .windowToolbar)
        .preferredColorScheme(.dark)
        .environmentObject(m.panel)
        .onChange(of: m.display) { _, v in if m.ready { m.panel.flash(v) } }
    }
}

/// The ESQ-1's display, over the pages beside the front panel: the last message and the edit buffer.
struct DisplayBar: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        let columns = max(40, m.display.count, secondLine.count)
        HStack(spacing: 16) {
            VFDDisplay(top: VFDLine(m.display, width: columns), bottom: VFDLine(secondLine, width: columns))
                .frame(maxWidth: 600).frame(height: 56)
                .accessibilityElement().accessibilityLabel("Display").accessibilityValue("\(m.display), \(secondLine)")
            Spacer(minLength: 0)
            if m.busy || !m.ready { ProgressView().controlSize(.small) }
            Text("\(m.runningMode.rawValue.capitalized) mode").foregroundStyle(Face.vfd).fixedSize()
        }
        .padding(.horizontal, 16).padding(.vertical, 7)
        .background(Glass(reflection: true))
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    var secondLine: String {
        let mod = m.editIsModified ? "*" : ""
        var s = "EDIT \(mod)\(m.edit.trimmedName)\(mod)"
        if m.comparing { s += "   *C* COMPARE" }
        if m.runningMode == .multi {
            s += "   MULTI \(MultiSetupStore.label(m.multiIndex)) \(m.multiEdit.name)\(m.multiEdited ? " *C*" : "")"
        }
        return s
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

final class MainViewUI: ObservableObject {
    @Published var page : Page = .panel
}
