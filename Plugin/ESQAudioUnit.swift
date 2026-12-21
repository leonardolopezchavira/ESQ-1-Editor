import AudioToolbox
import AVFoundation
import CoreMIDI
import Foundation
import ESQCore

/// Which plug-in this is. Mode is chosen by the plug-in you insert, as in Unsoniq.
enum PluginKind: String {
    case basic, multi, sat

    init?(subType: OSType) {
        switch subType {
        case fourCC("basc"): self = .basic
        case fourCC("mult"): self = .multi
        case fourCC("sat "): self = .sat
        default: return nil
        }
    }
}

func fourCC(_ s: String) -> OSType { s.utf8.reduce(0) { $0 << 8 | OSType($1) } }

/// One model per plug-in process, so a second Basic is refused and UnsoniqSat can find Multi.
@MainActor
enum PluginRegistry {
    static weak var basic: ESQAudioUnit?
    static weak var multi: ESQAudioUnit?
}

/// Sends straight to the ESQ-1's MIDI OUT port (for the "Instr." versions). Safe from the render thread.
final class DirectOut: @unchecked Sendable {
    private var client = MIDIClientRef(), port = MIDIPortRef()
    private var dest: MIDIEndpointRef = 0
    private let buffer = UnsafeMutableRawPointer.allocate(byteCount: 1024, alignment: 8)

    init() {
        MIDIClientCreateWithBlock("ESQ-1 Editor AU direct" as CFString, &client, nil)
        MIDIOutputPortCreate(client, "out" as CFString, &port)
        refresh()
    }

    /// Looks the destination up again by the name chosen in SETUP.
    func refresh() {
        let name = Shared.get("esqOutName") ?? ""
        var found: MIDIEndpointRef = 0
        for i in 0..<MIDIGetNumberOfDestinations() {
            let d = MIDIGetDestination(i)
            if MIDIManager.name(of: d) == name { found = d; break }
        }
        dest = found
    }

    func send(_ bytes: [UInt8], hostTime: UInt64) {
        guard dest != 0, !bytes.isEmpty, bytes.count < 900 else { return }
        let list = buffer.bindMemory(to: MIDIPacketList.self, capacity: 1)
        let p = MIDIPacketListInit(list)
        bytes.withUnsafeBufferPointer { _ = MIDIPacketListAdd(list, 1024, p, hostTime, bytes.count, $0.baseAddress!) }
        MIDISend(port, dest, list)
    }
}

final class ESQAudioUnit: AUAudioUnit, @unchecked Sendable {
    let kind: PluginKind
    let isInstrument: Bool

    /// Set on the main thread once the model exists; nil for a refused second instance.
    @MainActor private(set) var model: AppModel?
    @MainActor var refusal: String?
    @MainActor var satStatus = ""

    private var outputBusArray: AUAudioUnitBusArray!
    private var inputBusArray: AUAudioUnitBusArray!
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!

    // Render-thread state
    private var midiOut: AUMIDIOutputEventBlock?
    private let direct: DirectOut?
    private var sampleRate: Double = 44_100
    nonisolated(unsafe) private var router: MultiRouter?
    nonisolated(unsafe) private var modelReady = false            // READY
    nonisolated(unsafe) private var satTargets = Set<Int>()
    nonisolated(unsafe) private var satBypass = false

    // Messages and parameter values handed from the render thread to the main thread
    private let queueLock = NSLock()
    nonisolated(unsafe) private var toMain: [[UInt8]] = []
    private let paramCount = 128
    private let pendingValues: UnsafeMutablePointer<Float>
    private let pendingFlags: UnsafeMutablePointer<UInt8>
    private let currentValues: UnsafeMutablePointer<Float>
    nonisolated(unsafe) private var pushing = false
    private var pollTimer: DispatchSourceTimer?

    private var tree: AUParameterTree!

    init(componentDescription: AudioComponentDescription, kind: PluginKind,
         options: AudioComponentInstantiationOptions = []) throws {
        self.kind = kind
        self.isInstrument = componentDescription.componentType == kAudioUnitType_MusicDevice
        self.direct = isInstrument ? DirectOut() : nil
        pendingValues = .allocate(capacity: paramCount); pendingValues.initialize(repeating: 0, count: paramCount)
        pendingFlags = .allocate(capacity: paramCount); pendingFlags.initialize(repeating: 0, count: paramCount)
        currentValues = .allocate(capacity: paramCount); currentValues.initialize(repeating: 0, count: paramCount)
        try super.init(componentDescription: componentDescription, options: options)
        let out = try AUAudioUnitBus(format: format)
        outputBusArray = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [out])
        inputBusArray = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [])
        tree = makeTree()
        setDefaults()
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.startModel() } }
    }

    deinit {
        pollTimer?.cancel()
        pendingValues.deallocate(); pendingFlags.deallocate(); currentValues.deallocate()
    }

    override var outputBusses: AUAudioUnitBusArray { outputBusArray }
    override var inputBusses: AUAudioUnitBusArray { inputBusArray }
    override var parameterTree: AUParameterTree? { get { tree } set {} }
    override var midiOutputNames: [String] { isInstrument ? [] : ["MIDI Out"] }
    override var supportsUserPresets: Bool { false }
    override var channelCapabilities: [NSNumber]? { [0, 2] }
    override var canProcessInPlace: Bool { false }

    // MARK: Model

    @MainActor private func startModel() {
        switch kind {
        case .basic:
            if PluginRegistry.basic != nil {
                refusal = "Only one ESQ-1 Editor Basic per project. Remove the first one, then reload this one."
                return
            }
            PluginRegistry.basic = self
        case .multi:
            if PluginRegistry.multi != nil {
                refusal = "ESQ-1 Editor is already running in this project. Use ESQ-1 Editor Sat to play more Synths from another track."
                return
            }
            PluginRegistry.multi = self
        case .sat:
            satStatus = PluginRegistry.multi == nil ? "NEEDS ESQ-1 EDITOR (MULTI) IN THIS PROJECT" : "LINKED TO ESQ-1 EDITOR"
            pollTimer = Self.mainTimer(0.05) { [weak self] in self?.poll() }
            return
        }
        let m = AppModel(host: .plugin(kind == .multi ? .multi : .basic, instrument: isInstrument))
        model = m
        router = m.router
        m.onMultiChanged = { [weak self] in self?.pushMultiParams() }
        m.onProgramChanged = { [weak self] p in self?.push(0, Float(p)) }
        if let st = savedModelState { m.restorePluginState(st); savedModelState = nil }
        pollTimer = Self.mainTimer(0.03) { [weak self] in self?.poll() }
    }

    /// Main-thread work: READY flag, parameter changes from the host, program changes and controllers.
    @MainActor private func poll() {
        if kind == .sat {
            let multi = PluginRegistry.multi
            router = multi?.model?.router
            modelReady = multi?.model?.ready == true
            satStatus = multi == nil ? "NEEDS ESQ-1 EDITOR (MULTI) IN THIS PROJECT" : (modelReady ? "LINKED TO ESQ-1 EDITOR" : "WAITING FOR ESQ-1 EDITOR READY")
            satTargets = Set((0..<9).filter { currentValues[$0] >= 0.5 })
            satBypass = currentValues[9] >= 0.5
            direct?.refresh()
            return
        }
        guard let m = model else { return }
        modelReady = m.ready
        if direct != nil, Int.random(in: 0..<30) == 0 { direct?.refresh() }

        queueLock.lock(); let msgs = toMain; toMain.removeAll(keepingCapacity: true); queueLock.unlock()
        for msg in msgs { handleControl(msg, m) }

        var changed = false
        for a in 0..<paramCount where pendingFlags[a] != 0 {
            pendingFlags[a] = 0
            // values the host sends before READY are ignored: the saved setup is restored first
            guard m.ready else { continue }
            changed = applyParam(a, pendingValues[a], m) || changed
        }
        if changed {
            if kind == .multi { m.markMultiEdited(); m.applyMixerLive() }
        }
    }

    @MainActor private func handleControl(_ msg: [UInt8], _ m: AppModel) {
        guard m.ready, let st = msg.first else { return }
        if kind == .basic {
            if st & 0xF0 == 0xC0, msg.count >= 2 { m.selectHardwareProgram(Int(msg[1])) }
            return
        }
        if let a = MultiAutomation.action(for: msg) {
            if case .switchSetup(let i) = a { m.loadMultiSetup(min(119, i)) }
            else { MultiAutomation.apply(a, to: &m.multiEdit); m.markMultiEdited(); m.applyMixerLive() }
        } else if st & 0xF0 == 0xC0, Int(st & 0x0F) < 9, msg.count >= 2 {
            m.multiEdit.synths[Int(st & 0x0F)].program = Int(msg[1])
            m.multiEdit.synths[Int(st & 0x0F)].editBuffer = nil
            m.markMultiEdited(); m.applyMultiPrograms()
        }
    }

    @MainActor private static func mainTimer(_ every: Double, _ body: @escaping @MainActor () -> Void) -> DispatchSourceTimer {
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + every, repeating: every)
        t.setEventHandler { MainActor.assumeIsolated { body() } }
        t.resume()
        return t
    }

    // MARK: Parameters

    // Multi: Synth n at n*10 + (0 volume, 1 mute, 2 transpose, 3 split lo, 4 split hi, 5 X); 100 Multi Set, 101 Solo.
    // Basic: 0 Program, 1 Volume. Sat: 0-8 Synth on/off, 9 Bypass Routing.
    private func makeTree() -> AUParameterTree {
        func p(_ id: String, _ name: String, _ a: Int, _ lo: Float, _ hi: Float, _ unit: AudioUnitParameterUnit = .generic) -> AUParameter {
            AUParameterTree.createParameter(withIdentifier: id, name: name, address: AUParameterAddress(a), min: lo, max: hi,
                                            unit: unit, unitName: nil, flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: nil, dependentParameters: nil)
        }
        var children: [AUParameterNode]
        switch kind {
        case .multi:
            children = (0..<9).map { i in
                AUParameterTree.createGroup(withIdentifier: "synth\(i + 1)", name: "Synth \(i + 1)", children: [
                    p("s\(i + 1)vol", "Synth \(i + 1) Volume", i * 10, 0, 127, .midiController),
                    p("s\(i + 1)mute", "Synth \(i + 1) Mute", i * 10 + 1, 0, 1, .boolean),
                    p("s\(i + 1)tr", "Synth \(i + 1) Transpose", i * 10 + 2, -63, 63, .relativeSemiTones),
                    p("s\(i + 1)lo", "Synth \(i + 1) Split Lo", i * 10 + 3, 0, 127, .midiNoteNumber),
                    p("s\(i + 1)hi", "Synth \(i + 1) Split Hi", i * 10 + 4, 0, 127, .midiNoteNumber),
                    p("s\(i + 1)x", "Synth \(i + 1) eXpression", i * 10 + 5, 0, 1, .boolean)])
            }
            children.append(p("multiset", "Multi Set", 100, 0, 119, .indexed))
            children.append(p("solo", "Solo", 101, 0, 9, .indexed))
        case .basic:
            children = [p("program", "Program", 0, 0, 119, .indexed), p("volume", "Volume", 1, 0, 127, .midiController)]
        case .sat:
            children = (0..<9).map { p("sat\($0 + 1)", "Synth \($0 + 1)", $0, 0, 1, .boolean) }
            children.append(p("bypass", "Bypass Routing", 9, 0, 1, .boolean))
        }
        let t = AUParameterTree.createTree(withChildren: children)
        t.implementorValueObserver = { [weak self] param, value in
            guard let self else { return }
            let a = Int(param.address)
            guard a < self.paramCount else { return }
            self.currentValues[a] = value
            if !self.pushing { self.pendingValues[a] = value; self.pendingFlags[a] = 1 }
        }
        t.implementorValueProvider = { [weak self] param in
            guard let self, Int(param.address) < self.paramCount else { return 0 }
            return self.currentValues[Int(param.address)]
        }
        return t
    }

    private func setDefaults() {
        switch kind {
        case .multi:
            let d = MultiSetupV2.default()
            for i in 0..<9 {
                let s = d.synths[i]
                currentValues[i * 10] = Float(s.level); currentValues[i * 10 + 1] = s.mute ? 1 : 0
                currentValues[i * 10 + 2] = Float(s.transpose); currentValues[i * 10 + 3] = Float(s.splitLow)
                currentValues[i * 10 + 4] = Float(s.splitHigh); currentValues[i * 10 + 5] = s.x ? 1 : 0
            }
        case .basic: currentValues[1] = 127
        case .sat: currentValues[0] = 1
        }
    }

    /// Applies one host parameter to the model. Returns true when the mixer changed.
    @MainActor private func applyParam(_ a: Int, _ v: Float, _ m: AppModel) -> Bool {
        let iv = Int(v.rounded())
        switch kind {
        case .basic:
            if a == 0 { m.selectHardwareProgram(iv) }
            if a == 1 { m.device.controlChange(7, max(0, min(127, iv)), channel: m.device.channel) }
            return false
        case .multi:
            if a == 100 { if iv != m.multiIndex { m.loadMultiSetup(max(0, min(119, iv))) }; return false }
            if a == 101 { m.multiEdit.solo = iv == 0 ? nil : iv - 1; return true }
            let i = a / 10, f = a % 10
            guard i < 9 else { return false }
            switch f {
            case 0: m.multiEdit.synths[i].level = max(0, min(127, iv))
            case 1: m.multiEdit.synths[i].mute = v >= 0.5
            case 2: m.multiEdit.synths[i].transpose = max(-63, min(63, iv))
            case 3: m.multiEdit.synths[i].splitLow = max(0, min(127, iv))
            case 4: m.multiEdit.synths[i].splitHigh = max(0, min(127, iv))
            case 5: m.multiEdit.synths[i].x = v >= 0.5
            default: return false
            }
            return true
        case .sat: return false
        }
    }

    /// Model to host: keeps the automation lanes in step with the mixer.
    @MainActor private func pushMultiParams() {
        guard let m = model else { return }
        let s = m.multiEdit
        for i in 0..<9 {
            let st = s.synths[i]
            push(i * 10, Float(st.level)); push(i * 10 + 1, st.mute ? 1 : 0); push(i * 10 + 2, Float(st.transpose))
            push(i * 10 + 3, Float(st.splitLow)); push(i * 10 + 4, Float(st.splitHigh)); push(i * 10 + 5, st.x ? 1 : 0)
        }
        push(100, Float(m.multiIndex)); push(101, Float((s.solo ?? -1) + 1))
    }

    @MainActor private func push(_ a: Int, _ v: Float) {
        guard currentValues[a] != v, let p = tree.parameter(withAddress: AUParameterAddress(a)) else { return }
        pushing = true; p.setValue(v, originator: nil); pushing = false
    }

    // MARK: Project state

    @MainActor private var savedModelState: Data?

    override var fullState: [String: Any]? {
        get {
            var st = super.fullState ?? [:]
            st["esqKind"] = kind.rawValue
            st["esqParams"] = (0..<paramCount).map { currentValues[$0] }
            let modelState: Data? = MainActor.assumeIsolatedIfMain { self.model?.pluginState() ?? self.savedModelState }
            if let d = modelState { st["esqModel"] = d }
            return st
        }
        set {
            guard let st = newValue else { return }
            if let ps = st["esqParams"] as? [Float] { for (i, v) in ps.prefix(paramCount).enumerated() { currentValues[i] = v } }
            let d = st["esqModel"] as? Data
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let d else { return }
                    if let m = self.model { m.restorePluginState(d) } else { self.savedModelState = d }
                }
            }
        }
    }

    // MARK: Render

    override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        midiOut = midiOutputEventBlock
        sampleRate = outputBusArray[0].format.sampleRate
    }

    override func deallocateRenderResources() {
        midiOut = nil
        super.deallocateRenderResources()
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        return { [unowned self] _, timestamp, frameCount, _, outputData, eventHead, _ in
            // silence: the ESQ-1's audio comes back through the host's external instrument input
            let abl = UnsafeMutableAudioBufferListPointer(outputData)
            for b in abl { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
            _ = frameCount

            var ev = eventHead
            while let e = ev {
                let head = e.pointee.head
                switch head.eventType {
                case .MIDI:
                    let m = e.pointee.MIDI
                    let len = Int(m.length)
                    var bytes = [m.data.0, m.data.1, m.data.2]
                    bytes.removeLast(3 - min(3, len))
                    self.handleMIDI(bytes, sampleTime: head.eventSampleTime, timestamp: timestamp)
                case .parameter, .parameterRamp:
                    let p = e.pointee.parameter
                    let a = Int(p.parameterAddress)
                    if a < self.paramCount {
                        self.currentValues[a] = p.value
                        self.pendingValues[a] = p.value; self.pendingFlags[a] = 1
                    }
                default: break
                }
                ev = UnsafePointer(head.next)
            }
            return noErr
        }
    }

    private func handleMIDI(_ msg: [UInt8], sampleTime: AUEventSampleTime, timestamp: UnsafePointer<AudioTimeStamp>) {
        guard let st = msg.first, st >= 0x80 else { return }
        if st < 0xF0 && !modelReady { return }   // silent until READY
        var outs: [[UInt8]]
        switch kind {
        case .basic:
            if st & 0xF0 == 0xC0 { enqueue(msg) }
            outs = [msg]
        case .multi:
            let k = st & 0xF0
            if k == 0xC0 || (k == 0xB0 && msg.count >= 2 && (msg[1] == 7 || (113...119).contains(msg[1]))) {
                enqueue(msg); outs = []
            } else {
                outs = router?.route(msg) ?? []
            }
        case .sat:
            outs = router?.route(msg, toSynths: satTargets, bypass: satBypass) ?? []
        }
        for o in outs { emit(o, sampleTime: sampleTime, timestamp: timestamp) }
    }

    private func emit(_ o: [UInt8], sampleTime: AUEventSampleTime, timestamp: UnsafePointer<AudioTimeStamp>) {
        if let direct {
            var host = timestamp.pointee.mHostTime
            let offset = Double(sampleTime) - timestamp.pointee.mSampleTime
            if offset > 0, host != 0 {
                var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
                host += UInt64(offset / sampleRate * 1e9 * Double(tb.denom) / Double(tb.numer))
            }
            direct.send(o, hostTime: host)
        } else if let midiOut {
            o.withUnsafeBufferPointer { _ = midiOut(sampleTime, 0, o.count, $0.baseAddress!) }
        }
    }

    private func enqueue(_ msg: [UInt8]) {
        queueLock.lock(); if toMain.count < 512 { toMain.append(msg) }; queueLock.unlock()
    }
}

extension MainActor {
    /// Runs on the main actor when already there; otherwise hops to it synchronously.
    static func assumeIsolatedIfMain<T: Sendable>(_ body: @MainActor () -> T) -> T {
        if Thread.isMainThread { return MainActor.assumeIsolated(body) }
        return DispatchQueue.main.sync { MainActor.assumeIsolated(body) }
    }
}
