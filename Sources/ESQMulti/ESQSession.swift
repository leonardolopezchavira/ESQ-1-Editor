import Foundation
import SwiftUI
import ESQCore
import CoreMIDI

struct LogLine: Identifiable {
    let id = UUID()
    let time = Date()
    let text: String
    let isError: Bool
}

/// Talks to the ESQ-1: handshakes, uploads, template capture, program names.
@MainActor
final class ESQSession: ObservableObject {
    let midi = MIDIManager()

    @Published var sources: [MIDIEndpointInfo] = []
    @Published var destinations: [MIDIEndpointInfo] = []
    @Published var selectedSourceID: MIDIUniqueID? { didSet { connectInput(); savePrefs() } }
    @Published var selectedDestinationID: MIDIUniqueID? { didSet { savePrefs() } }

    @Published var setup: MultiSetup = .default() { didSet { saveSetups() } }
    @Published var savedSetups: [MultiSetup] = []
    @Published var programNames: [Int: String] = [:]
    @Published var template: ESQ1SequenceData?
    @Published var log: [LogLine] = []
    @Published var busy = false

    // Options
    @AppStorage("navigateToSeqFirst") var navigateToSeqFirst = true
    @AppStorage("selectSequenceAfterUpload") var selectSequenceAfterUpload = true
    @AppStorage("sendKeyboardProgram") var sendKeyboardProgram = true
    @AppStorage("useTemplate") var useTemplate = true

    private var waiters: [(id: UUID, codes: Set<UInt8>, cont: CheckedContinuation<ESQ1.Message?, Never>)] = []

    init() {
        midi.onSysEx = { [weak self] bytes in self?.received(bytes) }
        midi.onSetupChanged = { [weak self] in self?.refreshPorts() }
        loadPrefs()
        refreshPorts()
    }

    // MARK: Ports

    func refreshPorts() {
        sources = midi.sources
        destinations = midi.destinations
        if selectedSourceID == nil || !sources.contains(where: { $0.id == selectedSourceID }) {
            selectedSourceID = sources.first(where: { $0.name.localizedCaseInsensitiveContains("esq") })?.id ?? sources.first?.id
        }
        if selectedDestinationID == nil || !destinations.contains(where: { $0.id == selectedDestinationID }) {
            selectedDestinationID = destinations.first(where: { $0.name.localizedCaseInsensitiveContains("esq") })?.id ?? destinations.first?.id
        }
        connectInput()
    }

    private func connectInput() { midi.connectSource(sources.first { $0.id == selectedSourceID }) }
    private var destination: MIDIEndpointInfo? { destinations.first { $0.id == selectedDestinationID } }

    // MARK: Logging / IO

    func info(_ s: String) { log.append(LogLine(text: s, isError: false)) }
    func error(_ s: String) { log.append(LogLine(text: s, isError: true)) }

    private func hex(_ b: [UInt8], max: Int = 24) -> String {
        let s = b.prefix(max).map { String(format: "%02X", $0) }.joined(separator: " ")
        return b.count > max ? s + " … (\(b.count) bytes)" : s
    }

    private func send(_ bytes: [UInt8], label: String) -> Bool {
        guard let d = destination else { error("No MIDI output selected."); return false }
        midi.send(bytes, to: d)
        info("TX \(label): \(hex(bytes))")
        return true
    }

    private func received(_ bytes: [UInt8]) {
        guard let m = ESQ1.parse(bytes) else { info("RX other SysEx: \(hex(bytes))"); return }
        info("RX \(m)")
        if m.channel != setup.baseChannel {
            info("   (note: reply on ch\(m.channel), your base channel is \(setup.baseChannel))")
        }
        if let i = waiters.firstIndex(where: { $0.codes.contains(m.rawCode) }) {
            let w = waiters.remove(at: i)
            w.cont.resume(returning: m)
        }
    }

    private func wait(for codes: [ESQ1.Code], timeout: Double) async -> ESQ1.Message? {
        let id = UUID()
        return await withCheckedContinuation { cont in
            waiters.append((id, Set(codes.map(\.rawValue)), cont))
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1e9))
                if let i = self.waiters.firstIndex(where: { $0.id == id }) {
                    self.waiters.remove(at: i).cont.resume(returning: nil)
                }
            }
        }
    }

    private func sleep(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    /// Time the bytes take on a 31.25 kbaud DIN cable (320 µs per byte) plus margin.
    private func wireTime(_ n: Int) -> Double { Double(n) * 0.00032 + 0.15 }

    // MARK: Build

    func buildSequence() -> ESQ1SequenceData {
        if useTemplate, var t = template, t.isValid {
            t.setTracks(setup.tracks)
            t.sequenceNumber = setup.sequenceNumber
            t.fixLength()
            return t
        }
        return ESQ1SequenceData.empty(sequenceNumber: setup.sequenceNumber, tempo: setup.tempo, tracks: setup.tracks)
    }

    // MARK: Operations

    /// The Unsoniq-style "play 9 programs" upload:
    /// alert -> wait for Accept -> One Sequence Dump -> select the sequence -> keyboard program.
    func sendToESQ() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        let ch = setup.baseChannel
        let seq = buildSequence()
        info("— Sending multi setup “\(setup.name)” as SEQ \(setup.sequenceNumber) (\(seq.bytes.count) bytes, \(template != nil && useTemplate ? "template" : "fresh empty sequence")).")

        if navigateToSeqFirst {
            _ = send(ESQ1.keypad([.stop, .seq], channel: ch), label: "keypad STOP, SEQ")
            await sleep(0.4)
        }
        guard send(ESQ1.oneSequenceDumpAlert(size: seq.bytes.count, channel: ch), label: "One Sequence Dump Alert") else { return }
        guard let reply = await wait(for: [.sequenceAccept, .sequenceReject, .noFreeSequence], timeout: 3) else {
            error("No answer from the ESQ-1. Check: MIDI page ENABLE=KEYS+CT+PC+SS+SX, base channel = \(ch), and both MIDI cables.")
            return
        }
        switch reply.code {
        case .sequenceAccept:
            let dump = ESQ1.oneSequenceDump(data: seq.bytes, channel: ch)
            _ = send(dump, label: "One Sequence Dump")
            await sleep(wireTime(dump.count) + 0.5)
        case .sequenceReject:
            error("ESQ-1 rejected the sequence: not enough sequencer memory."); return
        case .noFreeSequence:
            error("ESQ-1 has no free sequence location. Erase a sequence (e.g. SEQ \(setup.sequenceNumber)) and try again."); return
        default: return
        }

        if selectSequenceAfterUpload {
            let v = ESQ1.songSelectValue(forSequence: setup.sequenceNumber)
            _ = send([0xF3, v], label: "Song Select \(v) → SEQ \(setup.sequenceNumber)")
            await sleep(0.2)
        }
        if sendKeyboardProgram { sendProgramChange(channel: ch, program: setup.keyboardProgram) }
        info("Done. Set MIDI MODE = MULTI on the ESQ-1. Channel \(ch) plays the keyboard program; tracks 1-8 play on their own channels.")
    }

    func sendProgramChange(channel: Int, program: Int) {
        _ = send([0xC0 | UInt8((channel - 1) & 0x0F), UInt8(program & 0x7F)],
                 label: "Program Change ch\(channel) → \(ProgramLocation.describe(program))")
    }

    /// Ask the ESQ-1 for its currently selected sequence and keep it as the template.
    func fetchTemplate() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        let ch = setup.baseChannel
        info("— Requesting the currently selected sequence from the ESQ-1.")
        guard send(ESQ1.oneSequenceRequest(channel: ch), label: "One Sequence Request") else { return }
        guard let alert = await wait(for: [.oneSequenceDumpAlert], timeout: 3), let size = alert.alertSize else {
            error("No sequence alert received. Select a sequence on the ESQ-1 (SEQ page) and make sure SX is enabled.")
            return
        }
        info("ESQ-1 wants to send \(size) bytes. Accepting.")
        _ = send(ESQ1.accept(channel: ch), label: "Accept")
        guard let dump = await wait(for: [.oneSequenceDump], timeout: wireTime(size * 2) + 5) else {
            error("Sequence dump did not arrive."); return
        }
        adoptTemplate(ESQ1SequenceData(bytes: dump.decodedData), source: "ESQ-1")
    }

    func adoptTemplate(_ s: ESQ1SequenceData, source: String) {
        guard s.isValid else { error("Sequence data from \(source) is too short (\(s.bytes.count) bytes)."); return }
        template = s
        info("Template from \(source): SEQ \(s.sequenceNumber), \(s.bytes.count) bytes, \(s.bars) bar(s), tempo byte \(s.tempo).")
        info("Template tracks: " + s.tracks.enumerated().map { "T\($0 + 1) \(ProgramLocation.describe($1.program)) ch\($1.channel) \($1.status.label)" }.joined(separator: ", "))
    }

    /// Copy the template's track programs/channels into the current setup.
    func importTracksFromTemplate() {
        guard let t = template else { return }
        setup.tracks = t.tracks
        info("Copied the template's 8 tracks into “\(setup.name)”.")
    }

    /// Read the 40 internal program names (All Program Dump).
    func fetchProgramNames() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        info("— Requesting the Internal bank for program names (put the ESQ-1 on a program bank page).")
        guard send(ESQ1.allProgramRequest(channel: setup.baseChannel), label: "All Program Request") else { return }
        guard let m = await wait(for: [.allProgramDump], timeout: wireTime(9200) + 4) else {
            error("No All Program Dump received."); return
        }
        let data = m.decodedData
        var names = programNames
        for i in 0..<min(40, data.count / ESQ1.programSize) {
            names[i] = ESQ1.programName(data[(i * ESQ1.programSize)..<((i + 1) * ESQ1.programSize)])
        }
        programNames = names
        info("Got \(min(40, data.count / ESQ1.programSize)) internal program names.")
    }

    func audition(channel: Int) {
        guard let d = destination else { return }
        let c = UInt8((channel - 1) & 0x0F)
        midi.send([0x90 | c, 60, 100], to: d)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [midi] in midi.send([0x80 | c, 60, 0], to: d) }
    }

    func panic() {
        guard let d = destination else { return }
        for c in 0..<16 { midi.send([0xB0 | UInt8(c), 123, 0], to: d) }
        info("All Notes Off sent on all channels.")
    }

    // MARK: .syx

    /// Alert + dump in one file (alert first, as the ESQ-1 itself transmits).
    func syxData() -> Data {
        let s = buildSequence(), ch = setup.baseChannel
        return Data(ESQ1.oneSequenceDumpAlert(size: s.bytes.count, channel: ch) + ESQ1.oneSequenceDump(data: s.bytes, channel: ch))
    }

    func importSyx(_ data: Data) {
        let bytes = [UInt8](data)
        var i = 0
        while i < bytes.count {
            guard bytes[i] == 0xF0, let end = bytes[i...].firstIndex(of: 0xF7) else { i += 1; continue }
            if let m = ESQ1.parse(Array(bytes[i...end])), m.code == .oneSequenceDump {
                adoptTemplate(ESQ1SequenceData(bytes: m.decodedData), source: "file")
                return
            }
            i = end + 1
        }
        error("No One Sequence Dump (code 08) found in that file.")
    }

    // MARK: Setups

    func storeCurrentSetup() {
        if let i = savedSetups.firstIndex(where: { $0.name == setup.name }) { savedSetups[i] = setup }
        else { savedSetups.append(setup) }
        saveSetups()
        info("Saved setup “\(setup.name)”.")
    }

    func deleteSetup(named n: String) {
        savedSetups.removeAll { $0.name == n }; saveSetups()
    }

    private func saveSetups() {
        let enc = JSONEncoder()
        if let d = try? enc.encode(savedSetups) { UserDefaults.standard.set(d, forKey: "savedSetups") }
        if let d = try? enc.encode(setup) { UserDefaults.standard.set(d, forKey: "currentSetup") }
    }

    private func savePrefs() {
        UserDefaults.standard.set(selectedSourceID.map { Int($0) }, forKey: "srcID")
        UserDefaults.standard.set(selectedDestinationID.map { Int($0) }, forKey: "dstID")
    }

    private func loadPrefs() {
        let dec = JSONDecoder()
        if let d = UserDefaults.standard.data(forKey: "savedSetups"), let s = try? dec.decode([MultiSetup].self, from: d) { savedSetups = s }
        if let d = UserDefaults.standard.data(forKey: "currentSetup"), let s = try? dec.decode(MultiSetup.self, from: d) { setup = s }
        if let v = UserDefaults.standard.object(forKey: "srcID") as? Int { selectedSourceID = MIDIUniqueID(v) }
        if let v = UserDefaults.standard.object(forKey: "dstID") as? Int { selectedDestinationID = MIDIUniqueID(v) }
    }
}
