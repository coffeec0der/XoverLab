import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ExportView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Card(title: "Files that will be patched", systemImage: "doc.on.doc") {
                if model.pendingWrites.isEmpty {
                    Text("Nothing to export yet. Load firmware and change a setting.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.pendingWrites, id: \.self) { name in
                        Label(name, systemImage: "doc.badge.gearshape").font(.body.monospaced())
                    }
                    Text("Files keep their original names, as the USB updater expects. A summary (XoverLab-changes.txt) is written too.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let issue = model.dspIssue, model.dspChanged {
                    Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                if let issue = model.dynamicBassIssue {
                    Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }

            Card(title: "Prepare USB stick", systemImage: "externaldrive") {
                Text("Writes the complete update package to the USB stick: every original file from the Klipsch package, with the patched files swapped in.")
                    .font(.callout).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Format the stick as FAT32 first (this erases it):").font(.callout.bold())
                    step(1, "Open Disk Utility and choose View → Show All Devices.")
                    step(2, "Select the USB stick itself (the top entry), then click Erase.")
                    step(3, "Format: MS-DOS (FAT), Scheme: Master Boot Record, then Erase.")
                    step(4, "Click Prepare USB Stick below and select the stick itself, not a folder on it.")
                    Button("Open Disk Utility") { openDiskUtility() }
                        .padding(.top, 2)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                Text("\(model.packageFiles.count) file(s) in the loaded package: "
                     + model.packageFiles.map(\.lastPathComponent).joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
                Button {
                    chooseFolder(title: "Choose the USB stick for the update package", prompt: "Write Package Here") { url in
                        guard driveLooksUsable(url) else { return }
                        let conflicts = model.usbConflicts(in: url)
                        if conflicts.isEmpty || confirmOverwrite(conflicts) { model.prepareUSB(at: url) }
                    }
                } label: {
                    Label("Prepare USB Stick…", systemImage: "externaldrive.badge.plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.pendingWrites.isEmpty || model.packageFiles.isEmpty)
            }

            if let err = model.exportError {
                Label(err, systemImage: "xmark.octagon.fill").foregroundStyle(.red).textSelection(.enabled)
            }
            if let result = model.lastExport {
                Card(title: result.isUSBStick ? "USB stick ready" : "Exported", systemImage: "checkmark.seal.fill") {
                    ForEach(result.written, id: \.self) { url in
                        Text(url.lastPathComponent).font(.body.monospaced())
                    }
                    Text("After updating, unplug the speaker for 30 seconds so the DSP reloads its settings.")
                        .font(.callout)
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting(result.written)
                    }
                }
            }

            Card(title: "Before you flash", systemImage: "checklist") {
                bullet("Only The Fives with the DSPTFV/MCUTFV files have been tested (on one pair). Other models and the FIVES* files are untested.")
                bullet("Change one thing at a time and listen after each update.")
                bullet("Keep the original files so you can flash them back: format the stick, copy the original package onto it and update again.")
                bullet("Unplug the speaker for 30 seconds after an update so the DSP reloads.")
            }

            Card(title: "Presets", systemImage: "square.stack.3d.up") {
                Text("Save all settings to a file to reuse or share them, or reset everything to stock.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Save Preset…") { savePreset() }
                    Button("Load Preset…") { loadPreset() }
                    Spacer()
                    Button("Reset everything to stock", role: .destructive) { model.resetAll() }
                }
                if let msg = model.presetMessage {
                    Text(msg).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func bullet(_ text: String) -> some View {
        Label(text, systemImage: "circle.fill")
            .labelStyle(BulletLabelStyle())
    }

    private func chooseFolder(title: String, prompt: String, then action: (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = prompt
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            action(url)
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(n).").monospacedDigit().foregroundStyle(.secondary)
            Text(text)
        }
        .font(.callout)
    }

    private func openDiskUtility() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Disk Utility.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Checks the chosen location before writing: an external drive must be FAT, and the package
    /// must go to the top level of the stick. Internal folders are allowed (to copy manually later).
    private func driveLooksUsable(_ url: URL) -> Bool {
        let keys: Set<URLResourceKey> = [.volumeIsInternalKey, .volumeURLKey, .volumeNameKey]
        let values = try? url.resourceValues(forKeys: keys)
        if values?.volumeIsInternal == true { return true }

        var fs = statfs()
        var fsType = ""
        if statfs(url.path, &fs) == 0 {
            var typeName = fs.f_fstypename
            let capacity = MemoryLayout.size(ofValue: typeName)
            fsType = withUnsafePointer(to: &typeName) {
                $0.withMemoryRebound(to: CChar.self, capacity: capacity) {
                    String(cString: $0)
                }
            }
        }
        let name = values?.volumeName ?? "This drive"
        if fsType != "msdos" {
            let alert = NSAlert()
            alert.messageText = "\(name) is not formatted as FAT32"
            alert.informativeText = "The speaker's USB update needs a FAT32 stick" + (fsType.isEmpty ? "" : " (this one is \(fsType))")
                + ". Format it in Disk Utility first: Erase, Format MS-DOS (FAT), Scheme Master Boot Record. This erases the stick."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Open Disk Utility")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn { openDiskUtility() }
            return false
        }
        if let root = values?.volume, root.standardizedFileURL.path != url.standardizedFileURL.path {
            let alert = NSAlert()
            alert.messageText = "Write into a folder on the stick?"
            alert.informativeText = "The speaker looks for the update files at the top level of the stick. Select the stick itself (\(name)) instead of a folder on it."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Write Here Anyway")
            return alert.runModal() == .alertSecondButtonReturn
        }
        return true
    }

    private func confirmOverwrite(_ names: [String]) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Replace existing files?"
        alert.informativeText = "This folder already contains: " + names.joined(separator: ", ")
            + ".\n\nThey will be replaced. Make sure this is not the folder with your only copy of the original firmware."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Replace")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func savePreset() {
        let panel = NSSavePanel()
        panel.title = "Save preset"
        panel.nameFieldStringValue = "XoverLab preset.json"
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url { model.savePreset(to: url) }
    }

    private func loadPreset() {
        let panel = NSOpenPanel()
        panel.title = "Load preset"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { model.loadPreset(from: url) }
    }
}

private struct BulletLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon.font(.system(size: 5)).foregroundStyle(.secondary)
            configuration.title
        }
    }
}
