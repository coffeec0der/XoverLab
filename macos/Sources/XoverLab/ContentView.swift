import AppKit
import SwiftUI

enum Pane: String, CaseIterable, Identifiable {
    case firmware = "Firmware"
    case subOut = "Sub-Out"
    case crossover = "Woofer / Tweeter"
    case levels = "Levels & EQ"
    case dynamicBass = "Dynamic Bass"
    case export = "Export"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .firmware: return "cpu"
        case .subOut: return "hifispeaker.2"
        case .crossover: return "slider.horizontal.below.square.and.square.filled"
        case .levels: return "slider.vertical.3"
        case .dynamicBass: return "speaker.wave.3"
        case .export: return "square.and.arrow.up"
        }
    }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var pane: Pane? = .firmware
    @State private var confirmExpert = false
    @AppStorage("acceptedDisclaimerVersion") private var acceptedDisclaimerVersion = 0

    var body: some View {
        NavigationSplitView {
            List(Pane.allCases, selection: $pane) { p in
                Label(p.rawValue, systemImage: p.symbol)
                    .badge(badge(for: p))
                    .tag(p)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
            .safeAreaInset(edge: .bottom) { expertToggle }
        } detail: {
            Group {
                switch pane ?? .firmware {
                case .firmware: SinglePane { FirmwareView(onContinue: { pane = .subOut }) }
                case .subOut: SubOutView()
                case .crossover: CrossoverView()
                case .levels: LevelsEQView()
                case .dynamicBass: DynamicBassView()
                case .export: SinglePane { ExportView() }
                }
            }
            .navigationTitle((pane ?? .firmware).rawValue)
        }
        .sheet(isPresented: Binding(get: { acceptedDisclaimerVersion < currentDisclaimerVersion }, set: { _ in })) {
            DisclaimerView(readOnly: false,
                           onAccept: { acceptedDisclaimerVersion = currentDisclaimerVersion },
                           onQuit: { NSApp.terminate(nil) })
                .interactiveDismissDisabled()
        }
    }

    private var expertToggle: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            Toggle(isOn: Binding(get: { model.expertMode },
                                 set: { on in if on { confirmExpert = true } else { model.expertMode = false } })) {
                Label("Expert mode", systemImage: model.expertMode ? "exclamationmark.shield.fill" : "shield")
            }
            .toggleStyle(.switch)
            .tint(.orange)
            Text(model.expertMode ? "Much looser limits active" : "Standard limits")
                .font(.caption2).foregroundStyle(model.expertMode ? .orange : .secondary)
        }
        .padding(10)
        .alert("Turn on Expert mode?", isPresented: $confirmExpert) {
            Button("Turn on", role: .destructive) { model.expertMode = true }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Expert mode loosens the limits a lot: up to 36 dB dynamic boost, 18 dB fixed boost, ±12 dB levels and EQ, wider frequency, Q and crossover ranges. The tool still checks that every filter is valid and stable, so the DSP will not crash, but high boosts at high volume can overload the amplifier and damage the drivers.")
        }
    }

    private func badge(for p: Pane) -> Text? {
        switch p {
        case .subOut:
            let edited = model.subChanged || model.qChanged || abs(model.alwaysHighPassHz - model.stockAlwaysHz) > 0.5
            return model.subEnabled && edited && model.dsp != nil ? Text("edited") : nil
        case .levels: return (model.levelsEnabled && model.levelsChanged && model.dsp != nil) || model.toneChanged ? Text("edited") : nil
        case .crossover: return model.crossoverEnabled && model.crossoverChanged && model.dsp != nil ? Text("edited") : nil
        case .dynamicBass: return model.dynamicBassEnabled && model.dynamicBassChanged && model.mcu != nil ? Text("edited") : nil
        default: return nil
        }
    }
}

/// Reusable card container.
struct Card<Content: View>: View {
    let title: String
    var systemImage: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let systemImage {
                Label(title, systemImage: systemImage).font(.headline)
            } else {
                Text(title).font(.headline)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct WarningBanner: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(.primary)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
    }
}
