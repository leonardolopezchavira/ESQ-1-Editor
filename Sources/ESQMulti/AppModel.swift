import Foundation
import SwiftUI
import AppKit
import ESQCore

enum AppMode: String, CaseIterable, Identifiable {
    case basic = "BASIC", multi = "MULTI"
    var id: String { rawValue }
}

/// Where a program lives.
enum ProgramRef: Hashable {
    case hardware(group: Int, index: Int)   // 0 INT, 1 CART A, 2 CART B
    case library(bank: UUID, index: Int)
    case folder(id: String, index: Int)
    case backup(id: String, index: Int)

    var isHardware: Bool { if case .hardware = self { return true }; return false }
}

/// Where the model runs: the app, or one of the plug-ins.
enum Host: Equatable {
    case standalone
    case plugin(AppMode, instrument: Bool)
    var isPlugin: Bool { self != .standalone }
}

enum Clip { case program(ESQ1Program), bank([ESQ1Program], String) }

@MainActor
final class AppModel: ObservableObject {
    let device = ESQDevice()
    let store = LibraryStore()

    // Settings
    @AppStorage("mode") var modeRaw = AppMode.basic.rawValue
    @AppStorage("cartridgeDump") var cartridgeDump = false
    @AppStorage("backupSeq") var backupSeq = true
    @AppStorage("retentionDays") var retentionDays = 0 { didSet { Shared.set("retentionDays", "\(retentionDays)") } }
    @AppStorage("bridgeEnabled") var bridgeEnabled = false { didSet { device.midi.setBridge(bridgeEnabled); device.refreshPorts() } }
    @AppStorage("hiResFilter") var hiResFilter = false
    @AppStorage("hiddenWaves") var hiddenWaves = false
    @AppStorage("mixerChannel") var mixerChannel = 1
    @AppStorage("keyboardFeedsMixer") var keyboardFeedsMixer = true
    @AppStorage("cartSettle") var cartSettle = 0.25
    @AppStorage("basicChannel") var basicChannel = 1

    var mode: AppMode {
        if case .plugin(let m, _) = host { return m }
        return AppMode(rawValue: modeRaw) ?? .basic
    }
    let host: Host
    let lock = EditorLock()
    /// Plug-in hooks: called when the mixer or the Basic program changes, so parameters follow.
    var onMultiChanged: (() -> Void)?
    var onProgramChanged: ((Int) -> Void)?
    /// A saved project state waiting for READY.
    private var pendingState: PluginState?
    @Published var runningMode: AppMode = .basic

    // Device state
    @Published var display = "INITIALIZING - PLEASE WAIT"
    @Published var ready = false
    @Published var hardware: [[ESQ1Program]?] = [nil, nil, nil]
    @Published var cartWriteDisabled = [false, false, false]
    @Published var currentHardwareProgram: Int?
    @Published var busy = false

    // Editor
    @Published var edit: ESQ1Program = .initProgram()
    @Published var editOrigin: ProgramRef?
    @Published var editOriginal: ESQ1Program = .initProgram()
    @Published var comparing = false
    var editIsModified: Bool { !edit.soundEquals(editOriginal) || edit.name != editOriginal.name }
    private var editSendTask: Task<Void, Never>?

    // Library
    @Published var clip: Clip?

    // Multi
    @Published var multiIndex = 0
    @Published var multiEdit: MultiSetupV2 = .default()
    @Published var multiEdited = false          // *C*
    @Published var multiComparing = false
    let router = MultiRouter(setup: .default())
    private var programsSent: [Int]?
    private var seqTask: Task<Void, Never>?
    private var levelSent = [Int](repeating: -1, count: 9)
    @Published var selectedSynth = 0
    /// The slot that holds the Multi sequence on the ESQ-1 (0 = not uploaded yet). Shared with the plug-ins.
    @Published var multiSlot = Int(Shared.get("multiSlot") ?? "") ?? 0
    @Published var lastNoteFromESQ: Int?

    lazy var panel = PanelModel(model: self)

    /// A channel message from the panel (keyboard strip, MOD wheel), without a channel:
    /// in Multi it enters the mixer, in Basic it goes to the ESQ-1's channel.
    func playFromPanel(_ msg: [UInt8]) {
        guard var m = msg.first.map({ _ in msg }) else { return }
        if runningMode == .multi {
            m[0] = (m[0] & 0xF0) | UInt8(mixerChannel - 1)
            for out in router.route(m) { device.send(out) }
        } else {
            m[0] = (m[0] & 0xF0) | UInt8(device.channel - 1)
            device.send(m)
        }
    }

    init(host: Host = .standalone) {
        self.host = host
        if host.isPlugin { keyboardFeedsMixer = false; bridgeEnabled = false }
        device.midi.setBridge(bridgeEnabled)
        device.refreshPorts()
        device.onMessage = { [weak self] m, o in self?.incoming(m, origin: o) }
        device.onEditRefused = { [weak self] in
            self?.display = "EDIT NOT SENT - PRESS *EXIT* ON ESQ-1"
            self?.panel.flash("EDIT NOT SENT - PRESS *EXIT* ON ESQ-1")
        }
        device.onUnsolicitedSysEx = { [weak self] m in self?.unsolicited(m) }
        multiEdit = store.multi.slots[0]
        router.setup = multiEdit
        Task { await startup() }
    }

    // MARK: Startup

    func startup() async {
        runningMode = mode
        ready = false
        device.channel = runningMode == .multi ? 1 : basicChannel
        router.mixerChannel = mixerChannel
        store.applyRetention(days: Int(Shared.get("retentionDays") ?? "") ?? retentionDays)
        while let other = lock.acquire() {
            display = other
            await device.sleep(2)
        }
        while true {
            if device.sources.isEmpty || device.destinations.isEmpty { display = "PLEASE CONNECT MIDI INTERFACE TO MAC" }
            else if !device.portsChosen { display = "PLEASE CHOOSE MIDI PORTS IN SETUP" }
            else if !device.portsPresent { display = "MIDI INTERFACE NOT FOUND" }
            else {
                display = "INITIALIZING - PLEASE WAIT"
                if let p = await device.fetchCurrentProgram() { edit = p; editOriginal = p; editOrigin = nil; break }
                display = "PLEASE CONNECT ENSONIQ ESQ-1/SQ-80 (AND ENABLE SX ON MIDI PAGE)"
            }
            await device.sleep(3)
            device.refreshPorts()
        }
        device.info("ESQ-1 answered on channel \(device.channel).")
        await readBanks()
        display = "ESQ-1 EDITOR READY"
        if runningMode == .multi, await multiStartup() { display = "ESQ-1 EDITOR READY" }
        ready = true
        if let st = pendingState { pendingState = nil; apply(st) }
    }

    func restart() { Task { await startup() } }

    func readBanks() async {
        let now = Date()
        display = "READING INTERNAL"
        var got: ([ESQ1Program], [UInt8])?
        for _ in 0..<3 { got = await device.fetchInternal(); if got != nil { break } }
        guard let (progs, raw) = got else {
            display = "ESQ-1 / SQ-80 NOT RESPONDING - CHECK IT AND RESTART"
            return
        }
        hardware[0] = progs
        store.writeBackup(kind: "INT", bytes: raw, date: now)
        if cartridgeDump {
            for (g, button) in [(1, ESQ1.Button.cartA), (2, ESQ1.Button.cartB)] {
                let letter = g == 1 ? "A" : "B"
                if let c = await device.fetchCartridge(button, settle: cartSettle, progress: { self.display = String(format: "READING CART %@ - %02d OF 40", letter, $0) }) {
                    hardware[g] = c
                    store.writeBackup(kind: "CART \(letter)", bytes: ESQ1Bank(name: "", programs: c).allProgramDump(channel: device.channel), date: now)
                } else {
                    hardware[g] = nil
                    device.error("Cart \(letter) did not deliver all 40 programs: no backup this session.")
                }
            }
            device.keypad([.internalBank]); await device.sleep(0.2)
            device.programChange(0)
        }
    }

    // MARK: Incoming

    private func unsolicited(_ m: ESQ1.Message) {
        if m.code == .singleProgramDump, m.decodedData.count >= 102 {
            // the ESQ-1 sent its edit buffer (for example after an edit on the panel)
            edit = ESQ1Program(bytes: Array(m.decodedData.prefix(102)))
        }
    }

    private func incoming(_ m: [UInt8], origin: MIDIOrigin) {
        guard let st = m.first else { return }
        if origin == .esq {
            // panel program change on the base channel: the ESQ-1 reporting its own change
            if st & 0xF0 == 0xC0, Int(st & 0x0F) + 1 == device.channel, m.count >= 2 {
                device.bufferChangedOnESQ()
                currentHardwareProgram = Int(m[1])
                onProgramChanged?(Int(m[1]))
                if runningMode == .multi { multiEdit.synths[selectedSynth == 0 ? 0 : 0].program = Int(m[1]); markMultiEdited() }
                if let p = hardwareProgram(Int(m[1])) { edit = p; editOriginal = p; editOrigin = .hardware(group: Int(m[1]) / 40, index: Int(m[1]) % 40) }
                return
            }
            if st & 0xF0 == 0x90, m.count >= 3, m[2] > 0 { lastNoteFromESQ = Int(m[1]) }
            if bridgeEnabled && st < 0xF0 { device.midi.sendToBridge(m) }
            if bridgeEnabled { return }   // the DAW returns it on Bridge In
            // only the keyboard's own channel: a playing sequence must not be echoed back into the ESQ-1
            if runningMode == .multi && keyboardFeedsMixer && st < 0xF0 && Int(st & 0x0F) + 1 == device.channel {
                var mm = m; mm[0] = (st & 0xF0) | UInt8(mixerChannel - 1)
                for out in router.route(mm) { device.send(out) }
            }
            return
        }
        // controller or bridge input
        if runningMode == .multi {
            if let a = MultiAutomation.action(for: m) {
                if case .switchSetup(let i) = a { loadMultiSetup(min(119, i)) }
                else { MultiAutomation.apply(a, to: &multiEdit); markMultiEdited(); applyMixerLive() }
                return
            }
            if st & 0xF0 == 0xC0, Int(st & 0x0F) < 9, m.count >= 2 {
                multiEdit.synths[Int(st & 0x0F)].program = Int(m[1]); markMultiEdited(); applyMultiPrograms()
                return
            }
            for out in router.route(m) { device.send(out) }
        } else {
            device.send(m)
        }
    }

    // MARK: Programs

    func hardwareProgram(_ p: Int) -> ESQ1Program? {
        let g = p / 40
        guard (0..<3).contains(g), let bank = hardware[g] else { return nil }
        return bank[p % 40]
    }

    func program(at r: ProgramRef) -> ESQ1Program? {
        switch r {
        case .hardware(let g, let i): return hardware[g]?[i]
        case .library(let b, let i): return store.banks.first { $0.id == b }?.programs[i]
        case .folder(let id, let i): return store.folderBanks.first { $0.id == id }.flatMap { i < $0.programs.count ? $0.programs[i] : nil }
        case .backup(let id, let i):
            guard let b = store.backups.first(where: { $0.id == id }) else { return nil }
            let p = store.programs(of: b); return i < p.count ? p[i] : nil
        }
    }

    /// Plays a program: hardware slots by Program Change, others through the edit buffer.
    func audition(_ r: ProgramRef) {
        guard let p = program(at: r) else { return }
        if case .hardware(let g, let i) = r {
            device.programChange(g * 40 + i)
            currentHardwareProgram = g * 40 + i
            onProgramChanged?(g * 40 + i)
        } else {
            device.sendEditBuffer(p)
        }
        edit = p; editOriginal = p; editOrigin = r; comparing = false
    }

    func label(_ r: ProgramRef) -> String {
        switch r {
        case .hardware(let g, let i): return ProgramLocation.describe(g * 40 + i)
        case .library(let b, let i): return "\(store.banks.first { $0.id == b }?.name ?? "?") \(i + 1)"
        case .folder(let id, let i): return "\(store.folderBanks.first { $0.id == id }?.name ?? "?") \(i + 1)"
        case .backup(_, let i): return "Backup \(i + 1)"
        }
    }

    // MARK: Editor

    func editChanged() {
        comparing = false
        editSendTask?.cancel()
        let p = edit
        editSendTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            if Task.isCancelled { return }
            device.sendEditBuffer(p)
        }
        if runningMode == .multi && selectedSynth == 0 { multiEdit.synths[0].editBuffer = p; markMultiEdited() }
    }

    func toggleCompare() {
        comparing.toggle()
        device.sendEditBuffer(comparing ? editOriginal : edit)
    }

    /// WRITE: stores the edit buffer, with `name`, into a slot.
    func write(name: String, to r: ProgramRef) async {
        var p = edit; p.name = name
        busy = true; defer { busy = false }
        switch r {
        case .hardware(0, let i):
            guard var bank = hardware[0] else { return }
            bank[i] = p
            display = "WRITING TO ESQ-1 INT"
            // back up Internal before changing it
            store.writeBackup(kind: "INT", bytes: ESQ1Bank(name: "", programs: hardware[0]!).allProgramDump(channel: device.channel), date: Date())
            await device.sendInternalBank(bank)
            hardware[0] = bank
            device.programChange(i)
        case .hardware(let g, let i):
            guard !cartWriteDisabled[g] else { device.error("Cartridge writing is disabled this session."); return }
            display = "WRITING TO CART \(g == 1 ? "A" : "B")"
            await device.writeEditBuffer(p, cart: g == 1 ? .cartA : .cartB, slot: i)
            if let check = await device.fetchCurrentProgram(), check.soundEquals(p) { hardware[g]?[i] = p }
            else { cartWriteDisabled[g] = true; display = "WRITE FAILED - CHECK CARTRIDGE"; return }
        case .library(let b, let i):
            if let bi = store.banks.firstIndex(where: { $0.id == b }) { store.banks[bi].programs[i] = p; store.save() }
        default:
            device.error("Folders and backups are read-only."); return
        }
        edit = p; editOriginal = p; editOrigin = r
        display = "WROTE \(p.trimmedName) TO \(label(r))"
    }

    func setTag(_ t: ProgramTag, at r: ProgramRef) async {
        guard var p = program(at: r) else { return }
        p.tag = (p.tag == t) ? .none : t
        switch r {
        case .library(let b, let i):
            if let bi = store.banks.firstIndex(where: { $0.id == b }) { store.banks[bi].programs[i] = p; store.save() }
        case .hardware(0, let i):
            guard var bank = hardware[0] else { return }
            bank[i] = p; await device.sendInternalBank(bank); hardware[0] = bank
        case .hardware:
            device.error("Tag cartridge programs by copying them into a library bank first.")
        default: device.error("Folders and backups are read-only.")
        }
    }

    func paste(at r: ProgramRef) async {
        guard let clip else { return }
        switch clip {
        case .program(let p):
            let saved = edit, savedOrig = editOriginal
            edit = p
            await write(name: p.name, to: r)
            if case .library = r { edit = saved; editOriginal = savedOrig }
        case .bank(let progs, let name):
            switch r {
            case .library(let b, _):
                if let bi = store.banks.firstIndex(where: { $0.id == b }) { store.banks[bi].programs = progs; store.save() }
            case .hardware(0, _):
                store.writeBackup(kind: "INT", bytes: ESQ1Bank(name: "", programs: hardware[0] ?? progs).allProgramDump(channel: device.channel), date: Date())
                await device.sendInternalBank(progs); hardware[0] = progs
            default: device.error("A whole bank can be pasted into a library bank or Internal.")
            }
            _ = name
        }
    }

    // MARK: Multi

    /// False when the Multi sequence could not be set up; the reason stays on the display.
    func multiStartup() async -> Bool {
        display = "SETTING UP MULTI MODE"
        programsSent = nil
        device.keypad([.stop], label: "keypad STOP")
        await device.sleep(0.8)
        guard await prepareMultiSequence() else { return false }
        await applyMultiAll()
        return true
    }

    /// Makes sure that the Multi sequence is the selected one: the one already on the ESQ-1, or a new upload.
    private func prepareMultiSequence() async -> Bool {
        if await multiSequenceSelected() != nil { return true }
        if multiSlot > 0 {
            await device.settle()
            device.selectSequence(multiSlot)
            await device.sleep(0.8)
            if await multiSequenceSelected() != nil { return true }
        }
        if backupSeq {
            if let raw = await device.fetchAllSequences() { store.writeBackup(kind: "SEQ ALL", bytes: raw, date: Date()) }
            else { device.error("Could not back up the sequences, so nothing was uploaded."); return multiFailed("SEQ BACKUP FAILED - STOP THE SEQUENCER") }
        }
        let seq = ESQ1SequenceData.empty(sequenceNumber: 1, tempo: 120, tracks: multiEdit.trackSetups)
        switch await device.uploadSequence(seq) {
        case .ok:
            guard await multiSequenceSelected() != nil else { return multiFailed("SEQ WRITE FAILED") }
            device.info("Multi sequence uploaded to SEQ \(multiSlot).")
            return true
        case .noAnswer: device.error("No answer to the sequence alert."); return multiFailed("SEQ WRITE FAILED - STOP THE SEQUENCER")
        case .rejected: device.error("Not enough sequencer memory."); return multiFailed("NOT ENOUGH SEQUENCER MEMORY")
        case .noFreeSequence: device.error("No free sequence: erase one on the ESQ-1."); return multiFailed("NO FREE SEQUENCE ON ESQ-1")
        }
    }

    /// The selected sequence if it is ours. Program changes on channels 2-9 edit whichever sequence is
    /// selected, so this is checked before sending any.
    private func multiSequenceSelected() async -> ESQ1SequenceData? {
        guard let (s, _) = await device.fetchSequence(), s.isMultiSequence else { return nil }
        if multiSlot != s.sequenceNumber { multiSlot = s.sequenceNumber; Shared.set("multiSlot", "\(multiSlot)") }
        return s
    }

    private func multiFailed(_ why: String) -> Bool { programsSent = nil; display = why; panel.flash(why); return false }

    func loadMultiSetup(_ i: Int) {
        for off in router.releaseAll() { device.send(off) }
        multiIndex = i
        multiEdit = store.multi.slots[i]
        multiEdited = false; multiComparing = false
        router.setup = multiEdit
        onMultiChanged?()
        Task { await applyMultiAll() }
    }

    func markMultiEdited() {
        multiEdited = true; multiComparing = false
        router.setup = multiEdit
        onMultiChanged?()
    }

    func toggleMultiCompare() {
        guard multiEdited else { return }
        multiComparing.toggle()
        router.setup = multiComparing ? store.multi.slots[multiIndex] : multiEdit
        Task { await applyMultiAll() }
    }

    func writeMulti(to i: Int, name: String) {
        var s = multiEdit; s.name = String(name.prefix(16))
        store.multi.slots[i] = s; store.save()
        multiIndex = i; multiEdit = s; multiEdited = false; multiComparing = false
        display = "WROTE \(s.name) TO \(MultiSetupStore.label(i))"
    }

    /// Mixer values that need no upload: levels.
    func applyMixerLive() {
        router.setup = multiEdit
        for i in 0..<9 where levelSent[i] != multiEdit.synths[i].level {
            device.controlChange(7, multiEdit.synths[i].level, channel: i + 1)
            levelSent[i] = multiEdit.synths[i].level
        }
    }

    /// Synth 1 by Program Change or edit buffer, Synths 2-9 by Program Change on their track's channel.
    func applyMultiPrograms() {
        router.setup = multiEdit
        let s = multiComparing ? store.multi.slots[multiIndex] : multiEdit
        let programs = s.trackSetups.map(\.program)
        let previous = seqTask
        previous?.cancel()
        seqTask = Task { @MainActor in
            await previous?.value      // never two conversations with the ESQ-1 at once
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return }
            if programs != programsSent { await sendTrackPrograms(programs) }
            if Task.isCancelled { return }
            if let eb = s.synths[0].editBuffer { device.sendEditBuffer(eb) } else { device.programChange(s.synths[0].program, channel: 1) }
        }
    }

    private func sendTrackPrograms(_ programs: [Int]) async {
        await device.flushEdits()
        var current = await multiSequenceSelected()
        if current == nil, await prepareMultiSequence() { current = await multiSequenceSelected() }
        guard let current else { return }
        for attempt in 0..<2 {
            let now = attempt == 0 ? current : (await multiSequenceSelected() ?? current)
            await device.settle()
            for (i, t) in now.tracks.enumerated() where t.program != programs[i] {
                device.send([0xC0 | UInt8(i + 1), UInt8(programs[i])], label: device.verboseLog ? "Program Change" : nil)
                await device.sleep(0.15)
            }
            await device.sleep(0.3)
            if let check = await multiSequenceSelected(), check.tracks.map(\.program) == programs { programsSent = programs; return }
        }
        device.error("The ESQ-1 did not take all Synth programs.")
        _ = multiFailed("SYNTH PROGRAMS NOT SET - CHECK MODE=MULTI")
    }

    func applyMultiAll() async {
        levelSent = [Int](repeating: -1, count: 9)
        await device.settle()   // levels sent right after an answer are lost
        applyMixerLive()
        applyMultiPrograms()
    }

    func synthName(_ i: Int, in s: MultiSetupV2) -> String {
        if i == 0, let eb = s.synths[0].editBuffer { return "*\(eb.trimmedName)*" }
        return hardwareProgram(s.synths[i].program)?.trimmedName ?? ProgramLocation.describe(s.synths[i].program)
    }

    func panic() {
        for c in 0..<16 { device.send([0xB0 | UInt8(c), 123, 0]) }
        for off in router.releaseAll() { device.send(off) }
    }

    func testNote(channel: Int) {
        let c = UInt8(channel - 1)
        device.send([0x90 | c, 60, 100])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [device] in device.send([0x80 | c, 60, 0]) }
    }

    // MARK: Workspace

    func settingsDict() -> [String: String] {
        ["mode": modeRaw, "cartridgeDump": "\(cartridgeDump)", "backupSeq": "\(backupSeq)", "retentionDays": "\(retentionDays)",
         "bridgeEnabled": "\(bridgeEnabled)", "hiResFilter": "\(hiResFilter)", "hiddenWaves": "\(hiddenWaves)",
         "mixerChannel": "\(mixerChannel)", "basicChannel": "\(basicChannel)"]
    }

    func applySettings(_ d: [String: String]) {
        if let v = d["mode"] { modeRaw = v }
        if let v = d["cartridgeDump"] { cartridgeDump = v == "true" }
        if let v = d["backupSeq"] { backupSeq = v == "true" }
        if let v = d["retentionDays"], let n = Int(v) { retentionDays = n }
        if let v = d["bridgeEnabled"] { bridgeEnabled = v == "true" }
        if let v = d["hiResFilter"] { hiResFilter = v == "true" }
        if let v = d["hiddenWaves"] { hiddenWaves = v == "true" }
        if let v = d["mixerChannel"], let n = Int(v) { mixerChannel = n }
        if let v = d["basicChannel"], let n = Int(v) { basicChannel = n }
    }

    func saveWorkspace(to url: URL) -> Bool {
        guard let d = store.makeWorkspace(editBuffer: edit, settings: settingsDict()) else { return false }
        return (try? d.write(to: url, options: .atomic)) != nil
    }

    func openWorkspace(_ url: URL) -> Bool {
        guard let d = try? Data(contentsOf: url),
              let w = try? JSONDecoder().decode(LibraryStore.Workspace.self, from: d) else { return false }
        store.applyWorkspace(w)
        applySettings(w.settings)
        if let eb = w.editBuffer { edit = eb; editOriginal = eb; device.sendEditBuffer(eb) }
        multiEdit = store.multi.slots[multiIndex]
        return true
    }
}

// MARK: Plug-in project state

struct PluginState: Codable {
    var edit: [UInt8]
    var editOriginal: [UInt8]
    var currentProgram: Int?
    var multiIndex: Int
    var multiEdit: MultiSetupV2
    var multiEdited: Bool
    var settings: [String: String]
}

extension AppModel {
    /// Everything a DAW project keeps, including an unsaved edit.
    func pluginState() -> Data? {
        let st = PluginState(edit: edit.bytes, editOriginal: editOriginal.bytes, currentProgram: currentHardwareProgram,
                             multiIndex: multiIndex, multiEdit: multiEdit, multiEdited: multiEdited,
                             settings: settingsDict().filter { ["cartridgeDump", "hiResFilter", "hiddenWaves", "backupSeq", "basicChannel"].contains($0.key) })
        return try? JSONEncoder().encode(st)
    }

    func restorePluginState(_ d: Data) {
        guard let st = try? JSONDecoder().decode(PluginState.self, from: d) else { return }
        if ready { apply(st) } else { pendingState = st }
    }

    fileprivate func apply(_ st: PluginState) {
        applySettings(st.settings)
        edit = ESQ1Program(bytes: st.edit); editOriginal = ESQ1Program(bytes: st.editOriginal)
        multiIndex = st.multiIndex; multiEdit = st.multiEdit; multiEdited = st.multiEdited
        router.setup = multiEdit
        onMultiChanged?()
        if runningMode == .multi {
            Task { await applyMultiAll() }
        } else if let p = st.currentProgram, edit.soundEquals(hardwareProgram(p) ?? edit) {
            device.programChange(p); currentHardwareProgram = p; onProgramChanged?(p)
        } else {
            device.sendEditBuffer(edit)
        }
    }

    /// Basic plug-in "Program" parameter.
    func selectHardwareProgram(_ p: Int) {
        guard ready, (0..<120).contains(p), currentHardwareProgram != p else { return }
        audition(.hardware(group: p / 40, index: p % 40))
    }
}
