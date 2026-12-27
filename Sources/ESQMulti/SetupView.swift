import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ESQCore

struct SetupView: View {
    @EnvironmentObject var m: AppModel
    @EnvironmentObject var d: ESQDevice
    @EnvironmentObject var store: LibraryStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
            section("Mode") {
                if m.host.isPlugin {
                    Text("Mode: \(m.runningMode.rawValue), set by the plug-in you inserted. To change it, replace the plug-in.")
                } else {
                    row("Mode at next start") {
                        PanelPicker(title: "Mode at next start", selection: $m.modeRaw, options: [
                            (AppMode.basic.rawValue, "BASIC: program editor and librarian; sequencer untouched"),
                            (AppMode.multi.rawValue, "MULTI: 9 Synths on channels 1-9, uses one sequence slot")])
                    }
                }
                HStack {
                    Text("Running: \(m.runningMode.rawValue)")
                    Button("Restart now") { m.restart() }
                }
                if m.mode == .multi {
                    Text("On the ESQ-1 MIDI page set MODE = MULTI, base channel 1 and ENABLE = KEYS+CT+PC+SS+SX. For the mixer to play from the ESQ-1 keyboard, turn the ESQ-1's local keyboard control off so only MIDI reaches its voices.")
                        .font(PanelAssets.small).foregroundStyle(Face.quiet)
                }
            }
            section("MIDI") {
                row("From ESQ-1") { PanelPicker(title: "From ESQ-1", selection: $d.inName, options: ports(d.sources.map(\.name), d.inName)) }
                row("To ESQ-1") { PanelPicker(title: "To ESQ-1", selection: $d.outName, options: ports(d.destinations.map(\.name), d.outName)) }
                row("Controller / DAW input") { PanelPicker(title: "Controller / DAW input", selection: $d.controllerName, options: ports(d.sources.map(\.name), d.controllerName)) }
                row("Basic mode channel") { PanelStepper(title: "Basic mode channel", text: "\(m.basicChannel)", value: $m.basicChannel, range: 1...16) }
                row("Mixer input channel") { PanelStepper(title: "Mixer input channel", text: "\(m.mixerChannel)", value: $m.mixerChannel, range: 1...16) }
                Toggle("ESQ-1 keyboard plays the mixer (Multi)", isOn: $m.keyboardFeedsMixer)
                if !m.host.isPlugin { Toggle("MIDI BRIDGE (virtual ports “\(MIDIManager.bridgeInName)” / “\(MIDIManager.bridgeOutName)”)", isOn: $m.bridgeEnabled)
                Text("With the Bridge on, the ESQ-1 keyboard goes to the DAW on Bridge Out, and the DAW sends it back on Bridge In. Notes on the mixer channel go through the mixer; channels 2-9 reach a Synth directly; CC 7 and 113-119 automate the mixer.")
                    .font(PanelAssets.small).foregroundStyle(Face.quiet) }
                Button("Refresh ports") { d.refreshPorts() }
            }
            section("Startup") {
                Toggle("CARTRIDGE DUMP: read Cart A and Cart B at start (program by program)", isOn: $m.cartridgeDump)
                row("Cartridge read settle time") {
                    PanelStepper(title: "Cartridge read settle time", text: String(format: "%.2f s", m.cartSettle), value: $m.cartSettle, range: 0.05...1.0, step: 0.05, width: 50)
                }
                Toggle("BACKUP SEQ: back up all sequences before Multi mode uploads its own", isOn: $m.backupSeq)
                Text(m.multiSlot > 0 ? "Multi mode uses SEQ \(m.multiSlot) on the ESQ-1." : "Multi mode uploads one small sequence to the last free slot on the ESQ-1 and then reuses it.")
                    .font(PanelAssets.small).foregroundStyle(Face.quiet)
            }
            section("Backups") {
                row("Delete backups older than") {
                    PanelPicker(title: "Delete backups older than", selection: $m.retentionDays, options: [
                        (0, "Never"), (1, "1 day"), (7, "1 week"), (30, "1 month"), (90, "3 months"), (365, "1 year")])
                }
                HStack {
                    Button("Apply now") { store.applyRetention(days: m.retentionDays) }
                    Text("The newest backup of each kind is always kept.").font(PanelAssets.small).foregroundStyle(Face.quiet)
                }
            }
            section("Extras") {
                Toggle("Hi-Res Filter: resonance 0-63 (the ESQ-1 shows 0-31 twice)", isOn: $m.hiResFilter)
                Toggle("Hidden Waves: offer waves 32-74 (SQ-80 waves; needs a ROM that has them)", isOn: $m.hiddenWaves)
            }
            section("Workspace") {
                HStack {
                    Button("Save Workspace…") { saveWorkspace() }
                    Button("Open Workspace…") { openWorkspace() }
                }
                Text("A workspace holds the library, backups, Multi setups, the edit buffer, settings and linked folders. Opening one replaces all of them.")
                    .font(PanelAssets.small).foregroundStyle(Face.quiet)
                Button("Show data folder") { NSWorkspace.shared.open(store.root) }
            }
            }
            .frame(maxWidth: 760, alignment: .leading).padding(20).frame(maxWidth: .infinity)
        }
    }

    func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) { PageHeading(title); content() }.frame(maxWidth: .infinity, alignment: .leading)
    }

    func row<C: View>(_ title: String, @ViewBuilder _ control: () -> C) -> some View {
        HStack(spacing: 12) { Text(title); Spacer(minLength: 12); control() }
    }

    /// "None", the ports that are there, and the chosen one even when it is unplugged.
    func ports(_ names: [String], _ chosen: String) -> [(String, String)] {
        var all: [(String, String)] = [("", "None")]
        for n in names where !all.contains(where: { $0.0 == n }) { all.append((n, n)) }
        if !all.contains(where: { $0.0 == chosen }) { all.append((chosen, "\(chosen) (not connected)")) }
        return all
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
