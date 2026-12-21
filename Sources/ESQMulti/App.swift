import SwiftUI
import UniformTypeIdentifiers
import AppKit
import ESQCore
import CoreMIDI

@main
struct ESQMultiApp: App {
    @StateObject private var session = ESQSession()

    init() { NSApplication.shared.setActivationPolicy(.regular) }

    var body: some Scene {
        WindowGroup("ESQ Multi") {
            ContentView().environmentObject(session)
                .frame(minWidth: 1120, minHeight: 760)
                .onAppear { NSApplication.shared.activate(ignoringOtherApps: true) }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var s: ESQSession

    var body: some View {
        HSplitView {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    portsBox
                    setupBox
                    tracksBox
                    actionsBox
                }
                .padding()
            }
            .frame(minWidth: 760)
            VStack(alignment: .leading, spacing: 8) {
                setupsBox
                logBox
            }
            .padding()
            .frame(minWidth: 300)
        }
    }

    // MARK: Ports

    var portsBox: some View {
        GroupBox("MIDI") {
            HStack {
                Picker("From ESQ-1", selection: $s.selectedSourceID) {
                    Text("None").tag(MIDIUniqueID?.none)
                    ForEach(s.sources) { Text($0.name).tag(Optional($0.id)) }
                }
                Picker("To ESQ-1", selection: $s.selectedDestinationID) {
                    Text("None").tag(MIDIUniqueID?.none)
                    ForEach(s.destinations) { Text($0.name).tag(Optional($0.id)) }
                }
                Button("Refresh") { s.refreshPorts() }
            }
        }
    }

    // MARK: Setup header

    var setupBox: some View {
        GroupBox("Multi setup") {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Name")
                    TextField("Name", text: $s.setup.name).frame(width: 200)
                    Text("Sequence slot")
                    Stepper("SEQ \(s.setup.sequenceNumber)", value: $s.setup.sequenceNumber, in: 1...30)
                }
                GridRow {
                    Text("Base channel")
                    Stepper("Ch \(s.setup.baseChannel)", value: $s.setup.baseChannel, in: 1...16)
                    Text("Keyboard program (9th)")
                    HStack {
                        ProgramPicker(program: $s.setup.keyboardProgram, names: s.programNames)
                        Button("Send") { s.sendProgramChange(channel: s.setup.baseChannel, program: s.setup.keyboardProgram) }
                        Button("▶︎") { s.audition(channel: s.setup.baseChannel) }.help("Play a test note on the base channel")
                    }.fixedSize()
                }
                GridRow {
                    Text("Tempo")
                    Stepper("\(s.setup.tempo)", value: $s.setup.tempo, in: 40...240)
                    Text("")
                    Text("The base channel must match the ESQ-1's MIDI page.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Tracks

    var tracksBox: some View {
        GroupBox("Sequencer tracks (each plays its program on its own channel in MULTI mode)") {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                GridRow {
                    Text("Track").bold(); Text("Program").bold(); Text("Ch").bold()
                    Text("Status").bold(); Text("Volume").bold(); Text("In use").bold(); Text("")
                }
                ForEach(0..<8, id: \.self) { i in
                    GridRow {
                        Text("\(i + 1)")
                        ProgramPicker(program: $s.setup.tracks[i].program, names: s.programNames)
                        Picker("", selection: $s.setup.tracks[i].channel) {
                            ForEach(1...16, id: \.self) { Text("\($0)").tag($0) }
                        }.labelsHidden().frame(width: 60)
                        Picker("", selection: $s.setup.tracks[i].status) {
                            ForEach(TrackStatus.allCases) { Text($0.label).tag($0) }
                        }.labelsHidden().frame(width: 90)
                        HStack {
                            Slider(value: Binding(get: { Double(s.setup.tracks[i].volume) },
                                                  set: { s.setup.tracks[i].volume = Int($0) }), in: 0...99)
                                .frame(width: 110)
                            Text("\(s.setup.tracks[i].volume)").monospacedDigit().frame(width: 24)
                        }
                        Toggle("", isOn: $s.setup.tracks[i].inUse).labelsHidden()
                        Button("▶︎") { s.audition(channel: s.setup.tracks[i].channel) }.help("Play a test note on this track's channel")
                    }
                }
            }
            HStack {
                Button("Channels 2-9") { for i in 0..<8 { s.setup.tracks[i].channel = i + 2 } }
                Button("All LOCAL") { for i in 0..<8 { s.setup.tracks[i].status = .local } }
                Button("All volume 99") { for i in 0..<8 { s.setup.tracks[i].volume = 99 } }
                if s.template != nil { Button("Use template's tracks") { s.importTracksFromTemplate() } }
            }.padding(.top, 4)
        }
    }

    // MARK: Actions

    var actionsBox: some View {
        GroupBox("ESQ-1") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button { Task { await s.sendToESQ() } } label: { Label("Send to ESQ-1", systemImage: "arrow.up.circle.fill") }
                        .keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(.borderedProminent)
                    Button("Grab template from ESQ-1") { Task { await s.fetchTemplate() } }
                        .help("Requests the sequence selected on the ESQ-1 and uses it as the base for uploads")
                    Button("Read program names") { Task { await s.fetchProgramNames() } }
                    Button("All notes off") { s.panic() }
                    if s.busy { ProgressView().controlSize(.small) }
                }
                HStack {
                    Toggle("Go to SEQ page first", isOn: $s.navigateToSeqFirst)
                    Toggle("Select sequence after upload", isOn: $s.selectSequenceAfterUpload)
                    Toggle("Send keyboard program", isOn: $s.sendKeyboardProgram)
                    Toggle("Use template", isOn: $s.useTemplate).disabled(s.template == nil)
                }.font(.callout)
                HStack {
                    Button("Export .syx…") { exportSyx() }
                    Button("Import .syx template…") { importSyx() }
                    if let t = s.template {
                        Text("Template: SEQ \(t.sequenceNumber), \(t.bytes.count) bytes").font(.caption).foregroundStyle(.secondary)
                        Button("Clear") { s.template = nil }.controlSize(.small)
                    } else {
                        Text("No template: a fresh empty 1-bar sequence is sent.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: Saved setups

    var setupsBox: some View {
        GroupBox("Saved setups") {
            VStack(alignment: .leading) {
                List {
                    ForEach(s.savedSetups, id: \.name) { m in
                        HStack {
                            Text(m.name)
                            Spacer()
                            Button("Load") { s.setup = m }.controlSize(.small)
                            Button(role: .destructive) { s.deleteSetup(named: m.name) } label: { Image(systemName: "trash") }
                                .controlSize(.small)
                        }
                    }
                }.frame(minHeight: 140)
                HStack {
                    Button("Save current") { s.storeCurrentSetup() }
                    Button("New") { var d = MultiSetup.default(); d.name = "Multi \(s.savedSetups.count + 1)"; s.setup = d }
                    Button("Export…") { exportSetups() }
                    Button("Import…") { importSetups() }
                }
            }
        }
    }

    var logBox: some View {
        GroupBox("Log") {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(s.log) { l in
                            Text(l.text).font(.system(.caption, design: .monospaced))
                                .foregroundStyle(l.isError ? Color.red : Color.primary)
                                .textSelection(.enabled).id(l.id)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: s.log.count) { _, _ in if let last = s.log.last { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
            Button("Clear log") { s.log.removeAll() }.controlSize(.small)
        }
    }

    // MARK: Files

    func exportSyx() {
        let p = NSSavePanel()
        p.allowedContentTypes = [UTType(filenameExtension: "syx") ?? .data]
        p.nameFieldStringValue = "\(s.setup.name) SEQ\(s.setup.sequenceNumber).syx"
        if p.runModal() == .OK, let url = p.url {
            do { try s.syxData().write(to: url); s.info("Wrote \(url.lastPathComponent).") }
            catch { s.error("Could not write file: \(error.localizedDescription)") }
        }
    }

    func importSyx() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [UTType(filenameExtension: "syx") ?? .data, .data]
        if p.runModal() == .OK, let url = p.url, let d = try? Data(contentsOf: url) { s.importSyx(d) }
    }

    func exportSetups() {
        let p = NSSavePanel()
        p.allowedContentTypes = [.json]
        p.nameFieldStringValue = "ESQ Multi setups.json"
        if p.runModal() == .OK, let url = p.url {
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try? enc.encode(s.savedSetups).write(to: url)
        }
    }

    func importSetups() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        if p.runModal() == .OK, let url = p.url, let d = try? Data(contentsOf: url),
           let list = try? JSONDecoder().decode([MultiSetup].self, from: d) {
            for m in list {
                if let i = s.savedSetups.firstIndex(where: { $0.name == m.name }) { s.savedSetups[i] = m } else { s.savedSetups.append(m) }
            }
            s.info("Imported \(list.count) setup(s).")
        }
    }
}

/// Picks one of the 120 ESQ-1 programs (INT / CART A / CART B, banks 1-4, slots 0-9).
struct ProgramPicker: View {
    @Binding var program: Int
    let names: [Int: String]

    var body: some View {
        Picker("", selection: $program) {
            ForEach(0..<120, id: \.self) { p in
                Text(label(p)).tag(p)
            }
        }
        .labelsHidden()
        .frame(width: 190)
    }

    func label(_ p: Int) -> String {
        let base = ProgramLocation.describe(p)
        if let n = names[p], !n.isEmpty { return "\(base)  \(n)" }
        return base
    }
}
