import SwiftUI
import AppKit
import ESQCore

struct MultiView: View {
    @EnvironmentObject var m: AppModel
    @EnvironmentObject var store: LibraryStore
    @StateObject private var ui = MultiViewUI()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            setupBar
            if ui.showSplit { SplitEditor(onClose: { ui.showSplit = false }) } else { ScrollView { mixer.frame(maxWidth: .infinity).padding(.bottom, 8) } }
            Spacer(minLength: 0)
        }
        .padding(14)
        .sheet(isPresented: $ui.writeOpen) { writeSheet }
    }

    // MARK: Setup selection (12 banks x 10)

    var setupBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                ForEach(0..<12, id: \.self) { b in
                    Button(MultiSetupStore.bankNames[b]) { ui.setupBank = b }.buttonStyle(PanelButtonStyle(on: ui.setupBank == b))
                }
                Spacer(minLength: 8)
                Button("Compare") { m.toggleMultiCompare() }.buttonStyle(PanelButtonStyle(on: m.multiComparing)).disabled(!m.multiEdited)
                Button("Write…") { ui.writeName = m.multiEdit.name; ui.writeIndex = m.multiIndex; ui.writeOpen = true }
                    .buttonStyle(PanelButtonStyle(bone: true))
                Button("Split map") { ui.showSplit.toggle() }.buttonStyle(PanelButtonStyle(on: ui.showSplit)).fixedSize()
            }
            HStack(spacing: 6) {
                ForEach(0..<10, id: \.self) { k in
                    let i = ui.setupBank * 10 + k, on = m.multiIndex == i
                    Button { m.loadMultiSetup(i) } label: {
                        VStack(spacing: 0) {
                            Text("\(k)").font(PanelAssets.small).foregroundStyle(Face.vfdQuiet)
                            Text(store.multi.slots[i].name).foregroundStyle(Face.vfd).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity).frame(height: 46).background(Glass())
                        .overlay(alignment: .bottom) { if on { RedBar(height: 3).padding(.horizontal, 6).padding(.bottom, 3) } }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle()).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    // MARK: Mixer

    var mixer: some View {
        HStack(alignment: .top, spacing: 6) {
            ForEach(0..<9, id: \.self) { i in SynthStripView(index: i) }
        }
    }

    var writeSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageHeading("Write Multi")
            TextField("Name", text: $ui.writeName).displayField().frame(width: 200)
            PanelPicker(title: "Slot", selection: $ui.writeIndex,
                        options: (0..<120).map { ($0, "\(MultiSetupStore.label($0))  \(store.multi.slots[$0].name)") }, width: 200)
            HStack {
                Button("Cancel") { ui.writeOpen = false }
                Button("Write") { m.writeMulti(to: ui.writeIndex, name: ui.writeName); ui.writeOpen = false }
                    .keyboardShortcut(.defaultAction).buttonStyle(PanelButtonStyle(bone: true))
            }
        }.frame(width: 260, alignment: .leading).sheetLook()
    }
}

struct SynthStripView: View {
    @EnvironmentObject var m: AppModel
    let index: Int

    var strip: Binding<SynthStrip> {
        Binding(get: { m.multiEdit.synths[index] }, set: { m.multiEdit.synths[index] = $0; m.markMultiEdited() })
    }

    var body: some View {
        let s = m.multiEdit.synths[index]
        let audible = m.multiEdit.isAudible(index)
        let sel = m.selectedSynth == index
        VStack(spacing: 7) {
            VStack(spacing: 2) {
                Text("\(index + 1)").font(PanelAssets.heading).foregroundStyle(sel ? Face.bright : Face.label)
                RedBar(height: 3).frame(width: 40).opacity(sel ? 1 : 0)
            }
            Menu {
                ForEach(0..<3, id: \.self) { g in
                    if let bank = m.hardware[g] {
                        Menu(ProgramLocation.groups[g]) {
                            ForEach(0..<4, id: \.self) { b in
                                Menu("BANK \(b + 1)") {
                                    ForEach(0..<10, id: \.self) { k in
                                        let p = g * 40 + b * 10 + k
                                        Button("\(k)  \(bank[b * 10 + k].trimmedName)") {
                                            m.multiEdit.synths[index].program = p
                                            m.multiEdit.synths[index].editBuffer = nil
                                            m.markMultiEdited(); m.applyMultiPrograms()
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                if index == 0 {
                    Divider()
                    Button("Use the program in the editor") {
                        m.multiEdit.synths[0].editBuffer = m.edit; m.markMultiEdited(); m.applyMultiPrograms()
                    }
                }
            } label: {
                Text(m.synthName(index, in: m.multiEdit)).foregroundStyle(audible ? Face.vfd : Face.vfdQuiet).lineLimit(1)
                    .frame(maxWidth: .infinity).frame(height: 30).background(Glass()).contentShape(Rectangle())
            }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(PressStyle())
            .accessibilityLabel("Program of Synth \(index + 1)")

            Text("\(s.level)").monospacedDigit().foregroundStyle(audible ? Face.vfd : Face.vfdQuiet)
            MixerFader(value: s.level) { strip.wrappedValue.level = $0; m.applyMixerLive() }.frame(width: 50, height: 116)

            HStack(spacing: 5) {
                small("M", "Mute", bone: s.mute, led: s.mute ? nil : false) { strip.wrappedValue.mute.toggle(); m.applyMixerLive() }
                small("S", "Solo", led: m.multiEdit.solo == index) { m.multiEdit.solo = m.multiEdit.solo == index ? nil : index; m.markMultiEdited() }
                small("X", "Controllers", led: s.x) { strip.wrappedValue.x.toggle() }
                    .help("Mod wheel, pedal and pitch bend reach this Synth")
            }
            stepper("Transpose", s.transpose > 0 ? "+\(s.transpose)" : "\(s.transpose)", strip.transpose, -63...63)
            stepper("Low key", ESQ1Program.noteName(s.splitLow), strip.splitLow, 0...127)
            stepper("High key", ESQ1Program.noteName(s.splitHigh), strip.splitHigh, 0...127)
            Button("Test") { m.testNote(channel: index + 1) }.buttonStyle(PanelButtonStyle(small: true))
        }
        .padding(.vertical, 8).padding(.horizontal, 3)
        .frame(minWidth: 76, maxWidth: 110)
        .background { if sel { RoundedRectangle(cornerRadius: 4).fill(Color(red: 0.071, green: 0.067, blue: 0.063).shadow(.inner(color: .black.opacity(0.8), radius: 3.5, x: 3, y: 4))) } }
        .contentShape(Rectangle())
        .onTapGesture { m.selectedSynth = index }
        .help("Synth \(index + 1), MIDI channel \(index + 1)")
    }

    func small(_ letter: String, _ name: String, bone: Bool = false, led: Bool?, action: @escaping () -> Void) -> some View {
        VStack(spacing: 2) {
            Text(letter).font(PanelAssets.small).accessibilityHidden(true)
            Cap(name: "\(name) Synth \(index + 1)", bone: bone, led: led, width: 20, height: 22, action: action)
        }
    }

    func stepper(_ title: String, _ text: String, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        VStack(spacing: 2) {
            Text(title).font(PanelAssets.small).foregroundStyle(Face.quiet)
            PanelStepper(title: "\(title) of Synth \(index + 1)", text: text, value: value, range: range, width: 26)
        }
    }
}

/// Keyboard map: each Synth's key range, draggable.
struct SplitEditor: View {
    @EnvironmentObject var m: AppModel
    var onClose: () -> Void
    @StateObject private var ui = SplitEditorUI()

    var low: Int { ui.wide ? 0 : 21 }
    var high: Int { ui.wide ? 127 : 108 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Drag the ends of a bar; click a bar's name to mute it").foregroundStyle(Face.quiet)
                Spacer()
                Toggle("Full MIDI range", isOn: $ui.wide)
                Button("Done") { onClose() }.buttonStyle(PanelButtonStyle())
            }
            GeometryReader { g in
                let w = g.size.width - 90
                let keyW = w / CGFloat(high - low + 1)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(0..<9, id: \.self) { i in
                        let s = m.multiEdit.synths[i]
                        HStack(spacing: 6) {
                            Text(s.mute ? "Synth \(i + 1) M" : "Synth \(i + 1)").frame(width: 70, alignment: .leading)
                                .foregroundStyle(s.mute ? Face.quiet : (m.selectedSynth == i ? Face.bright : Face.label))
                                .overlay(alignment: .bottomLeading) { if m.selectedSynth == i { RedBar(height: 2.5).frame(width: 46).offset(y: 3) } }
                                .onTapGesture { m.multiEdit.synths[i].mute.toggle(); m.markMultiEdited() }
                            ZStack(alignment: .leading) {
                                Glass().frame(width: w, height: 22)
                                let x0 = CGFloat(max(s.splitLow, low) - low) * keyW
                                let x1 = CGFloat(min(s.splitHigh, high) - low + 1) * keyW
                                Rectangle().fill(m.multiEdit.isAudible(i) ? Face.vfd.opacity(0.75) : Face.vfdQuiet.opacity(0.5))
                                    .frame(width: max(2, x1 - x0), height: 22).offset(x: x0)
                                handle(i, low: true, x: x0, keyW: keyW)
                                handle(i, low: false, x: x1 - 6, keyW: keyW)
                                Text("\(ESQ1Program.noteName(s.splitLow))–\(ESQ1Program.noteName(s.splitHigh))")
                                    .font(PanelAssets.small).foregroundStyle(m.multiEdit.isAudible(i) ? .black : Face.label).fixedSize().allowsHitTesting(false).offset(x: x0 + 8)
                            }
                        }
                    }
                    keyboard(width: w, keyW: keyW).padding(.leading, 76)
                }
            }.frame(height: 9 * 28 + 70)
            if let n = m.lastNoteFromESQ {
                HStack {
                    Text("Last key from the ESQ-1: \(ESQ1Program.noteName(n))")
                    Button("Set low of Synth \(m.selectedSynth + 1)") { m.multiEdit.synths[m.selectedSynth].splitLow = n; m.markMultiEdited() }
                    Button("Set high of Synth \(m.selectedSynth + 1)") { m.multiEdit.synths[m.selectedSynth].splitHigh = n; m.markMultiEdited() }
                }.controlSize(.small)
            }
        }
    }

    func handle(_ i: Int, low isLow: Bool, x: CGFloat, keyW: CGFloat) -> some View {
        Rectangle().fill(Face.bone).frame(width: 6, height: 22).offset(x: x)
            .gesture(DragGesture(coordinateSpace: .local).onChanged { v in
                m.selectedSynth = i
                let note = low + Int((v.location.x / keyW).rounded(.down))
                let n = max(0, min(127, note))
                if isLow { m.multiEdit.synths[i].splitLow = min(n, m.multiEdit.synths[i].splitHigh) }
                else { m.multiEdit.synths[i].splitHigh = max(n, m.multiEdit.synths[i].splitLow) }
                m.markMultiEdited()
            })
    }

    func keyboard(width: CGFloat, keyW: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(low...high, id: \.self) { n in
                let black = [1, 3, 6, 8, 10].contains(n % 12)
                Rectangle().fill(black ? Face.groove : Face.bone)
                    .frame(width: max(1, keyW - 0.5), height: black ? 26 : 40)
                    .offset(x: CGFloat(n - low) * keyW)
                if n % 12 == 0 {
                    Text("C\(n / 12 - 1)").font(PanelAssets.font("BarlowCondensed-Medium", 11)).foregroundStyle(.black).fixedSize().offset(x: CGFloat(n - low) * keyW + 1, y: 28)
                }
            }
        }.frame(width: width, height: 40, alignment: .topLeading)
    }
}

final class MultiViewUI: ObservableObject {
    @Published var setupBank = 0
    @Published var showSplit = false
    @Published var writeOpen = false
    @Published var writeName = ""
    @Published var writeIndex = 0
}

final class SplitEditorUI: ObservableObject {
    @Published var wide = false
}
