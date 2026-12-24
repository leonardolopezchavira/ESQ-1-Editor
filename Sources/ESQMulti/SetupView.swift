import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ESQCore

struct SetupView: View {
    @EnvironmentObject var m: AppModel
    @EnvironmentObject var d: ESQDevice
    @EnvironmentObject var store: LibraryStore

    var body: some View {
        Form {
            Section("Mode") {
                if m.host.isPlugin {
                    Text("Mode: \(m.runningMode.rawValue), set by the plug-in you inserted. To change it, replace the plug-in.")
                } else {
                Picker("Mode at next start", selection: $m.modeRaw) {
                        Text("BASIC: program editor and librarian; sequencer untouched").tag(AppMode.basic.rawValue)
                        Text("MULTI: 9 Synths on channels 1-9, uses one sequence slot").tag(AppMode.multi.rawValue)
                    }
                }
                HStack {
                    Text("Running: \(m.runningMode.rawValue)")
                    Button("Restart now") { m.restart() }
                }
                if m.mode == .multi {
                    Text("On the ESQ-1 MIDI page set MODE = MULTI, base channel 1 and ENABLE = KEYS+CT+PC+SS+SX. For the mixer to play from the ESQ-1 keyboard, turn the ESQ-1's local keyboard control off so only MIDI reaches its voices.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("MIDI") {
                Picker("From ESQ-1", selection: $d.inName) {
                    Text("None").tag("")
                    ForEach(d.sources) { Text($0.name).tag($0.name) }
                }
                Picker("To ESQ-1", selection: $d.outName) {
                    Text("None").tag("")
                    ForEach(d.destinations) { Text($0.name).tag($0.name) }
                }
                Picker("Controller / DAW input", selection: $d.controllerName) {
                    Text("None").tag("")
                    ForEach(d.sources) { Text($0.name).tag($0.name) }
                }
                Stepper("Basic mode channel: \(m.basicChannel)", value: $m.basicChannel, in: 1...16)
                Stepper("Mixer input channel: \(m.mixerChannel)", value: $m.mixerChannel, in: 1...16)
                Toggle("ESQ-1 keyboard plays the mixer (Multi)", isOn: $m.keyboardFeedsMixer)
                if !m.host.isPlugin { Toggle("MIDI BRIDGE (virtual ports “\(MIDIManager.bridgeInName)” / “\(MIDIManager.bridgeOutName)”)", isOn: $m.bridgeEnabled)
                Text("With the Bridge on, the ESQ-1 keyboard goes to the DAW on Bridge Out, and the DAW sends it back on Bridge In. Notes on the mixer channel go through the mixer; channels 2-9 reach a Synth directly; CC 7 and 113-119 automate the mixer.")
                    .font(.caption).foregroundStyle(.secondary) }
                Button("Refresh ports") { d.refreshPorts() }
            }
            Section("Startup") {
                Toggle("CARTRIDGE DUMP: read Cart A and Cart B at start (program by program)", isOn: $m.cartridgeDump)
                Stepper(String(format: "Cartridge read settle time: %.2f s", m.cartSettle), value: $m.cartSettle, in: 0.05...1.0, step: 0.05)
                Toggle("BACKUP SEQ: back up all sequences before Multi mode uploads its own", isOn: $m.backupSeq)
                Text(m.multiSlot > 0 ? "Multi mode uses SEQ \(m.multiSlot) on the ESQ-1." : "Multi mode uploads one small sequence to the last free slot on the ESQ-1 and then reuses it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Backups") {
                Picker("Delete backups older than", selection: $m.retentionDays) {
                    Text("Never").tag(0); Text("1 day").tag(1); Text("1 week").tag(7)
                    Text("1 month").tag(30); Text("3 months").tag(90); Text("1 year").tag(365)
                }
                HStack {
                    Button("Apply now") { store.applyRetention(days: m.retentionDays) }
                    Text("The newest backup of each kind is always kept.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Extras") {
                Toggle("Hi-Res Filter: resonance 0-63 (the ESQ-1 shows 0-31 twice)", isOn: $m.hiResFilter)
                Toggle("Hidden Waves: offer waves 32-74 (SQ-80 waves; needs a ROM that has them)", isOn: $m.hiddenWaves)
            }
            Section("Workspace") {
                HStack {
                    Button("Save Workspace…") { saveWorkspace() }
                    Button("Open Workspace…") { openWorkspace() }
                }
                Text("A workspace holds the library, backups, Multi setups, the edit buffer, settings and linked folders. Opening one replaces all of them.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Show data folder") { NSWorkspace.shared.open(store.root) }
            }
        }
        .formStyle(.grouped)
    }

    func saveWorkspace() {
        let p = NSSavePanel(); p.nameFieldStringValue = "ESQ-1 Editor.esqworkspace"
        p.allowedContentTypes = [UTType(filenameExtension: "esqworkspace") ?? .json]
        if p.runModal() == .OK, let u = p.url { m.display = m.saveWorkspace(to: u) ? "WORKSPACE SAVED" : "WORKSPACE NOT SAVED" }
    }

    func openWorkspace() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [UTType(filenameExtension: "esqworkspace") ?? .json, .json]
        guard p.runModal() == .OK, let u = p.url else { return }
        let a = NSAlert()
        a.messageText = "Open this workspace?"
        a.informativeText = "This replaces your library, backups, Multi setups, edit buffer and settings."
        a.addButton(withTitle: "Open"); a.addButton(withTitle: "Cancel")
        if a.runModal() == .alertFirstButtonReturn { m.display = m.openWorkspace(u) ? "WORKSPACE OPENED" : "COULD NOT OPEN WORKSPACE" }
    }
}
