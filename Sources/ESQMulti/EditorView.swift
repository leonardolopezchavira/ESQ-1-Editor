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
            Divider()
            ScrollView {
                HStack(alignment: .top, spacing: 24) {
                    paramColumn.frame(width: 430)
                    graph.frame(minWidth: 380, maxWidth: .infinity, minHeight: 280)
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
                .font(.system(size: 22, weight: .semibold, design: .monospaced)).frame(width: 140)
            Text(m.editOrigin.map { m.label($0) } ?? "edit buffer").foregroundStyle(.secondary)
            if m.editIsModified { Text("EDITED").font(.caption.bold()).foregroundStyle(Panel.accent) }
            Spacer()
            Picker("Tag", selection: Binding(get: { m.edit.tag }, set: { m.edit.tag = $0; m.editChanged() })) {
                ForEach(ProgramTag.allCases) { Text($0.label).tag($0) }
            }.frame(width: 140)
            Button(m.comparing ? "COMPARE *C*" : "COMPARE") { m.toggleCompare() }.disabled(!m.editIsModified && !m.comparing)
            Button("WRITE…") { ui.writeName = m.edit.trimmedName; ui.writeOpen = true }.buttonStyle(.borderedProminent).tint(Panel.accent)
            Button("INIT") { m.edit = .initProgram(); m.editChanged() }
            Button("Get from ESQ-1") { Task { if let p = await m.device.fetchCurrentProgram() { m.edit = p; m.editOriginal = p } } }
        }
    }

    var pageButtons: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(EditPage.rows.indices, id: \.self) { r in
                HStack(spacing: 6) {
                    ForEach(EditPage.rows[r]) { p in
                        Button(p.label) { ui.page = p }
                            .buttonStyle(.bordered)
                            .background(RoundedRectangle(cornerRadius: 5).fill(ui.page == p ? Panel.accent.opacity(0.85) : .clear))
                            .foregroundStyle(ui.page == p ? Color.black : Color.primary)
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
                    Text(label(p)).font(.system(.body, design: .monospaced)).frame(width: 80, alignment: .leading)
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
            Text("WRITE PROGRAM").font(.headline)
            TextField("Name", text: $ui.writeName).font(.system(.title3, design: .monospaced)).frame(width: 160)
                .onChange(of: ui.writeName) { _, v in if v.count > 6 { ui.writeName = String(v.prefix(6)) } }
            Picker("Destination", selection: $ui.writeGroup) {
                Text("ESQ-1 INTERNAL").tag(0)
                if m.hardware[1] != nil { Text("CART A").tag(1) }
                if m.hardware[2] != nil { Text("CART B").tag(2) }
                Text("Library bank").tag(3)
            }.frame(width: 320)
            if ui.writeGroup == 3 {
                Picker("Bank", selection: $ui.writeLibrary) {
                    ForEach(store.banks) { Text($0.name).tag(Optional($0.id)) }
                }.frame(width: 320)
            }
            HStack {
                Text("Slot")
                Picker("Bank", selection: Binding(get: { ui.writeSlot / 10 }, set: { ui.writeSlot = $0 * 10 + ui.writeSlot % 10 })) {
                    ForEach(0..<4, id: \.self) { Text("BANK \($0 + 1)").tag($0) }
                }.frame(width: 130)
                Picker("Soft key", selection: Binding(get: { ui.writeSlot % 10 }, set: { ui.writeSlot = (ui.writeSlot / 10) * 10 + $0 })) {
                    ForEach(0..<10, id: \.self) { i in Text("\(i)  \(targetName(i))").tag(i) }
                }.frame(width: 170)
            }
            Text("This replaces the program in that slot.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Cancel") { ui.writeOpen = false }
                Button("Write") {
                    ui.writeOpen = false
                    let r: ProgramRef = ui.writeGroup == 3 ? .library(bank: ui.writeLibrary ?? store.banks.first?.id ?? UUID(), index: ui.writeSlot)
                                                        : .hardware(group: ui.writeGroup, index: ui.writeSlot)
                    Task { await m.write(name: ui.writeName, to: r) }
                }.keyboardShortcut(.defaultAction)
                .disabled(ui.writeGroup == 3 && store.banks.isEmpty)
            }
        }
        .padding(20)
        .onAppear {
            if case .hardware(let g, let i) = m.editOrigin { ui.writeGroup = g; ui.writeSlot = i }
            if case .library(let b, let i) = m.editOrigin { ui.writeGroup = 3; ui.writeLibrary = b; ui.writeSlot = i }
            if ui.writeLibrary == nil { ui.writeLibrary = store.banks.first?.id }
        }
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
            Picker("", selection: value) { ForEach(0..<16, id: \.self) { Text(ESQ1Program.sourceNames[$0]).tag($0) } }
                .labelsHidden().frame(width: 120)
        case .lfoWave:
            Picker("", selection: value) { ForEach(0..<4, id: \.self) { Text(ESQ1Program.lfoWaveNames[$0]).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().frame(width: 220)
        case .wave:
            HStack {
                Picker("", selection: value) {
                    ForEach(0...maxV, id: \.self) { w in Text(waveName(w)).tag(w) }
                }.labelsHidden().frame(width: 140)
                if w(value.wrappedValue) >= 32 { Text("hidden").font(.caption).foregroundStyle(Panel.accent) }
                Button("Rename") { renameWave(value.wrappedValue) }.controlSize(.small).disabled(!m.hiddenWaves)
            }
        case .program:
            Stepper(value: value, in: 0...info.max) { Text(value.wrappedValue == 0 ? "OFF" : "\(value.wrappedValue)").monospacedDigit().frame(width: 40) }
        case .key:
            Stepper(value: value, in: 0...127) { Text(ESQ1Program.noteName(value.wrappedValue)).monospacedDigit().frame(width: 40) }
        default:
            HStack {
                Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) }),
                       in: Double(info.min)...Double(maxV)).frame(width: 220)
                Stepper("", value: value, in: info.min...maxV).labelsHidden()
                Text(info.kind == .signed && value.wrappedValue > 0 ? "+\(value.wrappedValue)" : "\(value.wrappedValue)")
                    .font(.system(.body, design: .monospaced)).frame(width: 36, alignment: .trailing)
            }
        }
    }

    func w(_ v: Int) -> Int { v }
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
            let scaleY = (midY - 14) / CGFloat(maxL)
            let xs: [CGFloat] = {
                var x: CGFloat = 15; var r = [x]
                for (i, t) in T.enumerated() { x += (i == 3 ? sustain : tw(t)) * scaleX; r.append(x) }
                return r
            }()
            let pts = zip(xs, L).map { CGPoint(x: $0, y: midY - CGFloat($1) * scaleY) }
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Color.black)
                Path { path in path.move(to: CGPoint(x: 10, y: midY)); path.addLine(to: CGPoint(x: g.size.width - 10, y: midY)) }
                    .stroke(Panel.vfdDim, lineWidth: 1)
                Path { path in path.addLines(pts) }.stroke(Panel.vfd, lineWidth: 2)
                ForEach(1..<4, id: \.self) { i in
                    Circle().fill(Panel.accent).frame(width: 12, height: 12).position(pts[i])
                        .gesture(DragGesture().onChanged { v in drag(stage: i, v, scaleY: scaleY, midY: midY, scaleX: scaleX, xs: xs) })
                }
                Circle().fill(Panel.accent).frame(width: 12, height: 12).position(pts[5])
                    .gesture(DragGesture().onChanged { v in
                        let t = invTw(max(0, (v.location.x - xs[4]) / scaleX)); m.edit[.env(env, .t4)] = t; m.editChanged()
                    })
                Text("ENV\(env + 1)   drag the handles: across = time, up/down = level")
                    .font(.caption.monospaced()).foregroundStyle(.secondary).position(x: g.size.width / 2, y: 10)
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
                RoundedRectangle(cornerRadius: 6).fill(Color.black)
                Path { p in
                    p.move(to: CGPoint(x: 10, y: baseY))
                    let peak = baseY - r * h * 0.32
                    p.addLine(to: CGPoint(x: max(10, cx - 30), y: baseY))
                    p.addQuadCurve(to: CGPoint(x: cx, y: peak), control: CGPoint(x: cx - 8, y: baseY))
                    p.addQuadCurve(to: CGPoint(x: min(w + 10, cx + 60), y: 20 + h), control: CGPoint(x: cx + 10, y: baseY))
                }.stroke(Panel.vfd, lineWidth: 2)
                Circle().fill(Panel.accent).frame(width: 14, height: 14).position(x: cx, y: baseY - r * h * 0.32)
                    .gesture(DragGesture().onChanged { v in
                        m.edit[.prog(.freq)] = Int(((v.location.x - 10) / (w - 70) * 127).rounded())
                        let rr = Int(((baseY - v.location.y) / (h * 0.32) * CGFloat(maxRes)).rounded())
                        if m.hiResFilter { m.edit.resonanceHiRes = rr } else { m.edit[.prog(.res)] = rr }
                        m.editChanged()
                    })
                VStack {
                    Text("FILTER  FREQ \(m.edit[.prog(.freq)])  RES \(m.hiResFilter ? m.edit.resonanceHiRes : m.edit[.prog(.res)])  KEYBD \(m.edit[.prog(.keybd)])")
                        .font(.caption.monospaced()).foregroundStyle(.secondary).padding(.top, 4)
                    Spacer()
                    if m.hiResFilter && m.edit.resonanceHiRes > 31 {
                        Text("Hi-Res resonance above 31: turn your monitors down.").font(.caption).foregroundStyle(.orange).padding(6)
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
                RoundedRectangle(cornerRadius: 6).fill(Color.black)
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
                }.stroke(Panel.vfd, lineWidth: 1.5)
                Text("LFO\(lfo + 1)  \(ESQ1Program.lfoWaveNames[wave])  L1→L2 over DELAY")
                    .font(.caption.monospaced()).foregroundStyle(.secondary).position(x: g.size.width / 2, y: 10)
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
