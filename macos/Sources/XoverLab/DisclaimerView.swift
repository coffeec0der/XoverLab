import SwiftUI

/// Bump when the disclaimer text changes materially, so users accept it again.
let currentDisclaimerVersion = 1

/// Compatibility list shown in the app and the README.
enum SupportedModels {
    struct Entry: Identifiable {
        let model: String
        let firmware: String
        let status: String
        var id: String { model + firmware }
    }

    static let entries = [
        Entry(model: "Klipsch The Fives (author's pair)", firmware: "DSPTFV02/03 + MCUTFV02/03",
              status: "Tested on one pair: DSP changes confirmed audibly; dynamic bass (MCU) not yet confirmed."),
        Entry(model: "Klipsch The Fives (other units / revisions)", firmware: "DSPTFV02/03 + MCUTFV02/03",
              status: "Not tested. Likely the same, but not verified."),
        Entry(model: "FIVESDSP / FIVESMCU files", firmware: "different DSP chip (ADAU1701 class)",
              status: "Not tested, not patched (copied unchanged). Which hardware uses them is unknown."),
        Entry(model: "The Sevens, The Nines, other models", firmware: "–",
              status: "Not tested. Firmware not analysed yet; do not use."),
    ]
}

/// Disclaimer, shown once (with required acknowledgements) and from the Help menu (read-only).
struct DisclaimerView: View {
    var readOnly: Bool
    var onAccept: () -> Void = {}
    var onQuit: () -> Void = {}

    @State private var ackRisk = false
    @State private var ackWarranty = false
    @State private var ackBackup = false
    @State private var ackUnofficial = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.orange)
                VStack(alignment: .leading) {
                    Text("XoverLab — read this first").font(.title2.bold())
                    Text("Unofficial firmware tuning tool").foregroundStyle(.secondary)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Independent project")
                        .font(.headline)
                    Text("XoverLab is not affiliated with, endorsed by or supported by Klipsch Group, Inc. \"Klipsch\" and \"The Fives\" are trademarks of their respective owner and are only used to describe compatibility.")
                    Text("No firmware included")
                        .font(.headline)
                    Text("XoverLab contains no manufacturer firmware. It only modifies update files you downloaded yourself from the official source. Don't share firmware files.")
                    Text("Risks")
                        .font(.headline)
                    Text("Flashing modified firmware can make the speaker unusable, can damage the drivers (especially settings that send more bass or power to a driver than the factory tuning), and can void the warranty. Some values in the app are estimates. The software is provided \"as is\", without any warranty; the authors are not liable for any damage.")
                    Text("Supported models")
                        .font(.headline)
                    ForEach(SupportedModels.entries) { e in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.model).bold()
                            Text("Firmware: \(e.firmware)").font(.caption)
                            Text(e.status).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            .frame(minHeight: 220)

            if !readOnly {
                Divider()
                Toggle("I understand that modifying firmware can make my speaker unusable or damage the drivers.", isOn: $ackRisk)
                Toggle("I understand that it may void my warranty and that I use XoverLab at my own risk.", isOn: $ackWarranty)
                Toggle("I will keep the original firmware files so I can restore the factory state.", isOn: $ackBackup)
                Toggle("I understand that XoverLab is unofficial and not supported by the manufacturer.", isOn: $ackUnofficial)
                HStack {
                    Button("Quit", role: .cancel, action: onQuit)
                    Spacer()
                    Button("Accept and continue", action: onAccept)
                        .buttonStyle(.borderedProminent)
                        .disabled(!(ackRisk && ackWarranty && ackBackup && ackUnofficial))
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24)
        .frame(width: 600)
        .frame(minHeight: readOnly ? 480 : 620)
    }
}
