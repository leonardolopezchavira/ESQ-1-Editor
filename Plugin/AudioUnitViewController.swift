import AppKit
import CoreAudioKit
import SwiftUI
import ESQCore

/// The extension's principal class: makes the Audio Units and shows the app's own interface.
public final class AudioUnitViewController: AUViewController, AUAudioUnitFactory {
    private var unit: ESQAudioUnit?
    private var hosting: NSHostingView<PluginRootView>?

    public override func loadView() {
        let h = NSHostingView(rootView: PluginRootView(unit: unit))
        hosting = h
        view = h
        preferredContentSize = NSSize(width: 1180, height: 780)
    }

    public func createAudioUnit(with componentDescription: AudioComponentDescription) throws -> AUAudioUnit {
        guard let kind = PluginKind(subType: componentDescription.componentSubType) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioUnitErr_InvalidProperty))
        }
        let u = try ESQAudioUnit(componentDescription: componentDescription, kind: kind)
        unit = u
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.hosting?.rootView = PluginRootView(unit: u)
                self.preferredContentSize = kind == .sat ? NSSize(width: 520, height: 200) : NSSize(width: 1180, height: 780)
            }
        }
        return u
    }
}

struct PluginRootView: View {
    let unit: ESQAudioUnit?
    var body: some View {
        Group {
            if let unit {
                PluginContent(unit: unit)
            } else {
                Text("Loading…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// Waits for the unit's model (made on the main thread just after the unit) and shows it.
struct PluginContent: View {
    let unit: ESQAudioUnit
    @State private var tick = 0
    private let timer = Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if unit.kind == .sat {
                SatView(unit: unit, tick: tick)
            } else if let r = unit.refusal {
                Text(r).font(.system(.title3, design: .monospaced)).foregroundStyle(Panel.vfd)
                    .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black)
            } else if let m = unit.model {
                MainView()
                    .environmentObject(m)
                    .environmentObject(m.store)
                    .environmentObject(m.device)
            } else {
                Text("INITIALIZING - PLEASE WAIT").font(.system(.body, design: .monospaced)).foregroundStyle(Panel.vfd)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black)
            }
        }
        .onReceive(timer) { _ in if unit.model == nil || unit.kind == .sat { tick += 1 } }
    }
}

/// UnsoniqSat-style satellite: choose which Synths this track plays.
struct SatView: View {
    let unit: ESQAudioUnit
    let tick: Int

    func value(_ a: Int) -> Bool { (unit.parameterTree?.parameter(withAddress: AUParameterAddress(a))?.value ?? 0) >= 0.5 }
    func set(_ a: Int, _ on: Bool) { unit.parameterTree?.parameter(withAddress: AUParameterAddress(a))?.value = on ? 1 : 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(unit.satStatus).font(.system(.body, design: .monospaced)).foregroundStyle(Panel.vfd)
                .frame(maxWidth: .infinity, alignment: .leading).padding(8).background(Color.black)
            HStack(spacing: 6) {
                ForEach(0..<9, id: \.self) { i in
                    Button("\(i + 1)") { set(i, !value(i)) }
                        .buttonStyle(.bordered).lit(value(i), Panel.accent)
                        .help("Synth \(i + 1)")
                }
            }
            Toggle("BYPASS ROUTING: send notes straight to the chosen Synths (no transpose, mute, solo or split)",
                   isOn: Binding(get: { value(9) }, set: { set(9, $0) }))
            Text("Plays the chosen Synths of the ESQ-1 Editor (Multi) plug-in in this project.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .id(tick)
    }
}
