import SwiftUI
import AppKit
import ESQCore

enum EditPage: Hashable, Identifiable {
    case env(Int), lfo(Int), osc(Int), dca(Int), dca4, filter, modes, splitLayer
    var id: String { label }
    var label: String {
        switch self {
        case .env(let n): return "ENV\(n + 1)"
        case .lfo(let n): return "LFO\(n + 1)"
        case .osc(let n): return "OSC\(n + 1)"
        case .dca(let n): return "DCA\(n + 1)"
        case .dca4: return "DCA4"
        case .filter: return "FILTER"
        case .modes: return "MODES"
        case .splitLayer: return "SPLIT/LAYER"
        }
    }
    /// The name on a key, as on the front panel.
    var title: String {
        switch self {
        case .env(let n): return "Env \(n + 1)"
        case .lfo(let n): return "LFO \(n + 1)"
        case .osc(let n): return "Osc \(n + 1)"
        case .dca(let n): return "DCA \(n + 1)"
        case .dca4: return "DCA 4"
        case .filter: return "Filter"
        case .modes: return "Modes"
        case .splitLayer: return "Split / Layer"
        }
    }
    static let rows: [[EditPage]] = [
        [.env(0), .env(1), .env(2), .env(3), .lfo(0), .lfo(1), .lfo(2)],
        [.osc(0), .osc(1), .osc(2), .dca(0), .dca(1), .dca(2), .dca4],
        [.filter, .modes, .splitLayer]]
}

struct EditorView: View {
    @EnvironmentObject var m: AppModel
    @EnvironmentObject var store: LibraryStore
    @StateObject private var ui = EditorViewUI()
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            pageButtons
            Groove()
            ScrollView {
                HStack(alignment: .top, spacing: 24) {
                    paramColumn.frame(width: 410)
                    graph.frame(minWidth: 300, maxWidth: .infinity, minHeight: 280)
                }.padding(.top, 4)
            }
        }
        .padding(14)
        .sheet(isPresented: $ui.writeOpen) { writeSheet }
    }

    // MARK: Header

    var header: some View {
        HStack(spacing: 12) {
            TextField("NAME", text: Binding(get: { m.edit.trimmedName }, set: { m.edit.name = $0; m.editChanged() }))
                .displayField().frame(width: 110)
            Text(m.editOrigin.map { m.label($0) } ?? "Edit buffer").foregroundStyle(Face.quiet).lineLimit(1)
            if m.editIsModified { Text("Edited").foregroundStyle(Face.yellow).fixedSize() }
            Spacer()
            Text("Tag").foregroundStyle(Face.quiet)
            PanelPicker(title: "Tag", selection: Binding(get: { m.edit.tag }, set: { m.edit.tag = $0; m.editChanged() }),
                        options: ProgramTag.allCases.map { ($0, $0.title) })
            Button("Compare") { m.toggleCompare() }.buttonStyle(PanelButtonStyle(on: m.comparing)).disabled(!m.editIsModified && !m.comparing)
            Button("Write…") { ui.writeName = m.edit.trimmedName; ui.writeOpen = true }.buttonStyle(PanelButtonStyle(bone: true))
            Button("Init") { m.edit = .initProgram(); m.editChanged() }
            Button("Get from ESQ-1") { Task { if let p = await m.device.fetchCurrentProgram() { m.edit = p; m.editOriginal = p } } }
        }
    }

    var pageButtons: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(EditPage.rows.indices, id: \.self) { r in
                HStack(spacing: 8) {
                    ForEach(EditPage.rows[r]) { p in
                        Button { ui.page = p } label: { Text(p.title).frame(minWidth: 52) }.buttonStyle(PanelButtonStyle(on: ui.page == p))
                    }
                }
            }
        }
    }

    // MARK: Parameters per ui.page

    var params: [Param] {
        switch ui.page {
        case .env(let n): return Param.EnvParam.allCases.map { .env(n, $0) }
        case .lfo(let n): return Param.LfoParam.allCases.map { .lfo(n, $0) }
        case .osc(let n): return [.oct, .semi, .fine, .wave, .mod1, .depth1, .mod2, .depth2].map { .osc(n, $0) }
        case .dca(let n): return [.level, .output, .dmod1, .ddepth1, .dmod2, .ddepth2].map { .osc(n, $0) }
        case .dca4: return [.final, .pan, .panmod, .pandepth].map { .prog($0) }
        case .filter: return [.freq, .res, .keybd, .fmod1, .fdepth1, .fmod2, .fdepth2].map { .prog($0) }
        case .modes: return [.sync, .am, .mono, .glide, .vc, .envrs, .oscrs, .cyc].map { .prog($0) }
        case .splitLayer: return [.layer, .split, .splitLayer, .splitKey].map { .prog($0) }
        }
    }

    var paramColumn: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
            ForEach(params, id: \.self) { p in
                GridRow {
                    Text(label(p)).frame(width: 84, alignment: .leading)
                    ParamControl(param: p)
                }
            }
        }
    }

    func label(_ p: Param) -> String {
        if case .prog(.vc) = p { return "RESTART VC" }
        if case .prog(.envrs) = p { return "RESTART ENV" }
        if case .prog(.oscrs) = p { return "RESTART OSC" }
        return p.info.name
    }

    @ViewBuilder var graph: some View {
        switch ui.page {
        case .env(let n): EnvelopeGraph(env: n).frame(height: 300)
        case .filter: FilterGraph().frame(height: 300)
        case .lfo(let n): LFOGraph(lfo: n).frame(height: 220)
        default: EmptyView()
        }
    }

    // MARK: Write

    var writeSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageHeading("Write program")
            TextField("Name", text: $ui.writeName).displayField().frame(width: 160)
                .onChange(of: ui.writeName) { _, v in if v.count > 6 { ui.writeName = String(v.prefix(6)) } }
            HStack {
                Text("Destination").frame(width: 84, alignment: .leading)
                PanelPicker(title: "Destination", selection: $ui.writeGroup, options: destinations, width: 230)
            }
            if ui.writeGroup == 3 {
                HStack {
                    Text("Bank").frame(width: 84, alignment: .leading)
                    PanelPicker(title: "Library bank", selection: $ui.writeLibrary, options: store.banks.map { (Optional($0.id), $0.name) }, width: 230)
                }
            }
            HStack {
                Text("Slot").frame(width: 84, alignment: .leading)
                PanelPicker(title: "Bank", selection: Binding(get: { ui.writeSlot / 10 }, set: { ui.writeSlot = $0 * 10 + ui.writeSlot % 10 }),
                            options: (0..<4).map { ($0, "Bank \($0 + 1)") }, width: 100)
                PanelPicker(title: "Soft key", selection: Binding(get: { ui.writeSlot % 10 }, set: { ui.writeSlot = (ui.writeSlot / 10) * 10 + $0 }),
                            options: (0..<10).map { ($0, "\($0)  \(targetName($0))") }, width: 122)
            }
            Text("This replaces the program in that slot.").font(PanelAssets.small).foregroundStyle(Face.quiet)
            HStack(spacing: 10) {
                Button("Cancel") { ui.writeOpen = false }
                Button("Write") {
                    ui.writeOpen = false
                    let r: ProgramRef = ui.writeGroup == 3 ? .library(bank: ui.writeLibrary ?? store.banks.first?.id ?? UUID(), index: ui.writeSlot)
                                                        : .hardware(group: ui.writeGroup, index: ui.writeSlot)
                    Task { await m.write(name: ui.writeName, to: r) }
                }.keyboardShortcut(.defaultAction).buttonStyle(PanelButtonStyle(bone: true))
                .disabled(ui.writeGroup == 3 && store.banks.isEmpty)
            }
        }
        .frame(width: 340, alignment: .leading)
        .sheetLook()
        .onAppear {
            if case .hardware(let g, let i) = m.editOrigin { ui.writeGroup = g; ui.writeSlot = i }
            if case .library(let b, let i) = m.editOrigin { ui.writeGroup = 3; ui.writeLibrary = b; ui.writeSlot = i }
            if ui.writeLibrary == nil { ui.writeLibrary = store.banks.first?.id }
        }
    }

    var destinations: [(Int, String)] {
        [(0, "ESQ-1 Internal")] + (m.hardware[1] != nil ? [(1, "Cart A")] : []) + (m.hardware[2] != nil ? [(2, "Cart B")] : []) + [(3, "Library bank")]
    }

    func targetName(_ k: Int) -> String {
        let i = (ui.writeSlot / 10) * 10 + k
        if ui.writeGroup == 3 { return store.banks.first { $0.id == ui.writeLibrary }?.programs[i].trimmedName ?? "" }
        return m.hardware[ui.writeGroup]?[i].trimmedName ?? ""
    }
}

/// One parameter, edited with the control that suits it.
struct ParamControl: View {
    @EnvironmentObject var m: AppModel
    @EnvironmentObject var store: LibraryStore
    let param: Param

    var body: some View {
        let info = param.info
        let isRes = param == .prog(.res)
        let maxV = isRes && m.hiResFilter ? 63 : (info.kind == .wave && !m.hiddenWaves ? 31 : info.max)
        let value = Binding<Int>(
            get: { isRes && m.hiResFilter ? m.edit.resonanceHiRes : m.edit[param] },
            set: { v in
                if isRes && m.hiResFilter { m.edit.resonanceHiRes = v } else { m.edit[param] = v }
                m.editChanged()
            })
        switch info.kind {
        case .onOff:
            Toggle("", isOn: Binding(get: { value.wrappedValue != 0 }, set: { value.wrappedValue = $0 ? 1 : 0 })).labelsHidden()
        case .source:
            PanelPicker(title: info.name, selection: value, options: (0..<16).map { ($0, ESQ1Program.sourceNames[$0]) }, width: 110)
        case .lfoWave:
            KeyRow(selection: value, options: (0..<4).map { ($0, ESQ1Program.lfoWaveNames[$0]) })
        case .wave:
            HStack(spacing: 10) {
                PanelPicker(title: info.name, selection: value, options: (0...max(maxV, value.wrappedValue)).map { ($0, waveName($0)) }, width: 130)
                if value.wrappedValue >= 32 { Text("hidden").font(PanelAssets.small).foregroundStyle(Face.yellow) }
                Button("Rename") { renameWave(value.wrappedValue) }.disabled(!m.hiddenWaves)
            }
        case .program:
            PanelStepper(title: info.name, text: value.wrappedValue == 0 ? "OFF" : "\(value.wrappedValue)", value: value, range: 0...info.max)
        case .key:
            PanelStepper(title: info.name, text: ESQ1Program.noteName(value.wrappedValue), value: value, range: 0...127)
        default:
            HStack(spacing: 14) {
                PanelSlider(title: info.name, value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) }),
                            range: Double(info.min)...Double(maxV)).frame(width: 200)
                PanelStepper(title: info.name, text: info.kind == .signed && value.wrappedValue > 0 ? "+\(value.wrappedValue)" : "\(value.wrappedValue)",
                             value: value, range: info.min...maxV)
            }
        }
    }

    func waveName(_ w: Int) -> String { store.waveNames[w] ?? (w < ESQ1Program.waveNames.count ? ESQ1Program.waveNames[w] : "WAVE\(w)") }

    func renameWave(_ w: Int) {
        let a = NSAlert(); a.messageText = "Rename wave \(w)"
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 160, height: 24)); f.stringValue = waveName(w)
        a.accessoryView = f; a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        if a.runModal() == .alertFirstButtonReturn { store.waveNames[w] = String(f.stringValue.uppercased().prefix(6)); store.save() }
    }
}

// MARK: Graphical editors

struct EnvelopeGraph: View {
    @EnvironmentObject var m: AppModel
    let env: Int

    // Times are drawn on a gently compressed scale, as the ESQ-1's time table is non-linear.
    func tw(_ t: Int) -> CGFloat { CGFloat(sqrt(Double(t) + 1)) - 1 }

    var body: some View {
        GeometryReader { g in
            let p = m.edit
            let L = [0, p[.env(env, .l1)], p[.env(env, .l2)], p[.env(env, .l3)], p[.env(env, .l3)], 0]
            let T = [p[.env(env, .t1)], p[.env(env, .t2)], p[.env(env, .t3)], 0, p[.env(env, .t4)]]
            let sustain: CGFloat = 1.5
            let totalT = T.map(tw).reduce(0, +) + sustain
            let scaleX = (g.size.width - 30) / max(totalT, 1)
            let maxL = max(15, L.map { abs($0) }.max() ?? 15)
            let midY = L.allSatisfy { $0 >= 0 } ? g.size.height - 20 : g.size.height / 2
            let scaleY = (midY - 36) / CGFloat(maxL)
            let xs: [CGFloat] = {
                var x: CGFloat = 15; var r = [x]
                for (i, t) in T.enumerated() { x += (i == 3 ? sustain : tw(t)) * scaleX; r.append(x) }
                return r
            }()
            let pts = zip(xs, L).map { CGPoint(x: $0, y: midY - CGFloat($1) * scaleY) }
            ZStack {
                Glass()
                Path { path in path.move(to: CGPoint(x: 10, y: midY)); path.addLine(to: CGPoint(x: g.size.width - 10, y: midY)) }
                    .stroke(Face.vfdDim, lineWidth: 1)
                Path { path in path.addLines(pts) }.stroke(Face.vfd, lineWidth: 2)
                ForEach(1..<4, id: \.self) { i in
                    Circle().fill(Face.bone).frame(width: 12, height: 12).position(pts[i])
                        .gesture(DragGesture().onChanged { v in drag(stage: i, v, scaleY: scaleY, midY: midY, scaleX: scaleX, xs: xs) })
                }
                Circle().fill(Face.bone).frame(width: 12, height: 12).position(pts[5])
                    .gesture(DragGesture().onChanged { v in
                        let t = invTw(max(0, (v.location.x - xs[4]) / scaleX)); m.edit[.env(env, .t4)] = t; m.editChanged()
                    })
                Text("ENV\(env + 1)   drag the handles: across = time, up/down = level")
                    .font(PanelAssets.small).foregroundStyle(Face.vfdQuiet).position(x: g.size.width / 2, y: 14)
            }
        }
    }

    func invTw(_ w: CGFloat) -> Int { max(0, min(63, Int(((w + 1) * (w + 1) - 1).rounded()))) }

    func drag(stage i: Int, _ v: DragGesture.Value, scaleY: CGFloat, midY: CGFloat, scaleX: CGFloat, xs: [CGFloat]) {
        let level = Int(((midY - v.location.y) / scaleY).rounded())
        let lp: [Param.EnvParam] = [.l1, .l2, .l3], tp: [Param.EnvParam] = [.t1, .t2, .t3]
        m.edit[.env(env, lp[i - 1])] = level
        m.edit[.env(env, tp[i - 1])] = invTw(max(0, (v.location.x - xs[i - 1]) / scaleX))
        m.editChanged()
    }
}

struct FilterGraph: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        GeometryReader { g in
            let f = CGFloat(m.edit[.prog(.freq)]) / 127
            let maxRes = m.hiResFilter ? 63.0 : 31.0
            let r = CGFloat(Double(m.hiResFilter ? m.edit.resonanceHiRes : m.edit[.prog(.res)]) / maxRes)
            let w = g.size.width - 20, h = g.size.height - 30
            let cx = 10 + f * (w - 70), baseY = 20 + h * 0.35
            ZStack {
                Glass()
                Path { p in
                    p.move(to: CGPoint(x: 10, y: baseY))
                    let peak = baseY - r * h * 0.32
                    p.addLine(to: CGPoint(x: max(10, cx - 30), y: baseY))
                    p.addQuadCurve(to: CGPoint(x: cx, y: peak), control: CGPoint(x: cx - 8, y: baseY))
                    p.addQuadCurve(to: CGPoint(x: min(w + 10, cx + 60), y: 20 + h), control: CGPoint(x: cx + 10, y: baseY))
                }.stroke(Face.vfd, lineWidth: 2)
                Circle().fill(Face.bone).frame(width: 14, height: 14).position(x: cx, y: baseY - r * h * 0.32)
                    .gesture(DragGesture().onChanged { v in
                        m.edit[.prog(.freq)] = Int(((v.location.x - 10) / (w - 70) * 127).rounded())
                        let rr = Int(((baseY - v.location.y) / (h * 0.32) * CGFloat(maxRes)).rounded())
                        if m.hiResFilter { m.edit.resonanceHiRes = rr } else { m.edit[.prog(.res)] = rr }
                        m.editChanged()
                    })
                VStack {
                    Text("FILTER  FREQ \(m.edit[.prog(.freq)])  RES \(m.hiResFilter ? m.edit.resonanceHiRes : m.edit[.prog(.res)])  KEYBD \(m.edit[.prog(.keybd)])")
                        .font(PanelAssets.small).foregroundStyle(Face.vfdQuiet).padding(.top, 4)
                    Spacer()
                    if m.hiResFilter && m.edit.resonanceHiRes > 31 {
                        Text("Hi-Res resonance above 31: turn your monitors down.").font(PanelAssets.small).foregroundStyle(.orange).padding(6)
                    }
                }
            }
        }
    }
}

struct LFOGraph: View {
    @EnvironmentObject var m: AppModel
    let lfo: Int
    var body: some View {
        GeometryReader { g in
            let wave = m.edit[.lfo(lfo, .wave)]
            let cycles = 1 + Double(m.edit[.lfo(lfo, .freq)]) / 8
            let delay = Double(m.edit[.lfo(lfo, .delay)]) / 63
            let l1 = Double(m.edit[.lfo(lfo, .l1)]) / 63, l2 = Double(m.edit[.lfo(lfo, .l2)]) / 63
            let w = g.size.width - 20, h = (g.size.height - 30) / 2
            ZStack {
                Glass()
                Path { p in
                    var seed: UInt64 = 7
                    for i in 0...400 {
                        let x = Double(i) / 400
                        let amp = l1 + (l2 - l1) * min(1, delay == 0 ? 1 : x / max(delay, 0.01))
                        let ph = (x * cycles).truncatingRemainder(dividingBy: 1)
                        var y: Double
                        switch wave {
                        case 0: y = ph < 0.5 ? ph * 4 - 1 : 3 - ph * 4
                        case 1: y = ph * 2 - 1
                        case 2: y = ph < 0.5 ? 1 : -1
                        default: seed = seed &* 6364136223846793005 &+ 1; y = Double(seed >> 33) / Double(1 << 31) - 1
                        }
                        let pt = CGPoint(x: 10 + x * w, y: 15 + h - y * amp * h * 0.9)
                        if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                    }
                }.stroke(Face.vfd, lineWidth: 1.5)
                Text("LFO\(lfo + 1)  \(ESQ1Program.lfoWaveNames[wave])  L1→L2 over DELAY")
                    .font(PanelAssets.small).foregroundStyle(Face.vfdQuiet).position(x: g.size.width / 2, y: 14)
            }
        }
    }
}

final class EditorViewUI: ObservableObject {
    @Published var writeLibrary: UUID? = nil
    @Published var page : EditPage = .env(0)
    @Published var writeOpen = false
    @Published var writeName = ""
    @Published var writeGroup = 0
    @Published var writeSlot = 0
}
