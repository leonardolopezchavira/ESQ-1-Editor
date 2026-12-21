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

// ESQ-1 inspired colours
enum Panel {
    static let bg = Color(red: 0.13, green: 0.13, blue: 0.14)
    static let face = Color(red: 0.19, green: 0.19, blue: 0.20)
    static let vfd = Color(red: 0.42, green: 0.93, blue: 0.77)
    static let vfdDim = Color(red: 0.15, green: 0.35, blue: 0.33)
    static let accent = Color(red: 0.98, green: 0.80, blue: 0.20)
    static let cream = Color(red: 0.93, green: 0.90, blue: 0.82)
}

struct MainView: View {
    @EnvironmentObject var m: AppModel
    @StateObject private var ui = MainViewUI()

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: $ui.page) { p in
                if p != .multi || m.runningMode == .multi {
                    Label(p.rawValue, systemImage: p.icon).tag(p)
                }
            }
            .navigationSplitViewColumnWidth(170)
        } detail: {
            VStack(spacing: 0) {
                if ui.page != .panel {
                    DisplayBar()
                    Divider()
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
        }
        .preferredColorScheme(.dark)
        .environmentObject(m.panel)
        .onChange(of: m.display) { _, v in if m.ready { m.panel.flash(v) } }
    }
}

/// The two-line vacuum-fluorescent display strip.
struct DisplayBar: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(m.display).font(.system(size: 15, weight: .medium, design: .monospaced)).foregroundStyle(Panel.vfd)
                Text(secondLine).font(.system(size: 12, design: .monospaced)).foregroundStyle(Panel.vfd.opacity(0.7))
            }
            Spacer()
            if m.busy || !m.ready { ProgressView().controlSize(.small) }
            Text(m.runningMode.rawValue).font(.system(.caption, design: .monospaced)).padding(4)
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Panel.vfdDim))
                .foregroundStyle(Panel.vfd)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Color.black)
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
        VStack(alignment: .leading) {
            HStack {
                Toggle("Log every message", isOn: $d.verboseLog)
                Spacer()
                Button("Clear") { d.log.removeAll() }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(d.log) { l in
                            Text("\(l.time.formatted(date: .omitted, time: .standard))  \(l.text)")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(l.isError ? .red : .primary)
                                .textSelection(.enabled).id(l.id)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: d.log.count) { _, _ in if let l = d.log.last { proxy.scrollTo(l.id, anchor: .bottom) } }
            }
        }
        .padding()
    }
}

final class MainViewUI: ObservableObject {
    @Published var page : Page = .panel
}

extension View {
    /// A lit panel button, like an ESQ-1 LED.
    func lit(_ on: Bool, _ color: Color = Panel.accent) -> some View {
        self.background(RoundedRectangle(cornerRadius: 5).fill(on ? color.opacity(0.85) : .clear))
            .foregroundStyle(on ? Color.black : Color.primary)
    }
}
