import Foundation
import XoverCore
import Observation

struct LoadedFile<T> {
    let url: URL
    let image: T
}

struct ExportResult {
    let folder: URL
    let written: [URL]
    let isUSBStick: Bool
}

/// Editable state of one of Klipsch's EQ filters.
struct EQBand: Identifiable, Equatable {
    let offset: Int
    let stockGainDB: Double
    var stockFrequency: Double // Hz at the currently assumed sample rate
    let stockQ: Double
    var gainDB: Double
    var frequency: Double
    var q: Double

    var id: Int { offset }
    var changed: Bool {
        abs(gainDB - stockGainDB) > 1e-6 || abs(frequency - stockFrequency) > 1e-6 || abs(q - stockQ) > 1e-6
    }
}

/// An extra correction band that replaces a tone-control filter in the MCU.
struct ExtraBand: Codable, Equatable {
    var enabled: Bool
    var frequency: Double   // Hz at the assumed sample rate
    var gainDB: Double
    var q: Double
}

/// All user settings, saved/loaded as a preset file (JSON).
struct Preset: Codable, Equatable {
    var version = 1
    var sampleRate: Double
    var subEnabled: Bool
    var subLowPassScale: Double
    var mainHighPassScale: Double
    var subLinked: Bool
    var applyInBothModes: Bool
    var crossoverEnabled: Bool
    var lowPassScale: Double
    var highPassScale: Double
    var linked: Bool
    var levelsEnabled: Bool
    var subLevelDB: Double
    var subInverted: Bool
    var tweeterLevelDB: Double
    var bassBoostDB: Double?
    /// EQ bands keyed by hex offset, e.g. "0x045C".
    var eq: [String: EQPresetBand]
    var dynamicBassEnabled: Bool
    var knee: Int
    var rate: Double
    var maxBoost: Double
    /// Shelf range of the dynamic boost (stock 20 dB). Optional for older preset files.
    var dynamicMax: Double?
    // Q / slope / woofer protection (optional for older preset files)
    var subQ: Double?
    var mainHighPassQ: Double?
    var alwaysHighPassQ: Double?
    var subSlope12: Bool?
    var alwaysHighPassCustomHz: Double?
    // boost shapes (optional for older preset files)
    var dynamicKind: String?
    var dynamicFrequency: Double?
    var dynamicQ: Double?
    var bassBoostFrequency: Double?
    var bassBoostQ: Double?
    var expertMode: Bool?
    // extra correction bands (optional for older preset files)
    var extraBands: [ExtraBand]?
    var extraBandsAllPositions: Bool?

    struct EQPresetBand: Codable, Equatable {
        var gainDB: Double
        var frequency: Double
        var q: Double
    }
}

@MainActor
@Observable
final class AppModel {
    // MARK: loaded firmware
    var dsp: LoadedFile<DSPImage>?
    var mcu: LoadedFile<MCUImage>?
    /// Older versions in the same package (e.g. DSPTFV02 next to DSPTFV03). Which one the speaker
    /// installs is unknown, so every version gets the same settings on export.
    var otherDSPs: [LoadedFile<DSPImage>] = []
    var otherMCUs: [LoadedFile<MCUImage>] = []
    var allDSPs: [LoadedFile<DSPImage>] { otherDSPs + (dsp.map { [$0] } ?? []) }
    var allMCUs: [LoadedFile<MCUImage>] { otherMCUs + (mcu.map { [$0] } ?? []) }
    var dspError: String?
    var mcuError: String?
    var ignoredFiles: [String] = []
    /// Every .bin file of the loaded update package (for the USB stick builder).
    var packageFiles: [URL] = []
    /// Changes found in already-patched files on load (the settings were taken over from them).
    var detectedChanges: [String] = []
    /// Patched files seen during loading, applied to the settings once everything is loaded.
    private var pendingDSPRestore: [URL: Factory.RestoredDSP] = [:]
    private var pendingMCURestore: [URL: Factory.RestoredMCU] = [:]

    // MARK: sub-out crossover settings
    var subEnabled = true
    var subLowPassScale: Double = 1.0 {
        didSet { if subLinked && mainHighPassScale != subLowPassScale { mainHighPassScale = subLowPassScale } }
    }
    var mainHighPassScale: Double = 1.0
    var subLinked = true {
        didSet { if subLinked { mainHighPassScale = subLowPassScale } }
    }
    var acceptWooferRisk = false
    /// Also move the always-on speaker high-pass (0x07B0). Off by default: hardware tests showed the
    /// sub-detect high-pass (0x01B0) already applies whenever a sub is plugged in; raising 0x07B0 as
    /// well makes the speakers thin without a sub and the woofer slope too steep with one.
    var applyInBothModes = false
    /// Woofer protection high-pass frequency when it does not follow the speaker high-pass (stock on load).
    var alwaysHighPassCustomHz: Double = 0
    // Q and slope (stock values set on load)
    var subQ: Double = 0.71
    var mainHighPassQ: Double = 0.71
    var alwaysHighPassQ: Double = 0.73
    var subSlope12 = false

    // MARK: woofer/tweeter crossover settings
    var crossoverEnabled = true
    var sampleRate: Double = DSPImage.assumedSampleRate {
        didSet {
            // EQ bands are kept in Hz: rescale so the underlying filters do not move
            guard oldValue > 0, oldValue != sampleRate else { return }
            let k = sampleRate / oldValue
            alwaysHighPassCustomHz *= k
            for i in extraBands.indices { extraBands[i].frequency *= k }
            dynamicFrequency *= k
            bassBoostFrequency *= k
            for i in eqBands.indices {
                eqBands[i].frequency *= k
                eqBands[i].stockFrequency *= k
            }
        }
    }
    var lowPassScale: Double = 1.0 {
        didSet { if linked && highPassScale != lowPassScale { highPassScale = lowPassScale } }
    }
    var highPassScale: Double = 1.0
    var linked = true {
        didSet { if linked { highPassScale = lowPassScale } }
    }
    var acceptTweeterRisk = false

    // MARK: levels & EQ settings
    var levelsEnabled = true
    var subLevelDB: Double = 0
    var subInverted = false
    var tweeterLevelDB: Double = 0
    /// Fixed bass boost of the Dynamic Bass mode (0...12 dB; above stock needs consent); stock on load.
    var bassBoostDB: Double = 0
    /// Fixed boost centre frequency (Hz at the assumed sample rate) and Q; stock on load.
    var bassBoostFrequency: Double = 40
    var bassBoostQ: Double = 0.5
    var eqBands: [EQBand] = []

    // MARK: dynamic bass settings
    var dynamicBassEnabled = true
    var knee: Int = 24
    var rate: Double = 1.0
    var maxBoost: Double = MCUImage.maxBoostDB
    /// Shape of the dynamic boost: kind, frequency (Hz at the assumed sample rate) and Q.
    var dynamicKind: MCUImage.BoostShape.Kind = .shelf
    var dynamicFrequency: Double = 50
    var dynamicQ: Double = 1 / 2.0.squareRoot()
    /// Range of the dynamic boost (stock 20 dB, up to 24).
    var dynamicMax: Double = MCUImage.maxBoostDB {
        didSet { if maxBoost > dynamicMax || abs(maxBoost - oldValue) < 1e-9 { maxBoost = dynamicMax } }
    }

    // MARK: extra correction bands (replace the bass / treble tone controls)
    /// Band 1 replaces the bass control, band 2 the mid control, band 3 the treble control.
    var extraBands: [ExtraBand] = [
        ExtraBand(enabled: false, frequency: 194, gainDB: -7, q: 6.5),
        ExtraBand(enabled: false, frequency: 271, gainDB: -4, q: 9),
        ExtraBand(enabled: false, frequency: 120, gainDB: -3, q: 4),
    ]
    /// true: band at every tone-control position (controls disabled, band can't be lost).
    var extraBandsAllPositions = true

    var toneBands: MCUImage.ToneBands {
        func f(_ b: ExtraBand) -> Biquad? {
            b.enabled ? Biquad.peaking(w0: 2 * .pi * b.frequency / sampleRate, q: b.q, gainDB: b.gainDB) : nil
        }
        return MCUImage.ToneBands(band1: f(extraBands[0]), band2: f(extraBands[1]), band3: f(extraBands[2]),
                                  allPositions: extraBandsAllPositions)
    }

    var toneChanged: Bool { !toneBands.isEmpty }

    var toneIssue: String? {
        guard toneChanged else { return nil }
        if mcu == nil { return "Load the MCU file (MCUTFV02/03) to use the extra bands." }
        if allMCUs.contains(where: { !$0.image.supportsToneBands }) {
            return "Extra bands need the stock tone-control tables (MCUTFV02/03)."
        }
        for b in extraBands where b.enabled {
            if !limits.eqGain.contains(b.gainDB) || !limits.eqQ.contains(b.q) { return "An extra band is outside the allowed range." }
            if b.frequency < 20 || b.frequency > 0.45 * sampleRate { return "An extra band frequency is out of range." }
        }
        return nil
    }

    // MARK: limits
    /// Expert mode: much looser limits (coefficient range and filter stability are always checked).
    var expertMode = false
    var limits: Limits { Limits.forMode(expert: expertMode) }

    // MARK: export
    var lastExport: ExportResult?
    var exportError: String?
    var presetMessage: String?

    // MARK: loading

    /// Accepts folders and/or individual files. Detects files by their Klipsch names.
    func load(urls: [URL]) {
        // keep access to dropped/picked folders open while their files are read
        let accessed = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer { accessed.forEach { $0.stopAccessingSecurityScopedResource() } }

        var files: [URL] = []
        for url in urls {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
                files += items.filter { $0.pathExtension.lowercased() == "bin" }
            } else {
                files.append(url)
            }
        }
        ignoredFiles = []
        detectedChanges = []
        pendingDSPRestore = [:]
        pendingMCURestore = [:]
        dsp = nil
        mcu = nil
        otherDSPs = []
        otherMCUs = []
        packageFiles = files.sorted { $0.lastPathComponent < $1.lastPathComponent }
        // sorted so the highest version (e.g. TFV03 over TFV02) is loaded last and wins
        for url in packageFiles {
            loadFile(url)
        }
        // FIVESMCU goes with FIVESDSP (a different DSP chip; which hardware uses it is unknown).
        // When the newer MCUTFV files are present, leave it untouched (copied unchanged).
        if let m = mcu, m.url.lastPathComponent.uppercased().hasPrefix("MCUTFV") {
            let older = otherMCUs.filter { $0.url.lastPathComponent.uppercased().hasPrefix("FIVES") }
            otherMCUs.removeAll { $0.url.lastPathComponent.uppercased().hasPrefix("FIVES") }
            ignoredFiles += older.map { "\($0.url.lastPathComponent) (belongs to the FIVESDSP chip set, copied unchanged)" }
        }
        applyDetectedChanges()
        lastExport = nil
        exportError = nil
    }

    private func loadFile(_ url: URL) {
        let name = url.lastPathComponent.uppercased()
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }

        if name.hasPrefix("DSPTFV") {
            loadDSP(url)
        } else if name.hasPrefix("MCUTFV") || name.hasPrefix("FIVESMCU") {
            loadMCU(url)
        } else if name.hasPrefix("FIVESDSP") {
            ignoredFiles.append("\(url.lastPathComponent) (different DSP chip format, not tested, copied unchanged)")
        } else if name.hasPrefix("HDMTFV") || name.hasPrefix("FIVESHDM") {
            ignoredFiles.append("\(url.lastPathComponent) (HDMI firmware, copied unchanged to a USB stick)")
        } else if (try? DSPImage(contentsOf: url)) != nil {
            loadDSP(url)
        } else if (try? MCUImage(contentsOf: url)) != nil {
            loadMCU(url)
        } else {
            ignoredFiles.append("\(url.lastPathComponent) (not recognised)")
        }
    }

    private func loadDSP(_ url: URL) {
        do {
            let bytes = [UInt8](try Data(contentsOf: url))
            // Known factory file (possibly patched)? Then work from the exact factory image.
            let img: DSPImage
            if let r = Factory.restoreDSP(bytes: bytes, nameHint: url.lastPathComponent) {
                img = r.image
                if r.wasModified { pendingDSPRestore[url] = r }
            } else {
                img = try DSPImage(bytes: bytes)
            }
            try img.selfTest()
            if let previous = dsp { otherDSPs.append(previous) }
            dsp = LoadedFile(url: url, image: img)
            dspError = nil
            resetLevels()
            alwaysHighPassCustomHz = stockAlwaysHz
            subQ = stockSubQ
            mainHighPassQ = stockMainHighPassQ
            alwaysHighPassQ = stockAlwaysHighPassQ
            subSlope12 = false
        } catch {
            dspError = "\(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    private func loadMCU(_ url: URL) {
        do {
            let bytes = [UInt8](try Data(contentsOf: url))
            let img: MCUImage
            if let r = Factory.restoreMCU(bytes: bytes) {
                img = r.image
                if r.wasModified { pendingMCURestore[url] = r }
            } else {
                img = try MCUImage(bytes: bytes)
            }
            if let previous = mcu { otherMCUs.append(previous) }
            mcu = LoadedFile(url: url, image: img)
            mcuError = nil
        } catch {
            mcuError = "\(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    // MARK: taking over settings from patched files

    /// When loaded files were already patched, the app works from the restored factory images and
    /// puts the changes it found back into the settings, so they are visible and editable.
    private func applyDetectedChanges() {
        var notes: [String] = []
        if let d = dsp, let r = pendingDSPRestore[d.url] {
            let det = Factory.detect(loaded: r.loadedBytes, factory: d.image, fs: sampleRate)
            apply(det)
            notes.append("\(d.url.lastPathComponent) was already patched (based on \(r.versionName)):")
            notes += det.summary.map { "  " + $0 }
        }
        for o in otherDSPs where pendingDSPRestore[o.url] != nil {
            notes.append("\(o.url.lastPathComponent) was also patched; it is restored to factory and gets the same settings on export.")
        }
        if let m = mcu, let r = pendingMCURestore[m.url] {
            let det = Factory.detectDynamic(r)
            apply(det)
            notes.append("\(m.url.lastPathComponent) was already patched (based on \(r.versionName)):")
            notes += det.summary.map { "  " + $0 }
        }
        for o in otherMCUs where pendingMCURestore[o.url] != nil {
            notes.append("\(o.url.lastPathComponent) was also patched; it is restored to factory and gets the same settings on export.")
        }
        // values beyond the standard limits need Expert mode to stay editable
        if !notes.isEmpty && !valuesFit(.standard) && valuesFit(.expert) {
            expertMode = true
            notes.append("Some values are outside the standard limits, so Expert mode was switched on.")
        } else if !notes.isEmpty && crossoverChanged && !expertMode {
            expertMode = true
            notes.append("The woofer/tweeter crossover was changed in these files, so Expert mode was switched on to keep that change.")
        }
        detectedChanges = notes
        pendingDSPRestore = [:]
        pendingMCURestore = [:]
    }

    private func apply(_ d: Factory.DetectedDSP) {
        subLinked = false
        subLowPassScale = d.subLowPassScale
        mainHighPassScale = d.mainHighPassScale
        subLinked = abs(d.subLowPassScale - d.mainHighPassScale) < 1e-4
        subQ = d.subQ ?? stockSubQ
        mainHighPassQ = d.mainHighPassQ ?? stockMainHighPassQ
        alwaysHighPassQ = d.alwaysHighPassQ ?? stockAlwaysHighPassQ
        subSlope12 = d.subSlope12
        let alwaysHz = stockAlwaysHz * d.alwaysHighPassScale
        if abs(d.alwaysHighPassScale - 1) > 1e-6 && subChanged && abs(alwaysHz - mainHighPassHz) < 0.5 {
            applyInBothModes = true
        } else {
            applyInBothModes = false
            alwaysHighPassCustomHz = alwaysHz
        }
        linked = false
        lowPassScale = d.wooferLowPassScale
        highPassScale = d.tweeterHighPassScale
        linked = abs(d.wooferLowPassScale - d.tweeterHighPassScale) < 1e-4
        subLevelDB = (d.subLevelDB * 10).rounded() / 10
        subInverted = d.subInverted
        tweeterLevelDB = (d.tweeterLevelDB * 10).rounded() / 10
        if let b = d.bassBoostDB { bassBoostDB = (b * 100).rounded() / 100 }
        if let w = d.bassBoostW0 { bassBoostFrequency = w * sampleRate / (2 * .pi) }
        if let q = d.bassBoostQ { bassBoostQ = q }
        for i in eqBands.indices {
            if let f = d.eq[eqBands[i].offset] {
                eqBands[i].gainDB = f.gainDB
                eqBands[i].frequency = f.frequency(fs: sampleRate)
                eqBands[i].q = f.q
            }
        }
        // the flashed file already contained these values: accept what they need
        if mainHighPassScale < 0.85 || alwaysHighPassHz < stockAlwaysHz - 0.5 || mainHighPassQ > 0.75
            || bassBoostDB > stockBassBoostDB + 0.01 { acceptWooferRisk = true }
        if highPassScale < 0.85 { acceptTweeterRisk = true }
    }

    private func apply(_ d: Factory.DetectedDynamic) {
        if let b = d.toneBands.band1 {
            extraBands[0] = ExtraBand(enabled: true, frequency: b.frequency(fs: sampleRate), gainDB: b.gainDB, q: b.q)
        }
        if let b = d.toneBands.band2 {
            extraBands[1] = ExtraBand(enabled: true, frequency: b.frequency(fs: sampleRate), gainDB: b.gainDB, q: b.q)
        }
        if let b = d.toneBands.band3 {
            extraBands[2] = ExtraBand(enabled: true, frequency: b.frequency(fs: sampleRate), gainDB: b.gainDB, q: b.q)
        }
        if !d.toneBands.isEmpty { extraBandsAllPositions = d.toneBands.allPositions }
        dynamicKind = d.shape.kind
        dynamicFrequency = d.shape.frequencyNormalised * sampleRate
        dynamicQ = d.shape.q
        dynamicMax = d.dynamicMax
        knee = d.knee
        rate = d.rate
        maxBoost = d.maxBoost ?? dynamicMax
        if dynamicMax > MCUImage.maxBoostDB + 1e-9 && dynamicMax - MCUImage.maxBoostDB > fixedBoostReduction + 1e-9 {
            acceptWooferRisk = true
        }
    }

    /// Whether all current settings fit the given limits.
    private func valuesFit(_ l: Limits) -> Bool {
        let scalesOK = [subLowPassScale, mainHighPassScale, lowPassScale, highPassScale].allSatisfy {
            $0 >= l.crossoverScale.lowerBound * 0.995 && $0 <= l.crossoverScale.upperBound * 1.005
        }
        let eqOK = eqBands.allSatisfy { !$0.changed || (l.eqGain.contains($0.gainDB) && l.eqQ.contains($0.q)) }
        return scalesOK && eqOK
            && l.subLevel.contains(subLevelDB) && l.tweeterLevel.contains(tweeterLevelDB)
            && (abs(subQ - stockSubQ) < 1e-3 || l.subQ.contains(subQ))
            && (abs(mainHighPassQ - stockMainHighPassQ) < 1e-3 || l.highPassQ.contains(mainHighPassQ))
            && (abs(alwaysHighPassQ - stockAlwaysHighPassQ) < 1e-3 || l.highPassQ.contains(alwaysHighPassQ))
            && l.bassBoost.contains(bassBoostDB)
            && dynamicMax <= l.dynamicMax.upperBound + 1e-9
            && l.dynamicQ(dynamicKind).contains(dynamicQ) && l.rate.contains(rate)
    }

    // MARK: crossover helpers

    var stockLowPassHz: Double { dsp?.image.lowPassReference(fs: sampleRate) ?? 0 }
    var stockHighPassHz: Double { dsp?.image.highPassReference(fs: sampleRate) ?? 0 }

    var lowPassHz: Double {
        get { stockLowPassHz * lowPassScale }
        set { if stockLowPassHz > 0 { lowPassScale = min(limits.crossoverScale.upperBound, max(limits.crossoverScale.lowerBound, newValue / stockLowPassHz)) } }
    }

    var highPassHz: Double {
        get { stockHighPassHz * highPassScale }
        set { if stockHighPassHz > 0 { highPassScale = min(limits.crossoverScale.upperBound, max(limits.crossoverScale.lowerBound, newValue / stockHighPassHz)) } }
    }

    /// The woofer/tweeter crossover is only exported in Expert mode (the speaker isn't designed for it).
    var crossoverActive: Bool { crossoverEnabled && expertMode }
    var crossoverChanged: Bool { abs(lowPassScale - 1) > 1e-9 || abs(highPassScale - 1) > 1e-9 }

    // MARK: sub-out helpers

    var stockSubHz: Double { dsp?.image.subReference(fs: sampleRate) ?? 0 }

    var subLowPassHz: Double {
        get { stockSubHz * subLowPassScale }
        set { if stockSubHz > 0 { subLowPassScale = min(limits.crossoverScale.upperBound, max(limits.crossoverScale.lowerBound, newValue / stockSubHz)) } }
    }

    var mainHighPassHz: Double {
        get { stockSubHz * mainHighPassScale }
        set { if stockSubHz > 0 { mainHighPassScale = min(limits.crossoverScale.upperBound, max(limits.crossoverScale.lowerBound, newValue / stockSubHz)) } }
    }

    var subChanged: Bool { abs(subLowPassScale - 1) > 1e-9 || abs(mainHighPassScale - 1) > 1e-9 }

    var stockAlwaysHz: Double { dsp?.image.reference(.alwaysHighPass, fs: sampleRate) ?? 0 }
    var hasAlwaysHighPass: Bool { !(dsp?.image.alwaysHighPass.isEmpty ?? true) }

    /// Frequency the always-on speaker high-pass will get (stock if not following).
    var alwaysHighPassHz: Double {
        guard hasAlwaysHighPass else { return 0 }
        if applyInBothModes { return subChanged ? mainHighPassHz : stockAlwaysHz }
        return alwaysHighPassCustomHz > 0 ? alwaysHighPassCustomHz : stockAlwaysHz
    }

    var stockSubQ: Double { dsp?.image.subLowPass.first?.filter.q ?? 0.71 }
    var stockMainHighPassQ: Double { dsp?.image.mainHighPass.first?.filter.q ?? 0.71 }
    var stockAlwaysHighPassQ: Double { dsp?.image.alwaysHighPass.first?.filter.q ?? 0.73 }

    var qChanged: Bool {
        abs(subQ - stockSubQ) > 1e-3 || abs(mainHighPassQ - stockMainHighPassQ) > 1e-3
            || abs(alwaysHighPassQ - stockAlwaysHighPassQ) > 1e-3 || subSlope12
    }

    /// Q presets, chosen from the summed response of speakers + sub (incl. a woofer roll-off model).
    struct QPreset: Identifiable {
        let name: String
        let detail: String
        let subQ: Double?        // nil = stock
        let mainQ: Double?
        var id: String { name }
    }

    static let qPresets = [
        QPreset(name: "Factory", detail: "Sub 24 dB/oct Q 0.71, speakers Q 0.71", subQ: nil, mainQ: nil),
        QPreset(name: "Softer woofer (recommended)", detail: "Speaker high-pass Q 0.6: gentler woofer roll-off, flattest sum", subQ: nil, mainQ: 0.6),
        QPreset(name: "Smooth", detail: "Speaker high-pass Q 0.5: softest woofer roll-off, small dip possible", subQ: nil, mainQ: 0.5),
        QPreset(name: "Tight sub", detail: "Sub Q 0.6 + speaker Q 0.6: sub rolls off a bit earlier, tighter bass", subQ: 0.6, mainQ: 0.6),
    ]

    func apply(_ p: QPreset) {
        subSlope12 = false
        subQ = p.subQ ?? stockSubQ
        mainHighPassQ = p.mainQ ?? stockMainHighPassQ
    }

    func resetSub() {
        subLinked = true
        subLowPassScale = 1
        mainHighPassScale = 1
        acceptWooferRisk = false
        applyInBothModes = false
        alwaysHighPassCustomHz = stockAlwaysHz
        subQ = stockSubQ
        mainHighPassQ = stockMainHighPassQ
        alwaysHighPassQ = stockAlwaysHighPassQ
        subSlope12 = false
    }

    func resetCrossover() {
        linked = true
        lowPassScale = 1
        highPassScale = 1
        acceptTweeterRisk = false
    }

    // MARK: levels & EQ helpers

    var stockBassBoostDB: Double { dsp?.image.bassBoost?.filter.gainDB ?? 0 }
    var stockBassBoostFrequency: Double { dsp?.image.bassBoost?.filter.frequency(fs: sampleRate) ?? 40 }
    var stockBassBoostQ: Double { dsp?.image.bassBoost?.filter.q ?? 0.5 }
    var bassBoostShapeChanged: Bool {
        abs(bassBoostFrequency - stockBassBoostFrequency) > 0.05 || abs(bassBoostQ - stockBassBoostQ) > 1e-3
    }
    var stockTweeterGainDB: Double { dsp?.image.tweeterLevelSection?.filter.gainDB ?? 0 }

    var levelsChanged: Bool {
        abs(subLevelDB) > 1e-9 || subInverted || abs(tweeterLevelDB) > 1e-9
            || abs(bassBoostDB - stockBassBoostDB) > 1e-6 || bassBoostShapeChanged || eqBands.contains { $0.changed }
    }

    func resetLevels() {
        subLevelDB = 0
        subInverted = false
        tweeterLevelDB = 0
        bassBoostDB = stockBassBoostDB
        bassBoostFrequency = stockBassBoostFrequency
        bassBoostQ = stockBassBoostQ
        eqBands = (dsp?.image.eqSections ?? []).map { s in
            let f = s.filter.frequency(fs: sampleRate)
            return EQBand(offset: s.offset, stockGainDB: s.filter.gainDB, stockFrequency: f, stockQ: s.filter.q,
                          gainDB: s.filter.gainDB, frequency: f, q: s.filter.q)
        }
    }

    func flattenEQ() {
        for i in eqBands.indices { eqBands[i].gainDB = 0 }
    }

    // MARK: combined DSP patch

    /// Scale factors that will be applied to the DSP image (only enabled sections).
    var dspScales: DSPImage.Scales {
        var s = DSPImage.Scales()
        if subEnabled {
            s.subLowPass = subLowPassScale
            s.mainHighPass = mainHighPassScale
            if stockAlwaysHz > 0, alwaysHighPassHz > 0 { s.alwaysHighPass = alwaysHighPassHz / stockAlwaysHz }
        }
        if crossoverActive { s.wooferLowPass = lowPassScale; s.tweeterHighPass = highPassScale }
        return s
    }

    /// Every DSP change that will be written.
    var dspEdits: DSPImage.Edits {
        var e = DSPImage.Edits(scales: dspScales)
        if subEnabled {
            if abs(subQ - stockSubQ) > 1e-3 { e.subQ = subQ }
            if abs(mainHighPassQ - stockMainHighPassQ) > 1e-3 { e.mainHighPassQ = mainHighPassQ }
            if abs(alwaysHighPassQ - stockAlwaysHighPassQ) > 1e-3 { e.alwaysHighPassQ = alwaysHighPassQ }
            e.subSlope12 = subSlope12
        }
        if levelsEnabled {
            e.subLevelDB = subLevelDB
            e.subInverted = subInverted
            e.tweeterLevelDB = tweeterLevelDB
            if abs(bassBoostDB - stockBassBoostDB) > 1e-6 { e.bassBoostDB = bassBoostDB }
            if bassBoostShapeChanged {
                e.bassBoostW0 = 2 * .pi * bassBoostFrequency / sampleRate
                e.bassBoostQ = bassBoostQ
            }
            for b in eqBands where b.changed {
                e.eq[b.offset] = DSPImage.EQEdit(gainDB: b.gainDB, w0: 2 * .pi * b.frequency / sampleRate, q: b.q)
            }
        }
        return e
    }

    var dspChanged: Bool { dspEdits != DSPImage.Edits() }

    /// Problem with the requested DSP changes, if any.
    var dspIssue: String? {
        dsp?.image.issue(for: dspEdits, acceptTweeterRisk: acceptTweeterRisk, acceptWooferRisk: acceptWooferRisk,
                         limits: limits)?
            .errorDescription
    }

    var crossoverIssue: String? { crossoverActive && crossoverChanged ? dspIssue : nil }
    var subIssue: String? {
        subEnabled && (subChanged || qChanged || abs(alwaysHighPassHz - stockAlwaysHz) > 1e-6) ? dspIssue : nil
    }
    var levelsIssue: String? { levelsEnabled && levelsChanged ? dspIssue : nil }

    // MARK: dynamic bass helpers

    var maxBoostCap: Double? { maxBoost < dynamicMax - 1e-9 ? maxBoost : nil }

    var dynamicBassCurve: [UInt8]? {
        try? MCUImage.curve(knee: knee, rate: rate, maxBoost: maxBoostCap, dBPerIndex: dynamicMax / Double(MCUImage.maxIndex),
                            limits: limits)
    }
    var dynamicShape: MCUImage.BoostShape {
        MCUImage.BoostShape(kind: dynamicKind, frequencyNormalised: dynamicFrequency / sampleRate, q: dynamicQ)
    }

    var dynamicBassChanged: Bool {
        (dynamicBassCurve.map { $0 != MCUImage.stockTable } ?? false) || abs(dynamicMax - MCUImage.maxBoostDB) > 1e-9
            || !dynamicShape.isStock
    }

    /// Frequency range of the dynamic boost in Hz at the assumed sample rate.
    var dynamicFrequencyRange: ClosedRange<Double> {
        let r = limits.dynamicFrequency(dynamicKind)
        return (r.lowerBound * sampleRate / 96000)...(r.upperBound * sampleRate / 96000)
    }

    func setDynamicKind(_ k: MCUImage.BoostShape.Kind) {
        dynamicKind = k
        dynamicFrequency = min(max(dynamicFrequency, dynamicFrequencyRange.lowerBound), dynamicFrequencyRange.upperBound)
        dynamicQ = k == .shelf ? 1 / 2.0.squareRoot() : 0.7
    }

    func resetDynamicShape() {
        dynamicKind = .shelf
        dynamicFrequency = 50 * sampleRate / 96000
        dynamicQ = 1 / 2.0.squareRoot()
    }

    /// dB the fixed (DSP) boost will be reduced by in the export.
    var fixedBoostReduction: Double {
        guard dsp != nil, levelsEnabled else { return 0 }
        return max(0, stockBassBoostDB - bassBoostDB)
    }

    /// Problem with the dynamic-bass settings, if any.
    var dynamicBassIssue: String? {
        guard dynamicBassEnabled, dynamicBassChanged else { return nil }
        if abs(dynamicMax - MCUImage.maxBoostDB) > 1e-9 || !dynamicShape.isStock, mcu?.image.supportsDynamicRange == false {
            return "Changing the dynamic boost range or shape is only supported for MCUTFV02/03."
        }
        let hz = dynamicShape.frequencyNormalised * 96000
        if !limits.dynamicFrequency(dynamicKind).contains(hz.rounded()) {
            return "Dynamic boost frequency is out of range."
        }
        if !limits.dynamicQ(dynamicKind).contains(dynamicQ) { return "Dynamic boost Q is out of range." }
        if dynamicMax > limits.dynamicMax.upperBound { return "Dynamic range is above the limit (switch on Expert mode for more)." }
        if dynamicMax > MCUImage.maxBoostDB + 1e-9 && dynamicMax - MCUImage.maxBoostDB > fixedBoostReduction + 1e-9
            && !acceptWooferRisk {
            return String(format: "A dynamic range of %.1f dB adds bass at low volume: reduce the fixed boost by %.1f dB, or confirm the woofer risk.",
                          dynamicMax, dynamicMax - MCUImage.maxBoostDB)
        }
        return nil
    }

    /// Dynamic boost only, matched to the stock low-volume total (stock shelf + fixed boost):
    /// a single low shelf, 25.5 dB at 66 Hz, Q 0.75 (within 1 dB from 25 Hz up), fixed boost 0.
    /// At low volume it sounds like stock; as the boost rolls off with volume it goes all the way to 0.
    func matchStockDynamicOnly() {
        levelsEnabled = true
        dynamicBassEnabled = true
        bassBoostDB = 0
        dynamicKind = .shelf
        dynamicFrequency = 66 * sampleRate / 96000
        dynamicQ = 0.75
        dynamicMax = 25.5
        maxBoost = dynamicMax
    }

    /// "More dynamic, less fixed": fixed boost to 0, dynamic range up by the same amount.
    func moreDynamicLessFixed() {
        levelsEnabled = true
        dynamicBassEnabled = true
        bassBoostDB = 0
        dynamicMax = min(limits.dynamicMax.upperBound, MCUImage.maxBoostDB + stockBassBoostDB)
    }

    // MARK: export

    var mcuChanged: Bool { (dynamicBassEnabled && dynamicBassChanged) || toneChanged }

    var pendingWrites: [String] {
        var list: [String] = []
        if dspChanged { list += allDSPs.map(\.url.lastPathComponent) }
        if mcuChanged { list += allMCUs.map(\.url.lastPathComponent) }
        return list
    }

    /// The edit set for one DSP image. The primary (newest) image gets exactly `dspEdits`;
    /// older versions get the same crossover/level/Q changes (the always-on high-pass is set to
    /// the same frequency in Hz), but EQ edits only where they were made, because the EQ filters differ.
    func edits(for img: DSPImage, isPrimary: Bool) -> DSPImage.Edits {
        var e = dspEdits
        guard !isPrimary else { return e }
        if abs(e.scales.alwaysHighPass - 1) > 1e-9 {
            let stock = img.reference(.alwaysHighPass, fs: sampleRate)
            if stock > 0 { e.scales.alwaysHighPass = alwaysHighPassHz / stock }
        }
        e.eq = [:]
        return e
    }

    /// Writes only the patched files (plus a summary) into `folder`.
    func export(to folder: URL) {
        run { try self.performExport(to: folder, usbStick: false) }
    }

    /// Writes the complete update package to `folder` (e.g. a USB stick): every original
    /// .bin file, with the patched ones replaced, plus a summary.
    func prepareUSB(at folder: URL) {
        run { try self.performExport(to: folder, usbStick: true) }
    }

    /// Files in `folder` that the USB stick builder would overwrite.
    func usbConflicts(in folder: URL) -> [String] {
        let names = Set(packageFiles.map(\.lastPathComponent) + ["XoverLab-changes.txt"])
        let existing = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return existing.filter { names.contains($0) }.sorted()
    }

    private func run(_ body: () throws -> ExportResult) {
        exportError = nil
        lastExport = nil
        do { lastExport = try body() } catch { exportError = error.localizedDescription }
    }

    private func performExport(to folder: URL, usbStick: Bool) throws -> ExportResult {
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }

        let target = folder.standardizedFileURL
        func canonical(_ u: URL) -> String { u.standardizedFileURL.resolvingSymlinksInPath().path }
        let sourceFolders = Set((packageFiles + allDSPs.map(\.url) + allMCUs.map(\.url))
            .map { canonical($0.deletingLastPathComponent()) })
        if sourceFolders.contains(canonical(target)) {
            throw ExportError.sameFolder
        }

        var patched: [String: [UInt8]] = [:]
        var notes: [String] = []
        if dspChanged, let primary = dsp {
            if let issue = dspIssue { throw ExportError.invalid(issue) }
          for d in allDSPs {
            let isPrimary = d.url == primary.url
            let e = edits(for: d.image, isPrimary: isPrimary)
            if let issue = d.image.issue(for: e, acceptTweeterRisk: acceptTweeterRisk, acceptWooferRisk: acceptWooferRisk,
                                         limits: limits) {
                throw ExportError.invalid("\(d.url.lastPathComponent): \(issue.errorDescription ?? "invalid settings")")
            }
            let (bytes, changes) = try d.image.patched(e, acceptTweeterRisk: acceptTweeterRisk,
                                                       acceptWooferRisk: acceptWooferRisk, limits: limits)
            patched[d.url.lastPathComponent] = bytes
            notes.append("\(d.url.lastPathComponent) (frequencies at \(Int(sampleRate)) Hz assumed)"
                         + (isPrimary || dspEdits.eq.isEmpty ? ":" : ", EQ edits not applied (different EQ filters in this version):"))
            for c in changes {
                notes.append(String(format: "  %@ 0x%04x: %.1f Hz Q %.3f %+.2f dB%@ -> %.1f Hz Q %.3f %+.2f dB%@",
                                    c.group.rawValue, c.offset,
                                    c.old.frequency(fs: sampleRate), c.old.q, c.old.gainDB, c.old.isInverted ? " inverted" : "",
                                    c.new.frequency(fs: sampleRate), c.new.q, c.new.gainDB, c.new.isInverted ? " inverted" : ""))
            }
          }
        }
        if mcuChanged, mcu != nil {
            if let issue = toneIssue { throw ExportError.invalid(issue) }
            let dyn = dynamicBassEnabled && dynamicBassChanged
            if dyn, let issue = dynamicBassIssue { throw ExportError.invalid(issue) }
            if dyn && dynamicMax > MCUImage.maxBoostDB + 1e-9 && !acceptWooferRisk && patched[dsp?.url.lastPathComponent ?? ""] == nil {
                throw ExportError.invalid("A dynamic range above 20 dB must be exported together with the DSP file that reduces the fixed boost (or confirm the woofer risk).")
            }
          for m in allMCUs {
            if dyn && (abs(dynamicMax - MCUImage.maxBoostDB) > 1e-9 || !dynamicShape.isStock) && !m.image.supportsDynamicRange {
                throw ExportError.invalid("\(m.url.lastPathComponent): changing the dynamic boost range or shape is only supported for MCUTFV02/03.")
            }
            let (bytes, table) = try m.image.patched(knee: dyn ? knee : MCUImage.stockKnee,
                                                     rate: dyn ? rate : MCUImage.stockRate,
                                                     maxBoost: dyn ? maxBoostCap : nil,
                                                     dynamicMax: dyn ? dynamicMax : MCUImage.maxBoostDB,
                                                     shape: dyn ? dynamicShape : .stock, limits: limits,
                                                     toneBands: toneBands)
            patched[m.url.lastPathComponent] = bytes
            if dyn {
                notes.append(String(format: "%@: dynamic bass knee %d, rate %.2f dB/step, max boost %.1f dB, range 0-%.1f dB (%@ %.0f Hz, Q %.2f)",
                                    m.url.lastPathComponent, knee, rate, maxBoost, dynamicMax,
                                    dynamicKind.rawValue, dynamicFrequency, dynamicQ))
            }
            for (i, b) in extraBands.enumerated() where b.enabled {
                notes.append(String(format: "%@: extra band %d (replaces %@ control): %.0f Hz %+.1f dB Q %.2f, %@",
                                    m.url.lastPathComponent, i + 1, ["bass", "mid", "treble"][i], b.frequency, b.gainDB, b.q,
                                    extraBandsAllPositions ? "all positions" : "at position 0"))
            }
            notes.append("  dynamic shelf boost per volume step (dB): "
                         + table.map { String(format: "%.1f", MCUImage.boostDB($0, dynamicMax: dynamicMax)) }.joined(separator: " "))
          }
        }
        guard !patched.isEmpty else { throw ExportError.nothingToDo }

        var written: [URL] = []
        var copied: [String] = []
        for (name, bytes) in patched.sorted(by: { $0.key < $1.key }) {
            let url = target.appendingPathComponent(name)
            try Data(bytes).write(to: url, options: .atomic)
            written.append(url)
        }
        if usbStick {
            for src in packageFiles where patched[src.lastPathComponent] == nil {
                let dst = target.appendingPathComponent(src.lastPathComponent)
                let data = try Data(contentsOf: src)
                try data.write(to: dst, options: .atomic)
                written.append(dst)
                copied.append(src.lastPathComponent)
            }
        }
        let summary = """
        XoverLab - patched firmware
        \(Date().formatted())

        UNOFFICIAL. Flashing modified firmware can brick the speaker or damage drivers.
        Keep the original files to roll back. Files keep their original names.
        After updating, unplug the speaker for 30 seconds so the DSP reloads.

        Patched:
        \(notes.joined(separator: "\n"))
        \(usbStick ? "\nCopied unchanged from the original package:\n  " + copied.joined(separator: "\n  ") : "")

        """
        let summaryURL = target.appendingPathComponent("XoverLab-changes.txt")
        try summary.write(to: summaryURL, atomically: true, encoding: .utf8)
        written.append(summaryURL)
        return ExportResult(folder: target, written: written, isUSBStick: usbStick)
    }

    // MARK: presets

    var currentPreset: Preset {
        Preset(sampleRate: sampleRate, subEnabled: subEnabled, subLowPassScale: subLowPassScale,
               mainHighPassScale: mainHighPassScale, subLinked: subLinked, applyInBothModes: applyInBothModes,
               crossoverEnabled: crossoverEnabled, lowPassScale: lowPassScale, highPassScale: highPassScale,
               linked: linked, levelsEnabled: levelsEnabled, subLevelDB: subLevelDB, subInverted: subInverted,
               tweeterLevelDB: tweeterLevelDB, bassBoostDB: bassBoostDB,
               eq: Dictionary(uniqueKeysWithValues: eqBands.map {
                   (String(format: "0x%04X", $0.offset), Preset.EQPresetBand(gainDB: $0.gainDB, frequency: $0.frequency, q: $0.q))
               }),
               dynamicBassEnabled: dynamicBassEnabled, knee: knee, rate: rate, maxBoost: maxBoost,
               dynamicMax: dynamicMax, subQ: subQ, mainHighPassQ: mainHighPassQ, alwaysHighPassQ: alwaysHighPassQ,
               subSlope12: subSlope12, alwaysHighPassCustomHz: alwaysHighPassCustomHz,
               dynamicKind: dynamicKind.rawValue, dynamicFrequency: dynamicFrequency, dynamicQ: dynamicQ,
               bassBoostFrequency: bassBoostFrequency, bassBoostQ: bassBoostQ, expertMode: expertMode,
               extraBands: extraBands, extraBandsAllPositions: extraBandsAllPositions)
    }

    func savePreset(to url: URL) {
        do {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(currentPreset).write(to: url, options: .atomic)
            presetMessage = "Saved preset \(url.lastPathComponent)."
        } catch {
            presetMessage = "Could not save preset: \(error.localizedDescription)"
        }
    }

    func loadPreset(from url: URL) {
        do {
            let p = try JSONDecoder().decode(Preset.self, from: Data(contentsOf: url))
            apply(p)
            presetMessage = "Loaded preset \(url.lastPathComponent)."
        } catch {
            presetMessage = "Could not load preset: \(error.localizedDescription)"
        }
    }

    func apply(_ p: Preset) {
        sampleRate = p.sampleRate
        subEnabled = p.subEnabled
        subLinked = false
        subLowPassScale = p.subLowPassScale
        mainHighPassScale = p.mainHighPassScale
        subLinked = p.subLinked
        applyInBothModes = p.applyInBothModes
        crossoverEnabled = p.crossoverEnabled
        linked = false
        lowPassScale = p.lowPassScale
        highPassScale = p.highPassScale
        linked = p.linked
        levelsEnabled = p.levelsEnabled
        subLevelDB = p.subLevelDB
        subInverted = p.subInverted
        tweeterLevelDB = p.tweeterLevelDB
        expertMode = p.expertMode ?? false
        if let eb = p.extraBands {
            for (i, b) in eb.prefix(3).enumerated() { extraBands[i] = b }
        }
        extraBandsAllPositions = p.extraBandsAllPositions ?? true
        if let b = p.bassBoostDB { bassBoostDB = min(b, limits.bassBoost.upperBound) }
        bassBoostFrequency = p.bassBoostFrequency ?? stockBassBoostFrequency
        bassBoostQ = p.bassBoostQ ?? stockBassBoostQ
        dynamicKind = p.dynamicKind.flatMap { MCUImage.BoostShape.Kind(rawValue: $0) } ?? .shelf
        dynamicFrequency = p.dynamicFrequency ?? 50 * sampleRate / 96000
        dynamicQ = p.dynamicQ ?? 1 / 2.0.squareRoot()
        for i in eqBands.indices {
            if let b = p.eq[String(format: "0x%04X", eqBands[i].offset)] {
                eqBands[i].gainDB = b.gainDB
                eqBands[i].frequency = b.frequency
                eqBands[i].q = b.q
            }
        }
        dynamicBassEnabled = p.dynamicBassEnabled
        knee = p.knee
        rate = p.rate
        dynamicMax = p.dynamicMax ?? MCUImage.maxBoostDB
        maxBoost = p.maxBoost
        subQ = p.subQ ?? stockSubQ
        mainHighPassQ = p.mainHighPassQ ?? stockMainHighPassQ
        alwaysHighPassQ = p.alwaysHighPassQ ?? stockAlwaysHighPassQ
        subSlope12 = p.subSlope12 ?? false
        alwaysHighPassCustomHz = p.alwaysHighPassCustomHz ?? stockAlwaysHz
    }

    /// Everything back to stock (keeps the loaded firmware).
    func resetAll() {
        resetSub()
        resetCrossover()
        resetLevels()
        applyInBothModes = false
        knee = MCUImage.stockKnee
        rate = MCUImage.stockRate
        dynamicMax = MCUImage.maxBoostDB
        maxBoost = MCUImage.maxBoostDB
        resetDynamicShape()
        for i in extraBands.indices { extraBands[i].enabled = false }
    }
}

enum ExportError: LocalizedError {
    case sameFolder, nothingToDo, invalid(String)

    var errorDescription: String? {
        switch self {
        case .sameFolder:
            return "Choose a different folder than the one with the original firmware, so the originals are never overwritten."
        case .nothingToDo:
            return "Nothing to export: no changes are enabled."
        case .invalid(let s):
            return s
        }
    }
}
