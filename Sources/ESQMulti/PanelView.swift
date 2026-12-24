import SwiftUI
import AppKit
import ESQCore

/// Colors of the front panel (after the ESQ-1 and the sq80-remake panel look).
enum Face {
    static let panel = Color(red: 0.188, green: 0.188, blue: 0.192)
    static let section = Color(red: 0.232, green: 0.232, blue: 0.236)
    static let group = Color(red: 0.255, green: 0.255, blue: 0.26)
    static let lit = Color(red: 0.55, green: 0.55, blue: 0.56)
    static let label = Color(red: 0.92, green: 0.92, blue: 0.92)
    static let flow = Color(red: 0.96, green: 0.82, blue: 0.36)
    static let yellow = Color(red: 0.98, green: 0.84, blue: 0.33)
    static let cream = Color(red: 0.90, green: 0.90, blue: 0.88)
    static let blue = Color(red: 0.32, green: 0.66, blue: 0.86)
    static let softKey = Color(red: 0.70, green: 0.70, blue: 0.70)
    static let black = Color(red: 0.12, green: 0.12, blue: 0.125)
    static let led = Color(red: 0.40, green: 0.95, blue: 0.75)
}

/// A flat panel button cap with an optional LED.
struct Cap: View {
    var color: Color = Face.black
    var led: Bool? = nil
    var width: CGFloat = 44
    var height: CGFloat = 22
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(colors: [color.opacity(0.98), color.opacity(0.78)], startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 3).stroke(Color.black.opacity(0.6), lineWidth: 0.8)
                RoundedRectangle(cornerRadius: 3).inset(by: 1.5).stroke(Color.white.opacity(0.08), lineWidth: 0.8)
                if let led {
                    Circle().fill(led ? Face.led : Color.black.opacity(0.55))
                        .frame(width: 4.5, height: 4.5)
                        .shadow(color: led ? Face.led : .clear, radius: 3)
                        .offset(y: -height / 2 + 6)
                }
            }
            .frame(width: width, height: height)
            .shadow(color: .black.opacity(0.55), radius: 1.5, x: 0, y: 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.offset(y: configuration.isPressed ? 1 : 0).brightness(configuration.isPressed ? -0.08 : 0)
    }
}

struct PanelLabel: View {
    let text: String
    var color: Color = Face.label
    var size: CGFloat = 13
    var body: some View { Text(text).font(.system(size: size, weight: .regular)).foregroundStyle(color).fixedSize() }
}

extension View {
    func at(_ x: CGFloat, _ y: CGFloat) -> some View { position(x: x, y: y) }
}

/// The whole front panel, drawn in a 1160 × 800 design space and scaled to fit,
/// (KeyboardStrip below is kept for later but not shown.)
struct PanelView: View {
    @EnvironmentObject var m: AppModel
    @EnvironmentObject var pm: PanelModel
    var openSetup: () -> Void
    @State private var splitMap = false

    static let size = CGSize(width: 1160, height: 792)
    static let keysHeight: CGFloat = 0

    var body: some View {
        GeometryReader { g in
            let total = CGSize(width: Self.size.width, height: Self.size.height + Self.keysHeight)
            let s = min(g.size.width / total.width, g.size.height / total.height)
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    Face.panel
                    top
                    if mixerShown { multiSection } else { voiceSection; dataEntrySlider }
                    banks
                    dataEntryButtons
                }
                .frame(width: Self.size.width, height: Self.size.height)
            }
            .frame(width: total.width, height: total.height)
            .scaleEffect(s, anchor: .topLeading)
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            .offset(x: max(0, (g.size.width - total.width * s) / 2), y: max(0, (g.size.height - total.height * s) / 2))
        }
        .background(Face.panel)
        .background(WindowFitter(aspect: Self.size.height / Self.size.width))
        .sheet(isPresented: $splitMap) {
            VStack { SplitEditor(onClose: { splitMap = false }) }.padding(20).frame(width: 1000, height: 460)
        }
    }

    var mixerShown: Bool { m.runningMode == .multi && pm.showMixer }

    // MARK: Display and soft keys

    static let charX: CGFloat = 80, charW: CGFloat = 1003 / 40

    static func softKeyX(_ k: Int) -> CGFloat { charX + (CGFloat(PanelModel.fieldCols[k % 5]) + 3.5) * charW }

    var top: some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 6) {
                Text("ESQ-1").font(.system(size: 30, weight: .light)).tracking(2)
                Text("EDITOR").font(.system(size: 30, weight: .ultraLight)).tracking(3)
            }
            .foregroundStyle(Color(white: 0.62)).fixedSize().position(x: 125, y: 57)

            ForEach(0..<10, id: \.self) { k in
                Cap(color: pm.softKeyActive(k) ? Face.softKey : Face.softKey.opacity(0.55)) { pm.softKey(k) }
                    .at(Self.softKeyX(k), k < 5 ? 57 : 239)
            }

            HStack(spacing: 8) {
                Circle().fill(m.ready ? Face.led : Color.orange).frame(width: 7, height: 7)
                Text(m.ready ? "\(m.runningMode.rawValue.uppercased()) MODE" : "CONNECTING").font(.system(size: 13, weight: .medium)).tracking(1.5)
                if m.busy { ProgressView().controlSize(.mini) }
            }
            .foregroundStyle(Color(white: 0.6)).fixedSize().position(x: 125, y: 290)
                        RoundedRectangle(cornerRadius: 7).fill(Color(white: 0.03))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.black, lineWidth: 3))
                .frame(width: 1085, height: 128).position(x: 579.5, y: 148)
            let lines = pm.lines()
            VFDDisplay(top: lines.0, bottom: lines.1)
                .frame(width: 1003, height: 96).position(x: Self.charX + 501.5, y: 148)
        }
    }

    // MARK: BANKS

    var banks: some View {
        let multiBanks = mixerShown
        return ZStack(alignment: .topLeading) {
            Face.group.frame(width: 159, height: 198).clipShape(RoundedRectangle(cornerRadius: 5)).position(x: 115.5, y: 619)
            Face.group.frame(width: 80, height: 70).clipShape(RoundedRectangle(cornerRadius: 5)).position(x: 155.5, y: 488)

            // highlight boxes
            let gSel = multiBanks ? (pm.page == .multiProgram ? pm.group : pm.multiLetter) : pm.group
            let bSel = multiBanks ? (pm.page == .multiProgram ? pm.bank : pm.multiNumber) : pm.bank
            let groupY: [CGFloat] = multiBanks ? [555, 621, 688] : [688, 555, 621]   // A B C, or INT CART A CART B
            hl(76, groupY[gSel], Face.lit)
            hl(156, 488 + CGFloat(bSel) * 66.7, Face.lit)
            if !multiBanks { hl(76, 488, Color(red: 0.55, green: 0.48, blue: 0.24)) }
            if multiBanks { hl(76, 422, Color(red: 0.25, green: 0.45, blue: 0.58)) }
            if pm.isWritePage { hl(156, 355, Face.lit) }

            button("Compare", 76, 355, led: mixerShown ? m.multiComparing : m.comparing) { pm.compareButton() }
            button("Write", 156, 355, color: Face.cream) { pm.writeButton() }
            button("Multi", 76, 422, color: Face.blue) {
                if m.runningMode == .multi { pm.showMixer = true; pm.page = .multiSetups } else { askRestartInMulti() }
            }
            button("Setup", 156, 422, color: Color(white: 0.36)) { openSetup() }
            button("Voice", 76, 488, color: Face.yellow) {
                pm.showMixer = false
                if case .param = pm.page {} else { pm.page = .select }
            }
            ForEach(0..<4, id: \.self) { b in
                button("\(b + 1)", 156, 488 + CGFloat(b) * 66.7) { pm.bankButton(b) }
            }
            if multiBanks {
                ForEach(0..<3, id: \.self) { g in button(["A", "B", "C"][g], 76, groupY[g]) { pm.groupButton(g) } }
            } else {
                button("Cart A", 76, 555) { pm.groupButton(1) }
                button("Cart B", 76, 621) { pm.groupButton(2) }
                button("Internal", 76, 688) { pm.groupButton(0) }
            }
            PanelLabel(text: "BANKS").at(115, 752)
        }
    }

    var isWrite: Bool { pm.isWritePage }

    func hl(_ x: CGFloat, _ y: CGFloat, _ c: Color) -> some View {
        RoundedRectangle(cornerRadius: 3).fill(c).frame(width: 60, height: 54).position(x: x, y: y - 9)
    }

    func button(_ label: String, _ x: CGFloat, _ y: CGFloat, color: Color = Face.black, led: Bool? = nil, labelColor: Color = Face.label, action: @escaping () -> Void) -> some View {
        ZStack {
            PanelLabel(text: label, color: labelColor).at(x, y - 24)
            Cap(color: color, led: led, action: action).at(x, y)
        }
    }

    func askRestartInMulti() {
        let a = NSAlert()
        a.messageText = "Switch to Multi mode?"
        a.informativeText = "The app restarts its connection in Multi mode. It stops the ESQ-1's sequencer and, the first time, backs up all sequences and adds one small sequence of its own in the last free slot. Set MODE = MULTI on the ESQ-1's MIDI page."
        a.addButton(withTitle: "Switch"); a.addButton(withTitle: "Cancel")
        if a.runModal() == .alertFirstButtonReturn { m.modeRaw = AppMode.multi.rawValue; pm.showMixer = true; pm.page = .multiSetups; m.restart() }
    }

    // MARK: DATA ENTRY

    var dataEntryButtons: some View {
        ZStack(alignment: .topLeading) {
            Face.group.frame(width: 80, height: 135).clipShape(RoundedRectangle(cornerRadius: 5)).position(x: 256, y: 650)
            PanelLabel(text: "MOD").at(256, 331)
            ModWheel { v in m.playFromPanel([0xB0, 1, UInt8(v)]) }.frame(width: 40, height: 190).position(x: 256, y: 450)
            Triangle(up: true).fill(Color.white).frame(width: 20, height: 12).position(x: 256, y: 598)
            Cap(color: Face.cream) { pm.step(1) }.at(256, 620)
            Triangle(up: false).fill(Color.white).frame(width: 20, height: 12).position(x: 256, y: 664)
            Cap(color: Face.cream) { pm.step(-1) }.at(256, 690)
            PanelLabel(text: "DATA ENTRY").at(mixerShown ? 256 : 301, 752)
        }
    }

    var dataEntrySlider: some View {
        ZStack(alignment: .topLeading) {
            Face.group.frame(width: 91, height: 398).clipShape(RoundedRectangle(cornerRadius: 5)).position(x: 341.5, y: 519)
            DataSlider(value: pm.sliderValue, onChange: { pm.setSlider($0) })
                .frame(width: 70, height: 370).position(x: 341.5, y: 520)
        }
    }

    // MARK: VOICE

    var voiceSection: some View {
        let e = m.edit
        let page: EditPage? = { if case .param(let p) = pm.page { return p }; return nil }()
        func pageButton(_ label: String, _ p: EditPage, _ x: CGFloat, _ y: CGFloat, labelColor: Color = Face.label) -> some View {
            ZStack {
                if page == p { RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.42)).frame(width: 62, height: 52).position(x: x, y: y - 9) }
                button(label, x, y, labelColor: labelColor) { pm.openPage(p) }
            }
        }
        func toggle(_ label: String, _ p: Param, _ x: CGFloat, _ y: CGFloat) -> some View {
            button(label, x, y, led: e[p] != 0) { pm.toggle(p) }
        }
        return ZStack(alignment: .topLeading) {
            Face.section.frame(width: 712, height: 398).clipShape(RoundedRectangle(cornerRadius: 6)).position(x: 766, y: 519)
            FlowLines().stroke(Face.flow, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
            FlowArrows().fill(Face.flow)
            Color(red: 0.87, green: 0.87, blue: 0.87).frame(width: 60, height: 207).position(x: 553, y: 441.5)
            ForEach(0..<3, id: \.self) { i in
                let y = 372 + CGFloat(i) * 76.5
                if page == .osc(i) { RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.6)).frame(width: 56, height: 50).position(x: 553, y: y - 9) }
                PanelLabel(text: "OSC \(i + 1)", color: .black).at(553, y - 24)
                Cap { pm.openPage(.osc(i)) }.at(553, y)
                pageButton("DCA \(i + 1)", .dca(i), 686, y)
            }
            PanelLabel(text: "Sync").at(442, 409)
            Cap(led: e[.prog(.sync)] != 0) { pm.toggle(.prog(.sync)) }.at(487, 409)
            PanelLabel(text: "AM").at(620, 386)
            Cap(led: e[.prog(.am)] != 0) { pm.toggle(.prog(.am)) }.at(619, 409)
            pageButton("Filter", .filter, 818, 448)
            pageButton("DCA 4", .dca4, 939, 448)
            PanelLabel(text: "Left / Mono", color: Face.flow).at(1068, 398)
            PanelLabel(text: "Right", color: Face.flow).at(1050, 455)

            ForEach(0..<3, id: \.self) { i in pageButton("LFO \(i + 1)", .lfo(i), 508 + CGFloat(i) * 89, 612) }
            ForEach(0..<4, id: \.self) { i in pageButton("ENV \(i + 1)", .env(i), 464 + CGFloat(i) * 89, 689) }
            ZStack {
                if page == .modes { RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.42)).frame(width: 62, height: 52).position(x: 856, y: 603) }
                button("Mono", 856, 612, led: e[.prog(.mono)] != 0) { pm.openPage(.modes) }
            }
            pageButton("Split", .splitLayer, 856, 689)
            PanelLabel(text: "RESTART").at(1025, 552)
            Rectangle().fill(Color(white: 0.6)).frame(width: 128, height: 1.5).position(x: 1025, y: 566)
            toggle("VC", .prog(.vc), 982, 612)
            toggle("ENV", .prog(.envrs), 1068, 612)
            toggle("OSC", .prog(.oscrs), 982, 689)
            toggle("CYC", .prog(.cyc), 1068, 689)
            PanelLabel(text: "VOICE").at(766, 752)
        }
    }

    // MARK: Multi mixer

    var multiSection: some View {
        let s = m.multiEdit
        return ZStack(alignment: .topLeading) {
            Button("Split map") { splitMap = true }.buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(Face.label.opacity(0.8))
                .at(1085, 290)
            RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.05))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.black, lineWidth: 3))
                .frame(width: 806, height: 174).position(x: 723, y: 412)
            ForEach(0..<9, id: \.self) { i in strip(i, s) }
        }
    }

    func strip(_ i: Int, _ s: MultiSetupV2) -> some View {
        let x = 320 + 89.4 * CGFloat(i) + 44.7
        let st = s.synths[i]
        let audible = s.isAudible(i)
        let sel = m.selectedSynth == i
        let c = Panel.vfd.opacity(audible ? 1 : 0.45)
        func cell(_ text: String, _ y: CGFloat, _ f: PanelModel.StripField?, boxed: Bool = false) -> some View {
            Button { pm.selectStrip(i, field: f) } label: {
                Text(text).font(.system(size: 14, weight: .regular, design: .monospaced)).foregroundStyle(c)
                    .padding(.horizontal, 4).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 3).fill(boxed ? Panel.vfd.opacity(0.18) : .clear))
                    .overlay(alignment: .bottom) { if sel && pm.stripField == f && f != nil { Rectangle().fill(Panel.vfd).frame(height: 1.5).offset(y: 2) } }
                    .fixedSize()
                    .frame(width: 84, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .at(x, y)
        }
        let name = m.synthName(i, in: s)
        let range = String(format: "%03d-%03d", st.splitLow, st.splitHigh)
        return ZStack(alignment: .topLeading) {
            if sel { RoundedRectangle(cornerRadius: 5).fill(Color(white: 0.27)).frame(width: 88, height: 222).position(x: x, y: 610) }
            PanelLabel(text: "\(i + 1)", color: Color(white: 0.6)).at(x, 313)
            if i > 0 { Rectangle().fill(Panel.vfd.opacity(0.25)).frame(width: 1, height: 170).position(x: x - 44.7, y: 412) }
            cell(name, 349, nil, boxed: sel && pm.page == .multiProgram)
            HStack(spacing: 0) {
                Button { pm.selectStrip(i, field: .low) } label: {
                    Text(String(range.prefix(3)))
                        .overlay(alignment: .bottom) { if sel && pm.stripField == .low { Rectangle().fill(Panel.vfd).frame(height: 1.5).offset(y: 2) } }
                        .frame(height: 34).contentShape(Rectangle())
                }.buttonStyle(.plain)
                Text("-")
                Button { pm.selectStrip(i, field: .high) } label: {
                    Text(String(range.suffix(3)))
                        .overlay(alignment: .bottom) { if sel && pm.stripField == .high { Rectangle().fill(Panel.vfd).frame(height: 1.5).offset(y: 2) } }
                        .frame(height: 34).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            .font(.system(size: 14, design: .monospaced)).foregroundStyle(c).fixedSize().at(x, 391)
            cell(String(format: "TR:%@%02d", st.transpose < 0 ? "-" : "+", abs(st.transpose)), 433, .transpose)
            cell("\(st.level)", 475, .level)

            ForEach(0..<3, id: \.self) { k in
                let bx = x - 27 + CGFloat(k) * 27
                PanelLabel(text: ["M", "S", "X"][k], color: Color(white: 0.7), size: 13).at(bx, 513)
                let on = k == 0 ? st.mute : (k == 1 ? s.solo == i : st.x)
                Cap(led: on, width: 24, height: 20) {
                    switch k {
                    case 0: m.multiEdit.synths[i].mute.toggle()
                    case 1: m.multiEdit.solo = s.solo == i ? nil : i
                    default: m.multiEdit.synths[i].x.toggle()
                    }
                    m.markMultiEdited(); m.applyMixerLive()
                }.at(bx, 532)
            }
            MixerFader(value: st.level) { v in
                m.multiEdit.synths[i].level = v; m.markMultiEdited(); m.applyMixerLive()
            }
            .frame(width: 60, height: 160).position(x: x, y: 633)
            PanelLabel(text: "SYNTH \(i + 1)").at(x, 752)
        }
    }
}

extension PanelModel {
    var isWritePage: Bool {
        switch page { case .write, .multiWrite: return true; default: return false }
    }
}

// MARK: Signal flow

struct FlowLines: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        func l(_ pts: [(CGFloat, CGFloat)]) { p.addLines(pts.map { CGPoint(x: $0.0, y: $0.1) }) }
        let ys: [CGFloat] = [372, 448.5, 525]
        for y in ys { l([(575, y), (664, y)]) }
        l([(708, 372), (717, 372), (787, 442), (796, 448.5)])
        l([(708, 448.5), (796, 448.5)])
        l([(708, 525), (717, 525), (787, 455), (796, 448.5)])
        l([(840, 448.5), (917, 448.5)])
        l([(961, 445), (972, 445), (1015, 402), (1030, 402)])
        l([(961, 452), (972, 455), (1030, 455)])
        l([(510, 372), (486, 372), (486, 448.5), (510, 448.5)])
        l([(575, 384), (590, 384), (603, 396)])
        l([(633, 421), (650, 441), (664, 441)])
        return p
    }
}

struct FlowArrows: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        func tri(_ x: CGFloat, _ y: CGFloat, left: Bool) {
            let d: CGFloat = left ? -1 : 1
            p.move(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x - 9 * d, y: y - 5)); p.addLine(to: CGPoint(x: x - 9 * d, y: y + 5)); p.closeSubpath()
        }
        tri(499, 372, left: true)
        tri(522, 448.5, left: false)
        return p
    }
}

struct Triangle: Shape {
    let up: Bool
    func path(in r: CGRect) -> Path {
        var p = Path()
        if up { p.move(to: CGPoint(x: r.midX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)) }
        else { p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.midX, y: r.maxY)) }
        p.closeSubpath()
        return p
    }
}

// MARK: Controls

/// The DATA ENTRY slider: moves the selected parameter.
struct DataSlider: View {
    let value: Double?
    let onChange: (Double) -> Void

    var body: some View {
        GeometryReader { g in
            let h = g.size.height - 40
            let v = value ?? 0
            let y = 20 + h * (1 - v)
            ZStack {
                ForEach(0..<13, id: \.self) { i in
                    let ty = 20 + h * CGFloat(i) / 12
                    Rectangle().fill(Color(white: 0.5)).frame(width: 10, height: 1).position(x: 6, y: ty)
                    Rectangle().fill(Color(white: 0.5)).frame(width: 10, height: 1).position(x: g.size.width - 6, y: ty)
                }
                RoundedRectangle(cornerRadius: 4).fill(Color(white: 0.08)).frame(width: 46, height: g.size.height).position(x: g.size.width / 2, y: g.size.height / 2)
                Rectangle().fill(Color.black).frame(width: 4, height: h).position(x: g.size.width / 2, y: g.size.height / 2)
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(colors: [Color(white: 0.25), Color(white: 0.1)], startPoint: .top, endPoint: .bottom))
                    .overlay(Rectangle().fill(Color(white: 0.9)).frame(width: 26, height: 3))
                    .frame(width: 36, height: 42)
                    .shadow(color: .black, radius: 3, y: 2)
                    .position(x: g.size.width / 2, y: y)
                    .opacity(value == nil ? 0.45 : 1)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                onChange(max(0, min(1, 1 - (d.location.y - 20) / h)))
            })
        }
    }
}

/// A Multi strip fader, 0-127.
struct MixerFader: View {
    let value: Int
    let onChange: (Int) -> Void
    var body: some View {
        GeometryReader { g in
            let h = g.size.height - 24
            let y = 12 + h * (1 - CGFloat(value) / 127)
            ZStack {
                ForEach(0..<12, id: \.self) { i in
                    Rectangle().fill(Color(white: 0.45)).frame(width: 40, height: 1).position(x: g.size.width / 2, y: 12 + h * CGFloat(i) / 11)
                }
                Rectangle().fill(Color.black).frame(width: 4, height: g.size.height).position(x: g.size.width / 2, y: g.size.height / 2)
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(colors: [Color(white: 0.28), Color(white: 0.1)], startPoint: .top, endPoint: .bottom))
                    .overlay(Rectangle().fill(Color(white: 0.9)).frame(width: 20, height: 3))
                    .frame(width: 28, height: 26).shadow(color: .black, radius: 2, y: 2)
                    .position(x: g.size.width / 2, y: y)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                onChange(max(0, min(127, Int(((1 - (d.location.y - 12) / h) * 127).rounded()))))
            })
            .accessibilityElement().accessibilityLabel("Level").accessibilityValue("\(value)")
            .accessibilityAdjustableAction { dir in onChange(max(0, min(127, value + (dir == .increment ? 4 : -4)))) }
        }
    }
}

/// MOD wheel: sends the mod wheel controller.
struct ModWheel: View {
    let onChange: (Int) -> Void
    @State private var value = 0
    var body: some View {
        GeometryReader { g in
            ZStack {
                RoundedRectangle(cornerRadius: 5).fill(Color(white: 0.07))
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(colors: [Color(white: 0.06), Color(white: 0.22), Color(white: 0.06)], startPoint: .top, endPoint: .bottom))
                    .padding(6)
                VStack(spacing: 3) { ForEach(0..<24, id: \.self) { _ in Rectangle().fill(Color.black.opacity(0.5)).frame(height: 1.2) } }
                    .padding(.horizontal, 9).padding(.vertical, 12)
                    .offset(y: CGFloat(value % 8) * -0.5)
                RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.3))
                    .frame(width: g.size.width - 14, height: 10)
                    .position(x: g.size.width / 2, y: 12 + (g.size.height - 24) * (1 - CGFloat(value) / 127))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    let v = max(0, min(127, Int(((1 - (d.location.y - 12) / (g.size.height - 24)) * 127).rounded())))
                    if v != value { value = v; onChange(v) }
                })
        }
    }
}

/// 61 keys, C2 to C7 (notes 36-96), played with the mouse; one note at a time.
struct KeyboardStrip: View {
    let onNote: (Int, Bool) -> Void
    @State private var held: Int?
    let low = 36, high = 96

    var body: some View {
        GeometryReader { g in
            let whites = (low...high).filter { !Self.isBlack($0) }
            let ww = (g.size.width - 40) / CGFloat(whites.count)
            let kh = g.size.height - 16
            ZStack(alignment: .topLeading) {
                Color(white: 0.09)
                ForEach(Array(whites.enumerated()), id: \.offset) { i, n in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(held == n ? Color(white: 0.78) : Color(white: 0.94))
                        .frame(width: ww - 1.5, height: kh)
                        .offset(x: 20 + CGFloat(i) * ww, y: 8)
                }
                ForEach((low...high).filter(Self.isBlack), id: \.self) { n in
                    let i = whites.firstIndex(of: n - 1) ?? 0
                    RoundedRectangle(cornerRadius: 2)
                        .fill(held == n ? Color(white: 0.35) : Color(white: 0.06))
                        .frame(width: ww * 0.6, height: kh * 0.6)
                        .offset(x: 20 + CGFloat(i + 1) * ww - ww * 0.3, y: 8)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    let n = note(at: d.location, ww: ww, kh: kh, whites: whites)
                    if n != held {
                        if let h = held { onNote(h, false) }
                        held = n
                        if let n { onNote(n, true) }
                    }
                }
                .onEnded { _ in if let h = held { onNote(h, false) }; held = nil })
        }
    }

    static func isBlack(_ n: Int) -> Bool { [1, 3, 6, 8, 10].contains(n % 12) }

    func note(at p: CGPoint, ww: CGFloat, kh: CGFloat, whites: [Int]) -> Int? {
        let x = p.x - 20, y = p.y - 8
        guard x >= 0, y >= 0, y <= kh else { return nil }
        let i = Int(x / ww)
        guard i < whites.count else { return nil }
        if y < kh * 0.6 {
            let frac = x / ww - CGFloat(i)
            let w = whites[i]
            if frac > 0.7, Self.isBlack(w + 1), w + 1 <= high { return w + 1 }
            if frac < 0.3, Self.isBlack(w - 1), w - 1 >= low { return w - 1 }
        }
        return whites[i]
    }
}

/// Keeps the window in the panel's proportions, like an aspect-ratio lock: a drag on
/// either edge resizes the window proportionally and it stays where it is left.
/// The sidebar keeps its own width, so the lock is on the panel area, not the window.
struct WindowFitter: NSViewRepresentable {
    let aspect: CGFloat

    final class FitView: NSView {
        var aspect: CGFloat = 0.68
        private var fitting = false
        private var last: NSSize = .zero

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            last = .zero
            scheduleFit()
        }
        override func setFrameSize(_ s: NSSize) {
            super.setFrameSize(s)
            if window?.inLiveResize == true { fit() } else { scheduleFit() }
        }

        /// Outside a drag (sidebar shown or hidden, page switch), wait for the layout to settle.
        func scheduleFit() {
            NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(fitLater), object: nil)
            perform(#selector(fitLater), with: nil, afterDelay: 0.35)
        }
        @objc private func fitLater() { fit() }

        /// The window's smallest content size (as set on the main view).
        static let minContent = NSSize(width: 940, height: 640)

        func fit() {
            guard !fitting, !Shared.isPlugin, let w = window, w.styleMask.contains(.resizable),
                  !w.styleMask.contains(.fullScreen), bounds.width > 100, bounds.height > 100 else { return }
            let size = bounds.size
            defer { last = bounds.size }
            // Space the window adds around the panel (the sidebar, the title bar).
            let content = w.contentLayoutRect.size
            let extraW = max(0, content.width - size.width), extraH = max(0, content.height - size.height)
            let minW = Self.minContent.width - extraW, minH = Self.minContent.height - extraH
            // Which edge is the person dragging? Follow that one and fit the other.
            let dw = abs(size.width - last.width) * aspect, dh = abs(size.height - last.height)
            var target: NSSize
            if w.inLiveResize && last != .zero && dh > dw {
                target = NSSize(width: (size.height / aspect).rounded(), height: size.height)
            } else {
                target = NSSize(width: size.width, height: (size.width * aspect).rounded())
            }
            // Never below the minimum size: grow both sides instead.
            if target.height < minH { target = NSSize(width: (minH / aspect).rounded(), height: minH) }
            if target.width < minW { target = NSSize(width: minW, height: (minW * aspect).rounded()) }
            let dW = target.width - size.width, dH = target.height - size.height
            guard abs(dW) > 1 || abs(dH) > 1 else { return }
            var f = w.frame
            f.size.width += dW
            f.size.height += dH
            f.origin.y -= dH
            if let screen = w.screen?.visibleFrame {
                if f.height > screen.height || f.width > screen.width { return }
                if f.minY < screen.minY { f.origin.y = screen.minY }
                if f.maxX > screen.maxX { f.origin.x = max(screen.minX, screen.maxX - f.width) }
            }
            fitting = true
            w.setFrame(f, display: true, animate: false)
            fitting = false
        }
    }

    func makeNSView(context: Context) -> FitView { let v = FitView(); v.aspect = aspect; return v }
    func updateNSView(_ v: FitView, context: Context) { v.aspect = aspect; v.scheduleFit() }
}
