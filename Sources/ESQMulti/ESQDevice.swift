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
    @Published var inName: String = Shared.get("esqInName") ?? "" { didSet { Shared.set("esqInName", inName); connect() } }
    @Published var outName: String = Shared.get("esqOutName") ?? "" { didSet { Shared.set("esqOutName", outName) } }
    @Published var controllerName: String = Shared.get("ctlInName") ?? "" { didSet { Shared.set("ctlInName", controllerName); connect() } }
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
        lastAnswer = Date()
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

    private var lastAnswer = Date.distantPast
    /// Waits until the ESQ-1 listens again after its last answer.
    func settle() async { await sleep(0.4 - Date().timeIntervalSince(lastAnswer)) }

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
        await settle()
        guard send(ESQ1.allProgramRequest(channel: channel), label: "All Program Request") else { return nil }
        guard let m = await wait(for: [.allProgramDump], timeout: wireTime(8200) + 4) else { return nil }
        let d = m.decodedData
        guard d.count >= 40 * ESQ1Program.size else { error("All Program Dump too short (\(d.count) bytes)."); return nil }
        let progs = (0..<40).map { ESQ1Program(bytes: Array(d[($0 * 102)..<(($0 + 1) * 102)])) }
        return (progs, ESQ1.message(.allProgramDump, channel: channel, payload: ESQ1.nybblize(d)))
    }

    /// A cartridge, one program at a time: CART x, BANK n, SOFTKEY k, then Current Program Request.
    func fetchCartridge(_ cart: ESQ1.Button, settle: Double, progress: (Int) -> Void) async -> [ESQ1Program]? {
        await flushEdits()
        await self.settle()
        knownBuffer = nil
        var out = [ESQ1Program]()
        for i in 0..<40 {
            progress(i + 1)
            await self.settle()
            keypad([cart, ESQ1.Button(rawValue: ESQ1.Button.bank1.rawValue + UInt8(i / 10))!, .softkey(i % 10)], label: nil)
            await sleep(settle)
            guard let p = await fetchCurrentProgram(timeout: 1.5) else { return nil }
            out.append(p)
        }
        return out
    }

    // MARK: Edit buffer
    //
    // Seen on a real ESQ-1 (2026-12-23): it takes a Single Program Dump only on a program bank page, then
    // opens WRITE PROGRAM / NEW NAME and ignores further dumps until *EXIT* (soft key 5) is pressed. The
    // same soft key on another page can pick or even store a program, so EXIT is pressed only after reading
    // the edit back proves that the dump was taken. Edits and program changes go through one queue, so a
    // program change can never slip in between a dump and its EXIT.

    // Timing, also measured there: whatever arrives within about 0.2 s of the ESQ-1's last answer is lost
    // (0.3 s was reliable), see settle(). It also needs a moment after EXIT and after a program change.
    private static let exitPause = 0.15, programChangePause = 0.4

    private enum Op { case edit(ESQ1Program), programChange([UInt8]) }
    private var ops: [Op] = []
    private var opTask: Task<Void, Never>?
    /// What the ESQ-1's edit buffer holds, when known.
    private var knownBuffer: ESQ1Program?
    /// True when the last edit was refused: the ESQ-1 is not on a program page.
    @Published var editRefused = false
    var onEditRefused: (() -> Void)?

    func sendEditBuffer(_ p: ESQ1Program) {
        if case .edit? = ops.last { ops.removeLast() }   // only the newest edit matters
        ops.append(.edit(p))
        runOps()
    }

    private func runOps() {
        guard opTask == nil else { return }
        opTask = Task { @MainActor in
            while !ops.isEmpty {
                switch ops.removeFirst() {
                case .edit(let p): await pushEdit(p)
                case .programChange(let m):
                    knownBuffer = nil
                    await settle()
                    send(m, label: verboseLog ? "Program Change" : nil)
                    await sleep(Self.programChangePause)
                }
            }
            opTask = nil
        }
    }

    /// Waits until queued edits and program changes have reached the ESQ-1.
    func flushEdits() async { while let t = opTask { await t.value } }

    private func pushEdit(_ p: ESQ1Program) async {
        if knownBuffer == nil { knownBuffer = await fetchCurrentProgram(timeout: 1) }
        guard let before = knownBuffer else { refuse("no answer"); return }
        // Already there. Sending it again could not be told apart from a refused dump.
        if before == p { editRefused = false; return }
        let dump = SyxFile.singleProgram(p, channel: channel)
        for attempt in 0..<2 {
            await settle()
            send(dump, label: verboseLog ? "Single Program Dump" : nil)
            await sleep(wireTime(dump.count))
            var now = await fetchCurrentProgram(timeout: 1)
            if now == nil { now = await fetchCurrentProgram(timeout: 1) }
            knownBuffer = now
            if now == p {
                await settle()
                keypad([.softkey5], label: "keypad EXIT")
                await sleep(Self.exitPause)
                editRefused = false
                return
            }
            if now == nil { break }
            // Probably on another page (MIDI, for example): INTERNAL shows a program page and stores nothing.
            if attempt == 0 {
                await settle()
                keypad([.internalBank], label: "keypad INTERNAL")
                await sleep(0.3)
            }
        }
        refuse("edit not taken")
    }

    /// The player picked a program on the ESQ-1 itself.
    func bufferChangedOnESQ() { knownBuffer = nil }

    private func refuse(_ why: String) {
        knownBuffer = nil
        editRefused = true
        onEditRefused?()
        error("The ESQ-1 did not accept the edit (\(why)). Press *EXIT* or INTERNAL on the ESQ-1, then edit again.")
    }

    func sendInternalBank(_ programs: [ESQ1Program]) async {
        await flushEdits()
        await settle()
        knownBuffer = nil
        let msg = ESQ1Bank(name: "INT", programs: programs).allProgramDump(channel: channel)
        keypad([.internalBank], label: "keypad INTERNAL")
        await sleep(0.2)
        send(msg, label: "All Program Dump")
        await sleep(wireTime(msg.count) + 0.8)
    }

    /// Edit buffer + keypad WRITE, bank button, BANK n, SOFTKEY k (writes a cartridge slot).
    func writeEditBuffer(_ p: ESQ1Program, cart: ESQ1.Button, slot: Int) async {
        sendEditBuffer(p)
        await flushEdits()
        await settle()
        knownBuffer = nil
        keypad([.write], label: "keypad WRITE")
        await sleep(0.2)
        keypad([cart, ESQ1.Button(rawValue: ESQ1.Button.bank1.rawValue + UInt8(slot / 10))!, .softkey(slot % 10)],
               label: "keypad slot")
        await sleep(0.5)
    }

    func programChange(_ program: Int, channel ch: Int? = nil) {
        let c = UInt8(((ch ?? channel) - 1) & 0x0F)
        switch ops.last {   // the new program replaces a waiting edit or program change
        case .edit?: ops.removeLast()
        case .programChange(let m)? where m[0] == 0xC0 | c: ops.removeLast()
        default: break
        }
        ops.append(.programChange([0xC0 | c, UInt8(program & 0x7F)]))
        runOps()
    }

    func controlChange(_ cc: UInt8, _ v: Int, channel ch: Int) {
        send([0xB0 | UInt8((ch - 1) & 0x0F), cc, UInt8(max(0, min(127, v)))], label: nil)
    }

    // MARK: Sequences

    enum SeqResult { case ok, noAnswer, rejected, noFreeSequence }

    /// Uploads one sequence. The ESQ-1 puts it in its last free slot, whatever number the data carries,
    /// and selects it. It does not answer while its sequencer plays, so STOP is pressed before trying again.
    func uploadSequence(_ seq: ESQ1SequenceData) async -> SeqResult {
        for attempt in 0..<3 {
            await sleep(attempt == 0 ? 0.3 : 1)
            await settle()
            send(ESQ1.oneSequenceDumpAlert(size: seq.bytes.count, channel: channel), label: "One Sequence Dump Alert")
            guard let r = await wait(for: [.sequenceAccept, .sequenceReject, .noFreeSequence], timeout: 3) else {
                if attempt == 0 { keypad([.stop], label: "keypad STOP") }
                continue
            }
            switch r.code {
            case .sequenceAccept:
                let d = ESQ1.oneSequenceDump(data: seq.bytes, channel: channel)
                send(d, label: "One Sequence Dump")
                await sleep(wireTime(d.count) + 1)
                return .ok
            case .sequenceReject: return .rejected
            default: return .noFreeSequence
            }
        }
        return .noAnswer
    }

    /// Everything in the sequencer (alert, accept, dump), as raw messages for a backup.
    func fetchAllSequences() async -> [UInt8]? {
        await settle()
        send(ESQ1.message(.allSequenceRequest, channel: channel), label: "All Sequence Request")
        guard let a = await wait(for: [.allSequenceDumpAlert], timeout: 3), let size = a.alertSize else { return nil }
        send(ESQ1.accept(channel: channel), label: "Accept")
        guard let m = await wait(for: [.allSequenceDump], timeout: wireTime((size + 0x132) * 2) + 8) else { return nil }
        return ESQ1.message(.allSequenceDumpAlert, channel: channel, payload: Array(a.payload))
            + ESQ1.message(.allSequenceDump, channel: channel, payload: Array(m.payload))
    }

    /// The currently selected sequence (alert, accept, dump). Returns data and the raw dump for a backup.
    func fetchSequence() async -> (ESQ1SequenceData, [UInt8])? {
        await settle()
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
