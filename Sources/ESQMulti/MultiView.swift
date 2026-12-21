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
            if ui.showSplit { SplitEditor(onClose: { ui.showSplit = false }) } else { mixer }
            Spacer(minLength: 0)
        }
        .padding(14)
        .sheet(isPresented: $ui.writeOpen) { writeSheet }
    }

    // MARK: Setup selection (12 banks x 10)

    var setupBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(0..<12, id: \.self) { b in
                    Button(MultiSetupStore.bankNames[b]) { ui.setupBank = b }
                        .buttonStyle(.bordered).lit(ui.setupBank == b, Panel.accent)
                }
                Spacer()
                Button(m.multiComparing ? "COMPARE *C*" : "COMPARE") { m.toggleMultiCompare() }.disabled(!m.multiEdited)
                Button("WRITE…") { ui.writeName = m.multiEdit.name; ui.writeIndex = m.multiIndex; ui.writeOpen = true }
                    .buttonStyle(.borderedProminent).tint(Panel.accent)
                Button(ui.showSplit ? "MIXER" : "SPLIT MAP") { ui.showSplit.toggle() }
            }
            HStack(spacing: 4) {
                ForEach(0..<10, id: \.self) { k in
                    let i = ui.setupBank * 10 + k
                    Button {
                        m.loadMultiSetup(i)
                    } label: {
                        VStack(spacing: 1) {
                            Text("\(k)").font(.caption2).foregroundStyle(.secondary)
                            Text(store.multi.slots[i].name).font(.system(size: 11, design: .monospaced)).lineLimit(1)
                        }.frame(width: 66, height: 34)
                    }
                    .buttonStyle(.bordered).lit(m.multiIndex == i, Panel.vfd)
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
            Text("WRITE MULTI").font(.headline)
            TextField("Name", text: $ui.writeName).frame(width: 200)
            Picker("Slot", selection: $ui.writeIndex) {
                ForEach(0..<120, id: \.self) { i in Text("\(MultiSetupStore.label(i))  \(store.multi.slots[i].name)").tag(i) }
            }.frame(width: 300)
            HStack {
                Button("Cancel") { ui.writeOpen = false }
                Button("Write") { m.writeMulti(to: ui.writeIndex, name: ui.writeName); ui.writeOpen = false }.keyboardShortcut(.defaultAction)
            }
        }.padding(20)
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
        VStack(spacing: 8) {
            Text("SYNTH \(index + 1)").font(.caption.bold().monospaced()).foregroundStyle(m.selectedSynth == index ? Panel.accent : .secondary)
            Text("CH \(index + 1)").font(.caption2.monospaced()).foregroundStyle(.secondary)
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
                Text(m.synthName(index, in: m.multiEdit)).font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Panel.vfd)
            }
            .frame(width: 84)

            Text("\(s.level)").font(.system(.title3, design: .monospaced))
            VFader(value: s.level) { strip.wrappedValue.level = $0; m.applyMixerLive() }.frame(width: 34, height: 140)

            HStack(spacing: 4) {
                Button("M") { strip.wrappedValue.mute.toggle(); m.applyMixerLive() }
                    .buttonStyle(.bordered).lit(s.mute, .red)
                Button("S") { m.multiEdit.solo = m.multiEdit.solo == index ? nil : index; m.markMultiEdited() }
                    .buttonStyle(.bordered).lit(m.multiEdit.solo == index, Panel.accent)
                Button("X") { strip.wrappedValue.x.toggle() }
                    .buttonStyle(.bordered).lit(s.x, Panel.vfd)
                    .help("Mod wheel, pedal and pitch bend reach this Synth")
            }
            VStack(spacing: 2) {
                Text("TRANSPOSE").font(.caption2).foregroundStyle(.secondary)
                Stepper(s.transpose > 0 ? "+\(s.transpose)" : "\(s.transpose)", value: strip.transpose, in: -63...63).font(.caption.monospaced())
            }
            VStack(spacing: 2) {
                Text("KEYS").font(.caption2).foregroundStyle(.secondary)
                Stepper(ESQ1Program.noteName(s.splitLow), value: strip.splitLow, in: 0...127).font(.caption.monospaced())
                Stepper(ESQ1Program.noteName(s.splitHigh), value: strip.splitHigh, in: 0...127).font(.caption.monospaced())
            }
            Button("▶︎ test") { m.testNote(channel: index + 1) }.controlSize(.small)
        }
        .padding(8)
        .frame(width: 96)
        .background(RoundedRectangle(cornerRadius: 6).fill(Panel.face))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(m.selectedSynth == index ? Panel.accent : .clear))
        .opacity(audible ? 1 : 0.55)
        .onTapGesture { m.selectedSynth = index }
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
                Text("SPLIT MAP: drag the ends of a bar; click a bar's name to mute").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Toggle("Full MIDI range", isOn: $ui.wide)
                Button("Mixer") { onClose() }
            }
            GeometryReader { g in
                let w = g.size.width - 90
                let keyW = w / CGFloat(high - low + 1)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(0..<9, id: \.self) { i in
                        let s = m.multiEdit.synths[i]
                        HStack(spacing: 6) {
                            Text("SYNTH \(i + 1)").font(.caption.monospaced()).frame(width: 70, alignment: .leading)
                                .foregroundStyle(s.mute ? .red : (m.selectedSynth == i ? Panel.accent : .primary))
                                .onTapGesture { m.multiEdit.synths[i].mute.toggle(); m.markMultiEdited() }
                            ZStack(alignment: .leading) {
                                Rectangle().fill(Panel.face).frame(width: w, height: 22)
                                let x0 = CGFloat(max(s.splitLow, low) - low) * keyW
                                let x1 = CGFloat(min(s.splitHigh, high) - low + 1) * keyW
                                Rectangle().fill(m.multiEdit.isAudible(i) ? Panel.vfd.opacity(0.7) : Color.gray.opacity(0.4))
                                    .frame(width: max(2, x1 - x0), height: 22).offset(x: x0)
                                handle(i, low: true, x: x0, keyW: keyW)
                                handle(i, low: false, x: x1 - 6, keyW: keyW)
                                Text("\(ESQ1Program.noteName(s.splitLow))–\(ESQ1Program.noteName(s.splitHigh))")
                                    .font(.caption2.monospaced()).foregroundStyle(.black).offset(x: x0 + 8)
                            }
                        }
                    }
                    keyboard(width: w, keyW: keyW).padding(.leading, 76)
                }
            }.frame(height: 9 * 28 + 70)
            if let n = m.lastNoteFromESQ {
                HStack {
                    Text("Last key from the ESQ-1: \(ESQ1Program.noteName(n))").font(.caption)
                    Button("Set low of Synth \(m.selectedSynth + 1)") { m.multiEdit.synths[m.selectedSynth].splitLow = n; m.markMultiEdited() }
                    Button("Set high of Synth \(m.selectedSynth + 1)") { m.multiEdit.synths[m.selectedSynth].splitHigh = n; m.markMultiEdited() }
                }.controlSize(.small)
            }
        }
    }

    func handle(_ i: Int, low isLow: Bool, x: CGFloat, keyW: CGFloat) -> some View {
        Rectangle().fill(Panel.accent).frame(width: 6, height: 22).offset(x: x)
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
                Rectangle().fill(black ? Color.black : Panel.cream)
                    .frame(width: max(1, keyW - 0.5), height: black ? 26 : 40)
                    .offset(x: CGFloat(n - low) * keyW)
                if n % 12 == 0 {
                    Text("C\(n / 12 - 1)").font(.system(size: 8)).foregroundStyle(.black).offset(x: CGFloat(n - low) * keyW + 1, y: 28)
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

/// Vertical fader, 0-127.
struct VFader: View {
    let value: Int
    let onChange: (Int) -> Void
    var body: some View {
        GeometryReader { g in
            let h = g.size.height - 16
            let y = 8 + h * (1 - CGFloat(value) / 127)
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 2).fill(Color.black).frame(width: 6).frame(maxHeight: .infinity)
                RoundedRectangle(cornerRadius: 2).fill(Panel.vfd.opacity(0.6)).frame(width: 6, height: max(0, g.size.height - y))
                    .offset(y: y)
                RoundedRectangle(cornerRadius: 3).fill(Panel.cream).frame(width: 30, height: 14).offset(y: y - 7)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                onChange(max(0, min(127, Int(((1 - (v.location.y - 8) / h) * 127).rounded()))))
            })
            .accessibilityElement()
            .accessibilityLabel("Level")
            .accessibilityValue("\(value)")
            .accessibilityAdjustableAction { d in onChange(max(0, min(127, value + (d == .increment ? 4 : -4)))) }
        }
    }
}
