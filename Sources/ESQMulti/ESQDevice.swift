import Foundation
import CoreMIDI
import ESQCore

struct LogLine: Identifiable {
    let id = UUID()
    let time = Date()
    let text: String
    let isError: Bool
}

/// The ESQ-1 end of the cable: ports, request/answer handshakes, dumps, keypad.
@MainActor
final class ESQDevice: ObservableObject {
    let midi = MIDIManager()

    @Published var sources: [MIDIEndpointInfo] = []
    @Published var destinations: [MIDIEndpointInfo] = []
    @Published var inName: String = UserDefaults.standard.string(forKey: "esqInName") ?? "" { didSet { UserDefaults.standard.set(inName, forKey: "esqInName"); connect() } }
    @Published var outName: String = UserDefaults.standard.string(forKey: "esqOutName") ?? "" { didSet { UserDefaults.standard.set(outName, forKey: "esqOutName") } }
    @Published var controllerName: String = UserDefaults.standard.string(forKey: "ctlInName") ?? "" { didSet { UserDefaults.standard.set(controllerName, forKey: "ctlInName"); connect() } }
    @Published var log: [LogLine] = []
    @Published var verboseLog = false

    var channel = 1
    /// Channel messages from the ESQ-1 (its keyboard), a controller, or the bridge.
    var onMessage: (([UInt8], MIDIOrigin) -> Void)?
    var onUnsolicitedSysEx: ((ESQ1.Message) -> Void)?

    private var waiters: [(id: UUID, codes: Set<UInt8>, cont: CheckedContinuation<ESQ1.Message?, Never>)] = []

    init() {
        midi.onSysEx = { [weak self] b, o in self?.received(b, origin: o) }
        midi.onMessage = { [weak self] m, o in self?.onMessage?(m, o) }
        midi.onSetupChanged = { [weak self] in self?.refreshPorts() }
        refreshPorts()
    }

    // MARK: Ports

    func refreshPorts() {
        sources = midi.sources
        destinations = midi.destinations
        if inName.isEmpty, let s = sources.first(where: { $0.name.localizedCaseInsensitiveContains("esq") }) ?? sources.first { inName = s.name }
        if outName.isEmpty, let d = destinations.first(where: { $0.name.localizedCaseInsensitiveContains("esq") }) ?? destinations.first { outName = d.name }
        connect()
    }

    private func connect() {
        midi.connect(sources.first { $0.name == inName }, as: .esq)
        midi.connect(controllerName.isEmpty ? nil : sources.first { $0.name == controllerName }, as: .controller)
    }

    var destination: MIDIEndpointInfo? { destinations.first { $0.name == outName } }
    var portsChosen: Bool { !inName.isEmpty && !outName.isEmpty }
    var portsPresent: Bool { destination != nil && sources.contains { $0.name == inName } }

    // MARK: Log

    func info(_ s: String) { log.append(LogLine(text: s, isError: false)); trimLog() }
    func error(_ s: String) { log.append(LogLine(text: s, isError: true)); trimLog() }
    private func trimLog() { if log.count > 2000 { log.removeFirst(log.count - 2000) } }

    static func hex(_ b: [UInt8], max: Int = 20) -> String {
        let s = b.prefix(max).map { String(format: "%02X", $0) }.joined(separator: " ")
        return b.count > max ? s + " … (\(b.count) bytes)" : s
    }

    // MARK: Send / receive

    @discardableResult
    func send(_ bytes: [UInt8], label: String? = nil) -> Bool {
        guard let d = destination else { return false }
        midi.send(bytes, to: d)
        if let label, verboseLog || bytes.first == 0xF0 { info("TX \(label): \(Self.hex(bytes))") }
        return true
    }

    private func received(_ bytes: [UInt8], origin: MIDIOrigin) {
        guard origin == .esq else { return }
        guard let m = ESQ1.parse(bytes) else { info("RX other SysEx: \(Self.hex(bytes))"); return }
        info("RX \(m)")
        if let i = waiters.firstIndex(where: { $0.codes.contains(m.rawCode) }) {
            waiters.remove(at: i).cont.resume(returning: m)
        } else {
            onUnsolicitedSysEx?(m)
        }
    }

    func wait(for codes: [ESQ1.Code], timeout: Double) async -> ESQ1.Message? {
        let id = UUID()
        return await withCheckedContinuation { cont in
            waiters.append((id, Set(codes.map(\.rawValue)), cont))
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1e9))
                if let i = self.waiters.firstIndex(where: { $0.id == id }) { self.waiters.remove(at: i).cont.resume(returning: nil) }
            }
        }
    }

    func sleep(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(max(0, s) * 1e9)) }
    /// 31.25 kbaud: 320 µs a byte, plus margin.
    func wireTime(_ n: Int) -> Double { Double(n) * 0.00032 + 0.1 }

    // MARK: Programs

    func keypad(_ b: [ESQ1.Button], label: String? = nil) {
        send(ESQ1.keypad(b, channel: channel), label: label ?? "keypad")
    }

    /// Answers Current Program Request: used as the "is it there" probe.
    func fetchCurrentProgram(timeout: Double = 2) async -> ESQ1Program? {
        guard send(ESQ1.currentProgramRequest(channel: channel), label: "Current Program Request") else { return nil }
        guard let m = await wait(for: [.singleProgramDump], timeout: timeout) else { return nil }
        let d = m.decodedData
        return d.count >= ESQ1Program.size ? ESQ1Program(bytes: Array(d.prefix(ESQ1Program.size))) : nil
    }

    /// Internal bank. Returns the programs and the raw message for the backup.
    func fetchInternal() async -> ([ESQ1Program], [UInt8])? {
        guard send(ESQ1.allProgramRequest(channel: channel), label: "All Program Request") else { return nil }
        guard let m = await wait(for: [.allProgramDump], timeout: wireTime(8200) + 4) else { return nil }
        let d = m.decodedData
        guard d.count >= 40 * ESQ1Program.size else { error("All Program Dump too short (\(d.count) bytes)."); return nil }
        let progs = (0..<40).map { ESQ1Program(bytes: Array(d[($0 * 102)..<(($0 + 1) * 102)])) }
        return (progs, ESQ1.message(.allProgramDump, channel: channel, payload: ESQ1.nybblize(d)))
    }

    /// A cartridge, one program at a time: CART x, BANK n, SOFTKEY k, then Current Program Request.
    func fetchCartridge(_ cart: ESQ1.Button, settle: Double, progress: (Int) -> Void) async -> [ESQ1Program]? {
        var out = [ESQ1Program]()
        for i in 0..<40 {
            progress(i + 1)
            keypad([cart, ESQ1.Button(rawValue: ESQ1.Button.bank1.rawValue + UInt8(i / 10))!, .softkey(i % 10)], label: nil)
            await sleep(settle)
            guard let p = await fetchCurrentProgram(timeout: 1.5) else { return nil }
            out.append(p)
        }
        return out
    }

    func sendEditBuffer(_ p: ESQ1Program) {
        send(SyxFile.singleProgram(p, channel: channel), label: nil)
    }

    func sendInternalBank(_ programs: [ESQ1Program]) async {
        let msg = ESQ1Bank(name: "INT", programs: programs).allProgramDump(channel: channel)
        keypad([.internalBank], label: "keypad INTERNAL")
        await sleep(0.2)
        send(msg, label: "All Program Dump")
        await sleep(wireTime(msg.count) + 0.8)
    }

    /// Edit buffer + keypad WRITE, bank button, BANK n, SOFTKEY k (writes a cartridge slot).
    func writeEditBuffer(_ p: ESQ1Program, cart: ESQ1.Button, slot: Int) async {
        sendEditBuffer(p)
        await sleep(0.3)
        keypad([.write], label: "keypad WRITE")
        await sleep(0.2)
        keypad([cart, ESQ1.Button(rawValue: ESQ1.Button.bank1.rawValue + UInt8(slot / 10))!, .softkey(slot % 10)],
               label: "keypad slot")
        await sleep(0.5)
    }

    func programChange(_ program: Int, channel ch: Int? = nil) {
        let c = UInt8(((ch ?? channel) - 1) & 0x0F)
        send([0xC0 | c, UInt8(program & 0x7F)], label: verboseLog ? "Program Change" : nil)
    }

    func controlChange(_ cc: UInt8, _ v: Int, channel ch: Int) {
        send([0xB0 | UInt8((ch - 1) & 0x0F), cc, UInt8(max(0, min(127, v)))], label: nil)
    }

    // MARK: Sequences

    enum SeqResult { case ok, noAnswer, rejected, noFreeSequence }

    func uploadSequence(_ seq: ESQ1SequenceData) async -> SeqResult {
        send(ESQ1.oneSequenceDumpAlert(size: seq.bytes.count, channel: channel), label: "One Sequence Dump Alert")
        guard let r = await wait(for: [.sequenceAccept, .sequenceReject, .noFreeSequence], timeout: 3) else { return .noAnswer }
        switch r.code {
        case .sequenceAccept:
            let d = ESQ1.oneSequenceDump(data: seq.bytes, channel: channel)
            send(d, label: "One Sequence Dump")
            await sleep(wireTime(d.count) + 0.5)
            return .ok
        case .sequenceReject: return .rejected
        default: return .noFreeSequence
        }
    }

    /// The currently selected sequence (alert, accept, dump). Returns data and the raw dump for a backup.
    func fetchSequence() async -> (ESQ1SequenceData, [UInt8])? {
        send(ESQ1.oneSequenceRequest(channel: channel), label: "One Sequence Request")
        guard let a = await wait(for: [.oneSequenceDumpAlert], timeout: 3), let size = a.alertSize else { return nil }
        send(ESQ1.accept(channel: channel), label: "Accept")
        guard let m = await wait(for: [.oneSequenceDump], timeout: wireTime(size * 2) + 5) else { return nil }
        let d = m.decodedData
        let raw = ESQ1.oneSequenceDumpAlert(size: d.count, channel: channel) + ESQ1.oneSequenceDump(data: d, channel: channel)
        return (ESQ1SequenceData(bytes: d), raw)
    }

    func selectSequence(_ n: Int) {
        send([0xF3, ESQ1.songSelectValue(forSequence: n)], label: "Song Select → SEQ \(n)")
    }
}
