import SwiftUI
import AppKit
import CoreText
import ESQCore

/// The look shared by every page: dark polished metal, bone lettering, the green display as
/// the main light, and red only for what is selected.
enum Face {
    static let panel = Color(red: 0.110, green: 0.106, blue: 0.102)
    static let bone = Color(red: 0.890, green: 0.859, blue: 0.792)
    static let label = Color(red: 0.886, green: 0.863, blue: 0.812)
    static let bright = Color(red: 1.0, green: 0.953, blue: 0.875)      // the label of a selected key
    static let quiet = Color(red: 0.741, green: 0.714, blue: 0.655)
    static let red = Color(red: 0.933, green: 0.227, blue: 0.173)
    static let flow = Color(red: 0.96, green: 0.80, blue: 0.32)         // the ESQ-1's yellow signal lines
    static let tick = Color(red: 0.600, green: 0.580, blue: 0.545)
    static let yellow = Color(red: 0.878, green: 0.722, blue: 0.282)    // the ESQ-1's Voice key
    static let blue = Color(red: 0.353, green: 0.620, blue: 0.808)      // the ESQ-1's Multi key
    static let vfd = Color(red: 0.42, green: 0.93, blue: 0.77)
    static let vfdQuiet = Color(red: 0.302, green: 0.612, blue: 0.518)  // the display text of a muted Synth
    static let vfdDim = Color(red: 0.15, green: 0.35, blue: 0.33)
    static let led = vfd
    static let groove = Color(red: 0.043, green: 0.039, blue: 0.039)
    /// The light comes from the upper left: edges that face it catch this.
    static let edge = Color(red: 1.0, green: 0.94, blue: 0.86)
}

/// The typefaces and the brushed metal, bundled in the app's and the plug-in's Resources.
enum PanelAssets {
    private final class Token {}
    private static let bundle = Bundle(for: Token.self)

    /// Registers the typefaces for this process, once. Without them (`swift run`) the system font shows.
    static let fontsReady: Bool = {
        let urls = bundle.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? []
        for u in urls { CTFontManagerRegisterFontsForURL(u as CFURL, .process, nil) }
        return !urls.isEmpty
    }()

    /// A seamless tile, two pixels to a point so that the grain stays fine on a Retina display.
    static let metal: NSImage? = bundle.url(forResource: "metal", withExtension: "jpg").flatMap { NSImage(contentsOf: $0) }.map {
        $0.size = NSSize(width: 1024, height: 512)
        return $0
    }

    static func font(_ name: String, _ size: CGFloat) -> Font {
        _ = fontsReady
        return .custom(name, fixedSize: size)
    }
    // the front panel, in its own design units
    static let label = font("BarlowCondensed-Medium", 18)
    static let heading = font("Oswald-Medium", 18)
    static let title = font("Oswald-SemiBold", 27)
    static let titleLight = font("Oswald-Light", 27)
    // the other pages, in points
    static let body = font("BarlowCondensed-Medium", 16)
    static let small = font("BarlowCondensed-Medium", 14)
    static let section = font("Oswald-Medium", 15)
}

extension ProgramTag {
    /// The tag as the pages write it.
    var title: String { self == .fx ? label : label.capitalized }
}

// MARK: Surfaces

/// The plate every page is made of: dark metal, brushed from side to side and polished. The room's
/// lights show in it as upright bands, as they do on metal brushed this way.
struct MetalPlate: View {
    /// A narrow piece, such as the sidebar, catches one light only.
    var narrow = false

    private var lights: Gradient {
        let bands: [(CGFloat, Double)] = narrow
            ? [(0, 0.05), (0.45, 0.35), (0.7, 0.15), (1, 0)]
            : [(0, 0.05), (0.07, 0.24), (0.15, 0.55), (0.20, 0.48), (0.28, 0.16), (0.42, 0), (0.52, 0.14), (0.60, 0.40),
               (0.66, 0.18), (0.74, 0.06), (0.85, 0.54), (0.90, 0.42), (1, 0.05)]
        return Gradient(stops: bands.map { .init(color: Color(white: $0.1), location: $0.0) })
    }

    var body: some View {
        ZStack {
            Color(red: 0.158, green: 0.161, blue: 0.166)
            if let img = PanelAssets.metal { Image(nsImage: img).resizable(resizingMode: .tile) }
            // dodging brightens the grain with the plate, so the lights glint in the brush marks
            LinearGradient(gradient: lights, startPoint: UnitPoint(x: 0, y: 0.42), endPoint: UnitPoint(x: 1, y: 0.58))
                .blendMode(.colorDodge)
            LinearGradient(stops: [.init(color: .white.opacity(0.03), location: 0), .init(color: .black.opacity(0), location: 0.3),
                                   .init(color: .black.opacity(0.34), location: 1)], startPoint: .top, endPoint: .bottom)
        }
        .compositingGroup()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A line milled into the panel.
struct Groove: View {
    var width: CGFloat? = nil
    var body: some View {
        VStack(spacing: 0) { Face.groove.frame(height: 2); Face.edge.opacity(0.28).frame(height: 1) }.frame(width: width)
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
            .background(shape.fill(Face.edge.opacity(0.34)).padding(-1).offset(x: 1, y: 1))
    }
}

/// The body of a key: black, bone or the ESQ-1's grey, raised, or sunk in when it is selected.
struct KeyFace: View {
    var bone = false
    var grey = false
    var on = false

    private var face: LinearGradient {
        let colors: [Color]
        if on { colors = [Color(red: 0.122, green: 0.102, blue: 0.098), Color(red: 0.165, green: 0.110, blue: 0.102)] }
        else if bone { colors = [Color(red: 0.867, green: 0.831, blue: 0.761), Color(red: 0.725, green: 0.686, blue: 0.612)] }
        else if grey { colors = [Color(red: 0.820, green: 0.820, blue: 0.800), Color(red: 0.640, green: 0.640, blue: 0.624)] }
        else { colors = [Color(red: 0.227, green: 0.220, blue: 0.208), Color(red: 0.122, green: 0.114, blue: 0.110)] }
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 3)
        ZStack {
            shape.fill(Face.edge.opacity(0.22)).padding(-2).offset(x: 1, y: 1)      // the lit rim of its opening
            shape.fill(Color(red: 0.039, green: 0.035, blue: 0.035)).padding(-2)
                .shadow(color: on ? Face.red.opacity(0.35) : .black.opacity(0.6), radius: on ? 7 : 3, x: on ? 0 : 2, y: on ? 0 : 4)
            if on {
                shape.fill(face.shadow(.inner(color: .black.opacity(0.75), radius: 2.5, x: 0, y: 3)))
            } else {
                shape.fill(face.shadow(.inner(color: Face.edge.opacity(bone || grey ? 0.55 : 0.17), radius: 0, x: 1, y: 1))
                               .shadow(.inner(color: .black.opacity(0.4), radius: 1, x: -1, y: -2)))
            }
        }
    }
}

/// The red bar that marks what is selected.
struct RedBar: View {
    var height: CGFloat = 4
    var body: some View {
        RoundedRectangle(cornerRadius: 1).fill(Face.red).frame(height: height).shadow(color: Face.red.opacity(0.9), radius: 4.5)
    }
}

/// The green lamp of something that is switched on.
struct Lamp: View {
    let on: Bool
    var body: some View {
        Circle().fill(on ? Face.led : Face.groove).frame(width: 6, height: 6)
            .shadow(color: on ? Face.led.opacity(0.8) : .clear, radius: 3.5)
    }
}

// MARK: Text

/// A section name over an engraved line, for the pages beside the front panel.
struct PageHeading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(text.uppercased()).font(PanelAssets.section).tracking(2).foregroundStyle(Face.bone).accessibilityAddTraits(.isHeader)
            Groove()
        }
    }
}

extension View {
    /// A text field that reads like the display.
    func displayField() -> some View {
        textFieldStyle(.plain).font(PanelAssets.body).foregroundStyle(Face.vfd)
            .padding(.horizontal, 9).frame(height: 28).background(Glass())
    }

    /// The type, colors and controls of a page. Everything inside picks them up.
    func pageLook() -> some View {
        font(PanelAssets.body).foregroundStyle(Face.label)
            .buttonStyle(PanelButtonStyle()).toggleStyle(LampToggleStyle())
            .tint(Face.bone)
    }

    /// The look of a sheet.
    func sheetLook() -> some View { padding(22).pageLook().background(MetalPlate()) }
}

// MARK: Controls

/// A key with its name on it. The default is black; bone is for what stores or changes a value.
struct PanelButtonStyle: ButtonStyle {
    var bone = false
    var on = false
    var small = false

    func makeBody(configuration: Configuration) -> some View {
        Key(configuration: configuration, bone: bone, on: on, small: small)
    }

    private struct Key: View {
        let configuration: Configuration
        let bone: Bool, on: Bool, small: Bool
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(small ? PanelAssets.small : PanelAssets.body).lineLimit(1)
                .foregroundStyle(on ? Face.bright : (bone ? Face.panel : Face.label))
                .padding(.horizontal, small ? 7 : 11)
                .frame(minHeight: small ? 22 : 28)
                .background(KeyFace(bone: bone, on: on))
                .overlay(alignment: .bottom) { if on { RedBar(height: 2.5).padding(.horizontal, 7).padding(.bottom, 3) } }
                .contentShape(Rectangle())
                .compositingGroup().opacity(enabled ? 1 : 0.4)
                .offset(y: configuration.isPressed ? 1 : 0).brightness(configuration.isPressed ? -0.08 : 0)
                .accessibilityAddTraits(on ? .isSelected : [])
        }
    }
}

/// A small key with a green lamp, and its name beside it.
struct LampToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 10) {
                KeyFace().frame(width: 30, height: 20).overlay(Lamp(on: configuration.isOn))
                configuration.label.multilineTextAlignment(.leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

/// A row of keys, one of them selected.
struct KeyRow<T: Hashable>: View {
    @Binding var selection: T
    let options: [(T, String)]
    var body: some View {
        HStack(spacing: 7) {
            ForEach(options, id: \.0) { o in
                Button(o.1) { selection = o.0 }.buttonStyle(PanelButtonStyle(on: selection == o.0))
            }
        }
    }
}

/// A key that opens a list and shows the choice made in it.
struct PanelPicker<T: Hashable>: View {
    let title: String
    @Binding var selection: T
    let options: [(T, String)]
    var width: CGFloat? = nil

    var body: some View {
        Menu {
            Picker(title, selection: $selection) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } }
                .pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 8) {
                Text(options.first { $0.0 == selection }?.1 ?? "—").lineLimit(1)
                if width != nil { Spacer(minLength: 0) }
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Face.quiet)
            }
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(PanelButtonStyle())
        .frame(width: width).fixedSize(horizontal: width == nil, vertical: false)
        .accessibilityLabel(title)
        .accessibilityValue(options.first { $0.0 == selection }?.1 ?? "")
    }
}

/// Minus and plus keys around a value. Holding a key repeats it.
struct PanelStepper<V: Strideable>: View {
    let title: String
    let text: String
    @Binding var value: V
    let range: ClosedRange<V>
    var step: V.Stride = 1
    var width: CGFloat = 40

    private func move(_ d: V.Stride) { value = min(range.upperBound, max(range.lowerBound, value.advanced(by: d))) }

    var body: some View {
        HStack(spacing: 5) {
            Button { move(-step) } label: { Image(systemName: "minus").font(.system(size: 9, weight: .bold)).frame(width: 6) }
                .disabled(value <= range.lowerBound)
            Text(text).monospacedDigit().foregroundStyle(Face.vfd).lineLimit(1).frame(width: width)
            Button { move(step) } label: { Image(systemName: "plus").font(.system(size: 9, weight: .bold)).frame(width: 6) }
                .disabled(value >= range.upperBound)
        }
        .buttonStyle(PanelButtonStyle(small: true)).buttonRepeatBehavior(.enabled)
        .accessibilityElement(children: .ignore).accessibilityLabel(title).accessibilityValue(text)
        .accessibilityAdjustableAction { move($0 == .increment ? step : -step) }
    }
}

/// A fader lying on its side.
struct PanelSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    private let knob = CGSize(width: 24, height: 20)

    var body: some View {
        GeometryReader { g in
            let span = max(1, g.size.width - knob.width), y = g.size.height / 2
            let at = CGFloat((value - range.lowerBound) / max(0.0001, range.upperBound - range.lowerBound))
            ZStack {
                ForEach(0..<9, id: \.self) { i in
                    Rectangle().fill(Face.tick).frame(width: 1, height: i % 4 == 0 ? 20 : 14)
                        .position(x: knob.width / 2 + span * CGFloat(i) / 8, y: y)
                }
                Capsule().fill(Face.edge.opacity(0.28)).frame(height: 8).position(x: g.size.width / 2 + 1, y: y + 1)
                Capsule().fill(Color(red: 0.031, green: 0.027, blue: 0.027)).frame(height: 7).position(x: g.size.width / 2, y: y)
                KeyFace().overlay(Rectangle().fill(Face.bone).frame(width: 2.5, height: knob.height - 6))
                    .frame(width: knob.width, height: knob.height).position(x: knob.width / 2 + span * at, y: y)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                let t = max(0, min(1, (d.location.x - knob.width / 2) / span))
                value = range.lowerBound + Double(t) * (range.upperBound - range.lowerBound)
            })
        }
        .frame(height: 26)
        .accessibilityRepresentation { Slider(value: $value, in: range) { Text(title) } }
    }
}

/// A list on the metal: click a row, or move with the arrow keys once the list has the focus.
struct PanelList<Item: Identifiable, Row: View>: View {
    let items: [Item]
    let selection: Item.ID?
    let select: (Item) -> Void
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(items) { item in
                        let on = item.id == selection
                        row(item)
                            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).padding(.horizontal, 12)
                            .foregroundStyle(on ? Face.bright : Face.label)
                            .background { if on { KeyFace(on: true) } }
                            .overlay(alignment: .leading) { if on { RedBar(height: 16).frame(width: 3).padding(.leading, 4) } }
                            .contentShape(Rectangle())
                            .onTapGesture { select(item) }
                            .accessibilityElement(children: .combine).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction { select(item) }
                            .id(item.id)
                    }
                }
                .padding(8)
            }
            .focusable().focusEffectDisabled()
            .onMoveCommand { d in
                guard d == .up || d == .down, !items.isEmpty else { return }
                let i = items.firstIndex { $0.id == selection } ?? 0
                let n = max(0, min(items.count - 1, i + (d == .down ? 1 : -1)))
                select(items[n]); proxy.scrollTo(items[n].id)
            }
        }
    }
}
