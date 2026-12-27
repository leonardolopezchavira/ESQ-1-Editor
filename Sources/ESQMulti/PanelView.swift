import SwiftUI
import AppKit
import CoreText
import ESQCore

/// Colors of the front panel: worn near-black steel, bone lettering, the green display as
/// the main light, and red only for what is selected.
enum Face {
    static let panel = Color(red: 0.110, green: 0.106, blue: 0.102)
    static let bone = Color(red: 0.847, green: 0.812, blue: 0.741)
    static let label = Color(red: 0.788, green: 0.761, blue: 0.710)
    static let bright = Color(red: 1.0, green: 0.953, blue: 0.875)      // the label of a selected key
    static let quiet = Color(red: 0.592, green: 0.561, blue: 0.510)
    static let red = Color(red: 0.933, green: 0.227, blue: 0.173)
    static let flow = Color(red: 0.651, green: 0.604, blue: 0.514)
    static let tick = Color(red: 0.420, green: 0.396, blue: 0.357)
    static let yellow = Color(red: 0.878, green: 0.722, blue: 0.282)    // the ESQ-1's Voice key
    static let blue = Color(red: 0.353, green: 0.620, blue: 0.808)      // the ESQ-1's Multi key
    static let led = Panel.vfd
    static let vfdQuiet = Color(red: 0.302, green: 0.612, blue: 0.518)  // the display text of a muted Synth
    static let groove = Color(red: 0.043, green: 0.039, blue: 0.039)
    /// The light comes from the upper left: edges that face it catch this.
    static let edge = Color(red: 1.0, green: 0.94, blue: 0.86)
}

/// The panel's typefaces and steel grain, bundled in the app's and the plug-in's Resources.
enum PanelAssets {
    private final class Token {}
    private static let bundle = Bundle(for: Token.self)

    /// Registers the typefaces for this process, once. Without them (`swift run`) the system font shows.
    static let fontsReady: Bool = {
        let urls = bundle.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? []
        for u in urls { CTFontManagerRegisterFontsForURL(u as CFURL, .process, nil) }
        return !urls.isEmpty
    }()

    static let steel: NSImage? = bundle.url(forResource: "steel", withExtension: "png").flatMap { NSImage(contentsOf: $0) }

    static func font(_ name: String, _ size: CGFloat) -> Font {
        _ = fontsReady
        return .custom(name, fixedSize: size)
    }
    static let label = font("BarlowCondensed-Medium", 18)
    static let heading = font("Oswald-Medium", 18)
    static let title = font("Oswald-SemiBold", 27)
    static let titleLight = font("Oswald-Light", 27)
}

/// A panel key: black, or bone for the keys that store or change a value. A selected key
/// sinks in and shows a red bar; a toggle has a green LED.
struct Cap: View {
    let name: String
    var bone = false
    var on = false
    var led: Bool? = nil
    var stripe: Color? = nil
    var arrowUp: Bool? = nil
    var width: CGFloat = 50
    var height: CGFloat = 26
    var action: () -> Void

    private var face: LinearGradient {
        let colors: [Color]
        if on { colors = [Color(red: 0.122, green: 0.102, blue: 0.098), Color(red: 0.165, green: 0.110, blue: 0.102)] }
        else if bone { colors = [Color(red: 0.867, green: 0.831, blue: 0.761), Color(red: 0.725, green: 0.686, blue: 0.612)] }
        else { colors = [Color(red: 0.227, green: 0.220, blue: 0.208), Color(red: 0.122, green: 0.114, blue: 0.110)] }
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }

    var body: some View {
        Button(action: action) {
            let shape = RoundedRectangle(cornerRadius: 3)
            ZStack {
                shape.fill(Color(red: 0.039, green: 0.035, blue: 0.035)).padding(-2)
                    .shadow(color: on ? Face.red.opacity(0.35) : .black.opacity(0.6), radius: on ? 7 : 3, x: on ? 0 : 2, y: on ? 0 : 4)
                if on {
                    shape.fill(face.shadow(.inner(color: .black.opacity(0.75), radius: 2.5, x: 0, y: 3)))
                } else {
                    shape.fill(face.shadow(.inner(color: Face.edge.opacity(bone ? 0.55 : 0.17), radius: 0, x: 1, y: 1))
                                   .shadow(.inner(color: .black.opacity(0.4), radius: 1, x: -1, y: -2)))
                }
                if let stripe {
                    RoundedRectangle(cornerRadius: 1).fill(stripe).frame(width: width - 14, height: 4).offset(y: -height / 2 + 7)
                }
                if on {
                    RoundedRectangle(cornerRadius: 1).fill(Face.red).frame(width: width - 14, height: 4)
                        .shadow(color: Face.red.opacity(0.9), radius: 4.5).offset(y: height / 2 - 8)
                }
                if let led {
                    Circle().fill(led ? Face.led : Face.groove).frame(width: 6, height: 6)
                        .shadow(color: led ? Face.led.opacity(0.8) : .clear, radius: 3.5).offset(y: -height / 2 + 8)
                }
                if let arrowUp { Triangle(up: arrowUp).fill(Face.panel).frame(width: 16, height: 9) }
            }
            .frame(width: width, height: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(name)
        .accessibilityValue(led.map { $0 ? "On" : "Off" } ?? "")
        .accessibilityAddTraits(on ? .isSelected : [])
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
    var body: some View { Text(text).font(PanelAssets.label).tracking(0.3).foregroundStyle(color).fixedSize() }
}

/// A section name over an engraved line, from x0 to x1.
struct SectionHeading: View {
    let text: String
    let x0: CGFloat, x1: CGFloat
    var body: some View {
        ZStack(alignment: .topLeading) {
            Text(text).font(PanelAssets.heading).tracking(2.5).foregroundStyle(Face.bone).fixedSize()
                .frame(width: x1 - x0, alignment: .leading).position(x: (x0 + x1) / 2, y: 295)
                .accessibilityAddTraits(.isHeader)
            Groove(width: x1 - x0).position(x: (x0 + x1) / 2, y: 315)
        }
        .allowsHitTesting(false)
    }
}

/// A line milled into the panel.
struct Groove: View {
    let width: CGFloat
    var body: some View {
        VStack(spacing: 0) { Face.groove.frame(height: 2); Face.edge.opacity(0.09).frame(height: 1) }.frame(width: width)
    }
}

/// A display window: dark glass set into the panel, with a faint reflection.
struct Glass: View {
    var reflection = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5)
        shape.fill(LinearGradient(colors: [Color(red: 0.051, green: 0.071, blue: 0.063), Color(red: 0.020, green: 0.026, blue: 0.026)],
                                  startPoint: .top, endPoint: .center)
                .shadow(.inner(color: .black, radius: 6, x: 3, y: 5)))
            .overlay {
                if reflection {
                    GeometryReader { g in
                        Path { p in
                            p.addLines([.zero, CGPoint(x: g.size.width * 0.29, y: 0), CGPoint(x: g.size.width * 0.24, y: g.size.height), CGPoint(x: 0, y: g.size.height)])
                        }
                        .fill(LinearGradient(colors: [Face.edge.opacity(0.055), Face.edge.opacity(0.018)], startPoint: .leading, endPoint: .trailing))
                    }
                    .clipShape(shape)
                }
            }
            .overlay(shape.stroke(Color.black, lineWidth: 1))
            .background(shape.fill(Face.edge.opacity(0.13)).padding(-1).offset(x: 1, y: 1))
    }
}

extension View {
    func at(_ x: CGFloat, _ y: CGFloat) -> some View { position(x: x, y: y) }
}

/// The whole front panel, drawn in a 1160 × 792 design space and scaled to fit,
/// (KeyboardStrip below is kept for later but not shown.)
///
/// Everything below the display sits on one grid: 12 columns, half a soft-key spacing apart,
/// so the soft keys fall on every second column, and six rows.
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
                    steel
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

    // MARK: Grid

    static let charX: CGFloat = 66, charW: CGFloat = 1003 / 40
    static let pitch = charW * 3.5

    static func softKeyX(_ k: Int) -> CGFloat { charX + (CGFloat(PanelModel.fieldCols[k % 5]) + 3.5) * charW }
    static func col(_ k: Int) -> CGFloat { softKeyX(0) + CGFloat(k - 2) * pitch }
    static func row(_ r: Int) -> CGFloat { 366 + 70 * CGFloat(r) }
    /// The left edge of a section that starts at column k, and the right edge of the panel's content.
    static func left(_ k: Int) -> CGFloat { col(k) - pitch / 2 }
    static let rightEdge = col(11) + pitch / 2

    var steel: some View {
        ZStack {
            Face.panel
            if let img = PanelAssets.steel { Image(nsImage: img).resizable() }
            LinearGradient(colors: [Face.edge.opacity(0.075), Face.edge.opacity(0.015), .black.opacity(0.3)],
                           startPoint: UnitPoint(x: 0.3, y: 0), endPoint: UnitPoint(x: 0.7, y: 1))
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Display and soft keys

    var top: some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 7) {
                Text("ESQ-1").font(PanelAssets.title).foregroundStyle(Face.bone)
                Text("EDITOR").font(PanelAssets.titleLight).foregroundStyle(Face.quiet)
            }
            .tracking(1.6).fixedSize().frame(width: 200, alignment: .leading).position(x: 140, y: 53)

            ForEach(0..<10, id: \.self) { k in
                Cap(name: "Soft key \(k + 1)", width: 58) { pm.softKey(k) }
                    .compositingGroup().opacity(pm.softKeyActive(k) ? 1 : 0.5)
                    .at(Self.softKeyX(k), k < 5 ? 54 : 244)
            }

            HStack(spacing: 9) {
                Circle().fill(m.ready ? Face.led : Color.orange).frame(width: 8, height: 8)
                    .shadow(color: (m.ready ? Face.led : Color.orange).opacity(0.8), radius: 3.5)
                PanelLabel(text: m.ready ? "\(m.runningMode.rawValue.capitalized) mode" : "Connecting")
                if m.busy { ProgressView().controlSize(.mini) }
            }
            .frame(width: 200, alignment: .leading).position(x: 140, y: 244)

            Glass(reflection: true).frame(width: 1080, height: 130)
                .shadow(color: Panel.vfd.opacity(0.09), radius: 23)
                .position(x: 580, y: 149)
            let lines = pm.lines()
            VFDDisplay(top: lines.0, bottom: lines.1)
                .frame(width: 1003, height: 96).position(x: Self.charX + 501.5, y: 148)
        }
    }

    // MARK: BANKS

    var banks: some View {
        let multi = mixerShown
        let gSel = multi ? (pm.page == .multiProgram ? pm.group : pm.multiLetter) : pm.group
        let bSel = multi ? (pm.page == .multiProgram ? pm.bank : pm.multiNumber) : pm.bank
        return ZStack(alignment: .topLeading) {
            SectionHeading(text: "BANKS", x0: Self.left(0), x1: Self.left(2) - 18)
            key("Compare", 0, 0, led: multi ? m.multiComparing : m.comparing) { pm.compareButton() }
            key("Write", 1, 0, bone: true, on: pm.isWritePage) { pm.writeButton() }
            key("Multi", 0, 1, on: multi, stripe: Face.blue) {
                if m.runningMode == .multi { pm.showMixer = true; pm.page = .multiSetups } else { askRestartInMulti() }
            }
            key("Setup", 1, 1) { openSetup() }
            key("Voice", 0, 2, on: !multi, stripe: Face.yellow) {
                pm.showMixer = false
                if case .param = pm.page {} else { pm.page = .select }
            }
            ForEach(0..<4, id: \.self) { b in key("\(b + 1)", 1, 2 + b, on: b == bSel) { pm.bankButton(b) } }
            if multi {
                ForEach(0..<3, id: \.self) { g in key(["A", "B", "C"][g], 0, 3 + g, on: g == gSel) { pm.groupButton(g) } }
            } else {
                key("Cart A", 0, 3, on: gSel == 1) { pm.groupButton(1) }
                key("Cart B", 0, 4, on: gSel == 2) { pm.groupButton(2) }
                key("Internal", 0, 5, on: gSel == 0) { pm.groupButton(0) }
            }
        }
    }

    /// A key and its label at a column and row of the grid.
    func key(_ label: String, _ c: Int, _ r: Int, bone: Bool = false, on: Bool = false, led: Bool? = nil,
             stripe: Color? = nil, action: @escaping () -> Void) -> some View {
        ZStack {
            PanelLabel(text: label, color: on ? Face.bright : Face.label).at(Self.col(c), Self.row(r) - 27).accessibilityHidden(true)
            Cap(name: label, bone: bone, on: on, led: led, stripe: stripe, action: action).at(Self.col(c), Self.row(r))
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
        let x = Self.col(2)
        return ZStack(alignment: .topLeading) {
            SectionHeading(text: mixerShown ? "ENTRY" : "DATA ENTRY", x0: Self.left(2), x1: mixerShown ? Self.left(3) - 12 : Self.left(4) - 18)
            PanelLabel(text: "Mod").at(x, Self.row(0) - 27)
            ModWheel { v in m.playFromPanel([0xB0, 1, UInt8(v)]) }.frame(width: 46, height: 176).position(x: x, y: 444)
            Cap(name: "Value up", bone: true, arrowUp: true, height: 40) { pm.step(1) }.at(x, Self.row(4) - 6)
            Cap(name: "Value down", bone: true, arrowUp: false, height: 40) { pm.step(-1) }.at(x, Self.row(5) - 6)
        }
    }

    var dataEntrySlider: some View {
        DataSlider(value: pm.sliderValue, onChange: { pm.setSlider($0) })
            .frame(width: 70, height: 373).position(x: Self.col(3), y: 542.5)
    }

    // MARK: VOICE

    var voiceSection: some View {
        let e = m.edit
        let page: EditPage? = { if case .param(let p) = pm.page { return p }; return nil }()
        let between = (Self.row(0) + Self.row(1)) / 2      // Sync and AM sit between the oscillators they join
        func pageKey(_ label: String, _ p: EditPage, _ c: Int, _ r: Int) -> some View {
            key(label, c, r, on: page == p) { pm.openPage(p) }
        }
        func toggle(_ label: String, _ p: Param, _ c: Int, _ r: Int) -> some View {
            key(label, c, r, led: e[p] != 0) { pm.toggle(p) }
        }
        func joint(_ label: String, _ p: Param, _ c: Int) -> some View {
            ZStack {
                PanelLabel(text: label).frame(width: 60, alignment: .leading).at(Self.col(c) + 61, between - 11).accessibilityHidden(true)
                Cap(name: label, led: e[p] != 0) { pm.toggle(p) }.at(Self.col(c), between)
            }
        }
        return ZStack(alignment: .topLeading) {
            SectionHeading(text: "VOICE", x0: Self.left(4), x1: Self.rightEdge)
            FlowLines().stroke(Face.flow, style: StrokeStyle(lineWidth: 2, lineJoin: .round)).allowsHitTesting(false)
            FlowArrows().fill(Face.flow).allowsHitTesting(false)
            ForEach(0..<3, id: \.self) { i in
                pageKey("Osc \(i + 1)", .osc(i), 5, i)
                pageKey("DCA \(i + 1)", .dca(i), 7, i)
            }
            joint("Sync", .prog(.sync), 4)
            joint("AM", .prog(.am), 6)
            pageKey("Filter", .filter, 8, 1)
            pageKey("DCA 4", .dca4, 9, 1)
            PanelLabel(text: "Left / Mono").frame(width: 100, alignment: .leading).at(Self.col(10) + 52, Self.row(0))
            PanelLabel(text: "Right").frame(width: 100, alignment: .leading).at(Self.col(10) + 52, Self.row(2))

            ForEach(0..<3, id: \.self) { i in pageKey("LFO \(i + 1)", .lfo(i), 4 + i, 4) }
            ForEach(0..<4, id: \.self) { i in pageKey("Env \(i + 1)", .env(i), 4 + i, 5) }
            key("Mono", 9, 4, on: page == .modes, led: e[.prog(.mono)] != 0) { pm.openPage(.modes) }
            pageKey("Split", .splitLayer, 9, 5)
            let restartX = (Self.col(10) + Self.col(11)) / 2
            Text("RESTART").font(PanelAssets.heading).tracking(2.5).foregroundStyle(Face.bone).fixedSize().at(restartX, Self.row(3) + 2)
            Groove(width: Self.pitch + 50).at(restartX, Self.row(3) + 16)
            toggle("VC", .prog(.vc), 10, 4)
            toggle("Env", .prog(.envrs), 11, 4)
            toggle("Osc", .prog(.oscrs), 10, 5)
            toggle("Cyc", .prog(.cyc), 11, 5)
        }
    }

    // MARK: Multi mixer

    var multiSection: some View {
        let s = m.multiEdit
        let x0 = Self.left(3), x1 = Self.rightEdge
        return ZStack(alignment: .topLeading) {
            SectionHeading(text: "SYNTHS", x0: x0, x1: x1)
            Button { splitMap = true } label: {
                Text("Split map").font(PanelAssets.label).tracking(0.3).underline().foregroundStyle(Face.label)
                    .frame(width: 100, height: 32, alignment: .trailing).contentShape(Rectangle())
            }
            .buttonStyle(.plain).at(x1 - 50, 294)
            Glass().frame(width: x1 - x0, height: 150).position(x: (x0 + x1) / 2, y: 431)
            ForEach(0..<9, id: \.self) { i in strip(i, s) }
        }
    }

    func strip(_ i: Int, _ s: MultiSetupV2) -> some View {
        let x = Self.col(3 + i)
        let st = s.synths[i]
        let sel = m.selectedSynth == i
        let c = s.isAudible(i) ? Panel.vfd : Face.vfdQuiet
        func underline(_ f: PanelModel.StripField) -> some View {
            Rectangle().fill(sel && pm.stripField == f ? Panel.vfd : .clear).frame(height: 1.5).offset(y: 1)
        }
        func cell(_ text: String, _ r: Int, _ f: PanelModel.StripField?, boxed: Bool = false) -> some View {
            Button { pm.selectStrip(i, field: f) } label: {
                Text(text).lineLimit(1).minimumScaleFactor(0.7)
                    .overlay(alignment: .bottom) { if let f { underline(f) } }
                    .padding(.horizontal, 4).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 3).fill(boxed ? Panel.vfd.opacity(0.18) : .clear))
                    .frame(width: 84, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .at(x, 378 + 35.5 * CGFloat(r))
        }
        func bound(_ text: String, _ f: PanelModel.StripField) -> some View {
            Button { pm.selectStrip(i, field: f) } label: {
                Text(text).overlay(alignment: .bottom) { underline(f) }.frame(height: 34).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
        return ZStack(alignment: .topLeading) {
            if sel {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(red: 0.071, green: 0.067, blue: 0.063).shadow(.inner(color: .black.opacity(0.8), radius: 3.5, x: 3, y: 4)))
                    .frame(width: 84, height: 226).position(x: x, y: 627)
                Rectangle().fill(Face.red).frame(width: 50, height: 4).shadow(color: Face.red.opacity(0.9), radius: 4.5).position(x: x, y: 351)
            }
            Text("\(i + 1)").font(PanelAssets.heading).foregroundStyle(sel ? Face.bright : Face.label).at(x, 335)
            if i > 0 { Rectangle().fill(Panel.vfd.opacity(0.22)).frame(width: 1, height: 138).position(x: x - Self.pitch / 2, y: 431) }
            Group {
                cell(m.synthName(i, in: s), 0, nil, boxed: sel && pm.page == .multiProgram)
                HStack(spacing: 0) {
                    bound(String(format: "%03d", st.splitLow), .low)
                    Text("-")
                    bound(String(format: "%03d", st.splitHigh), .high)
                }
                .fixedSize().at(x, 413.5)
                cell(String(format: "TR %@%02d", st.transpose < 0 ? "-" : "+", abs(st.transpose)), 2, .transpose)
                cell("VOL \(st.level)", 3, .level)
            }
            .font(PanelAssets.label.monospacedDigit()).foregroundStyle(c)

            ForEach(0..<3, id: \.self) { k in
                let bx = x + CGFloat(k - 1) * 27
                let on = k == 0 ? st.mute : (k == 1 ? s.solo == i : st.x)
                PanelLabel(text: ["M", "S", "X"][k]).at(bx, 526).accessibilityHidden(true)
                // a muted Synth's key turns bone, so silence never looks like a lit "on" lamp
                Cap(name: "\(["Mute", "Solo", "Controllers"][k]) Synth \(i + 1)", bone: k == 0 && on, led: k == 0 && on ? nil : on, width: 23, height: 24) {
                    switch k {
                    case 0: m.multiEdit.synths[i].mute.toggle()
                    case 1: m.multiEdit.solo = s.solo == i ? nil : i
                    default: m.multiEdit.synths[i].x.toggle()
                    }
                    m.markMultiEdited(); m.applyMixerLive()
                }
                .help(["Mute", "Solo", "Mod wheel, pedal and pitch bend reach this Synth"][k])
                .at(bx, 549)
            }
            MixerFader(value: st.level) { v in
                m.multiEdit.synths[i].level = v; m.markMultiEdited(); m.applyMixerLive()
            }
            .frame(width: 60, height: 158).position(x: x, y: 653)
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
        func x(_ c: Int) -> CGFloat { PanelView.col(c) }
        let y = (0..<3).map { PanelView.row($0) }, mid = (y[0] + y[1]) / 2
        for r in y { l([(x(5) + 25, r), (x(7) - 25, r)]) }                                    // oscillators to DCAs
        l([(x(7) + 25, y[0]), (x(7) + 34, y[0]), (x(8) - 34, y[1]), (x(8) - 25, y[1])])       // DCAs to the filter
        l([(x(7) + 25, y[1]), (x(8) - 25, y[1])])
        l([(x(7) + 25, y[2]), (x(7) + 34, y[2]), (x(8) - 34, y[1])])
        l([(x(8) + 25, y[1]), (x(9) - 25, y[1])])
        l([(x(9) + 25, y[1] - 5), (x(9) + 38, y[1] - 5), (x(10) - 22, y[0]), (x(10) - 6, y[0])])   // outputs
        l([(x(9) + 25, y[1] + 5), (x(9) + 38, y[1] + 5), (x(10) - 22, y[2]), (x(10) - 6, y[2])])
        l([(x(4), mid - 13), (x(4), y[0]), (x(5) - 36, y[0])])                                // Sync
        l([(x(4), mid + 13), (x(4), y[1]), (x(5) - 36, y[1])])
        l([(x(6), y[0]), (x(6), mid - 13)])                                                   // AM
        l([(x(6), mid + 13), (x(6), y[1])])
        return p
    }
}

struct FlowArrows: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        for r in 0..<2 {
            let x = PanelView.col(5) - 29, y = PanelView.row(r)
            p.addLines([CGPoint(x: x, y: y), CGPoint(x: x - 10, y: y - 5), CGPoint(x: x - 10, y: y + 5)]); p.closeSubpath()
        }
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

/// The look shared by the data slider and the mixer faders: ticks, a slot and a knob.
struct FaderFace: View {
    let position: CGFloat          // 0 at the bottom, 1 at the top
    let ticks: Int
    let tickWidth: CGFloat
    let knob: CGSize

    var body: some View {
        GeometryReader { g in
            let x = g.size.width / 2, h = g.size.height - knob.height
            ZStack {
                ForEach(0..<ticks, id: \.self) { i in
                    let long = i == 0 || i == ticks - 1 || i == (ticks - 1) / 2
                    Rectangle().fill(Face.tick).frame(width: tickWidth * (long ? 1 : 0.7), height: 1)
                        .position(x: x, y: knob.height / 2 + h * CGFloat(i) / CGFloat(ticks - 1))
                }
                Capsule().fill(Face.edge.opacity(0.1)).frame(width: 14, height: g.size.height + 4).position(x: x + 1, y: g.size.height / 2 + 1)
                Capsule().fill(Face.panel).frame(width: 14, height: g.size.height + 4).position(x: x, y: g.size.height / 2)
                Capsule().fill(Color(red: 0.031, green: 0.027, blue: 0.027).shadow(.inner(color: .black, radius: 1.5, x: 2, y: 2)))
                    .frame(width: 10, height: g.size.height).position(x: x, y: g.size.height / 2)
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(stops: [
                        .init(color: Color(red: 0.290, green: 0.275, blue: 0.259), location: 0),
                        .init(color: Color(red: 0.169, green: 0.161, blue: 0.149), location: 0.44),
                        .init(color: Color(red: 0.078, green: 0.075, blue: 0.071), location: 0.5),
                        .init(color: Color(red: 0.204, green: 0.192, blue: 0.180), location: 0.56),
                        .init(color: Color(red: 0.129, green: 0.122, blue: 0.114), location: 1),
                    ], startPoint: .top, endPoint: .bottom).shadow(.inner(color: Face.edge.opacity(0.25), radius: 0, x: 1, y: 1)))
                    .overlay(Rectangle().fill(Face.bone).frame(width: knob.width - 8, height: 3))
                    .frame(width: knob.width, height: knob.height)
                    .shadow(color: .black.opacity(0.7), radius: 5, x: 3, y: 7)
                    .position(x: x, y: knob.height / 2 + h * (1 - position))
            }
        }
    }
}

/// The DATA ENTRY slider: moves the selected parameter.
struct DataSlider: View {
    let value: Double?
    let onChange: (Double) -> Void

    var body: some View {
        GeometryReader { g in
            FaderFace(position: CGFloat(value ?? 0), ticks: 13, tickWidth: 58, knob: CGSize(width: 40, height: 44))
                .compositingGroup().opacity(value == nil ? 0.45 : 1)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                    onChange(max(0, min(1, 1 - (d.location.y - 22) / (g.size.height - 44))))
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
            FaderFace(position: CGFloat(value) / 127, ticks: 11, tickWidth: 44, knob: CGSize(width: 34, height: 30))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                    onChange(max(0, min(127, Int(((1 - (d.location.y - 15) / (g.size.height - 30)) * 127).rounded()))))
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
                RoundedRectangle(cornerRadius: 5).fill(Face.edge.opacity(0.1)).offset(x: 1, y: 1)
                RoundedRectangle(cornerRadius: 5).fill(Color(red: 0.027, green: 0.024, blue: 0.024))
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(colors: [Color(red: 0.047, green: 0.043, blue: 0.043), Color(red: 0.231, green: 0.220, blue: 0.208),
                                                  Color(red: 0.165, green: 0.157, blue: 0.149), Color(red: 0.039, green: 0.035, blue: 0.035)],
                                         startPoint: .top, endPoint: .bottom))
                    .padding(7)
                VStack(spacing: 5) {
                    ForEach(0..<22, id: \.self) { _ in
                        VStack(spacing: 0) { Color.black.opacity(0.8).frame(height: 1); Face.edge.opacity(0.13).frame(height: 1) }
                    }
                }
                .padding(.horizontal, 7)
                .offset(y: CGFloat(value % 8) * -0.5)
                RoundedRectangle(cornerRadius: 2).fill(Face.bone)
                    .frame(width: g.size.width - 18, height: 9)
                    .position(x: g.size.width / 2, y: 16 + (g.size.height - 32) * (1 - CGFloat(value) / 127))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    let v = max(0, min(127, Int(((1 - (d.location.y - 16) / (g.size.height - 32)) * 127).rounded())))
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
