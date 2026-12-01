import XoverCore
import SwiftUI
import UniformTypeIdentifiers

struct FirmwareView: View {
    @Environment(AppModel.self) private var model
    var onContinue: () -> Void
    @State private var importing = false
    @State private var dropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            WarningBanner(text: "Unofficial tool, not affiliated with the speaker manufacturer. Flashing modified firmware can brick your speaker or damage the drivers, and may void the warranty. Always keep the original files. See Help → Disclaimer & Supported Models.")

            dropZone

            if !model.detectedChanges.isEmpty {
                Card(title: "Patched files detected — settings taken over", systemImage: "arrow.uturn.backward.circle") {
                    Text("These files already contained changes. XoverLab restored the factory values internally and loaded the changes into the settings, so you can see and edit them. Exports always start from the factory files.")
                        .font(.callout).foregroundStyle(.secondary)
                    ForEach(Array(model.detectedChanges.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    }
                }
            }

            if let err = model.dspError { errorRow(err) }
            if let err = model.mcuError { errorRow(err) }

            HStack(alignment: .top, spacing: 16) {
                dspCard
                mcuCard
            }

            if !model.ignoredFiles.isEmpty {
                Text("Ignored: " + model.ignoredFiles.joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
            }

            if model.dsp != nil || model.mcu != nil {
                Button("Continue to Sub-Out", action: onContinue)
                    .buttonStyle(.borderedProminent)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.folder, .data],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.load(urls: urls) }
        }
    }

    private var dropZone: some View {
        VStack(spacing: 10) {
            Image(systemName: "tray.and.arrow.down").font(.system(size: 34)).foregroundStyle(.secondary)
            Text("Drop the firmware update folder or .bin files here").font(.title3)
            Text("For Klipsch The Fives: use the files from the manufacturer's official update download (DSPTFV03.bin, MCUTFV03.bin, …).")
                .font(.callout).foregroundStyle(.secondary)
            Button("Choose Files or Folder…") { importing = true }
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity, minHeight: 180)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .foregroundStyle(dropTargeted ? Color.accentColor : Color.secondary.opacity(0.5))
        )
        .dropDestination(for: URL.self) { urls, _ in
            model.load(urls: urls)
            return true
        } isTargeted: { dropTargeted = $0 }
    }

    private var dspCard: some View {
        Card(title: "DSP image", systemImage: "waveform") {
            if let d = model.dsp {
                fileRow(d.url)
                if !model.otherDSPs.isEmpty {
                    Text("Also patched with the same settings: " + model.otherDSPs.map(\.url.lastPathComponent).joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                check("Checksum valid", detail: String(format: "0x%08X at 0x%04X", d.image.checksum, d.image.checksumOffset))
                check("Self-test passed", detail: "filters regenerate bit-exact")
                Divider()
                Text("Crossover sections (at \(Int(model.sampleRate / 1000)) kHz)").font(.subheadline.bold())
                ForEach(DSPImage.Group.allCases, id: \.self) { g in
                    ForEach(d.image.sections[g] ?? [], id: \.offset) { s in
                        Text(String(format: "0x%04X  %@  %.0f Hz  Q %.2f",
                                    s.offset, g.rawValue, s.filter.frequency(fs: model.sampleRate), s.filter.q))
                            .font(.system(.caption, design: .monospaced))
                    }
                }
            } else {
                Text("Not loaded. Needed for crossover changes.").foregroundStyle(.secondary)
            }
        }
    }

    private var mcuCard: some View {
        Card(title: "MCU firmware", systemImage: "cpu") {
            if let m = model.mcu {
                fileRow(m.url)
                if !model.otherMCUs.isEmpty {
                    Text("Also patched with the same settings: " + model.otherMCUs.map(\.url.lastPathComponent).joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                check("Dynamic-bass table found", detail: String(format: "61 steps at 0x%05X", m.image.tableOffset))
                check("Table is stock", detail: "+20 dB to step 20, then −0.5 dB/step")
            } else {
                Text("Not loaded. Needed for dynamic bass changes.").foregroundStyle(.secondary)
            }
        }
    }

    private func fileRow(_ url: URL) -> some View {
        Label(url.lastPathComponent, systemImage: "doc").font(.body.monospaced())
    }

    private func check(_ title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text(title)
            Text(detail).foregroundStyle(.secondary).font(.caption)
        }
    }

    private func errorRow(_ text: String) -> some View {
        Label(text, systemImage: "xmark.octagon.fill")
            .foregroundStyle(.red)
            .textSelection(.enabled)
    }
}
