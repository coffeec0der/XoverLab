import Foundation

/// Recognising already-patched files: restore the factory state (so "stock" always means the
/// real factory tuning and nothing is patched twice) and read back what was changed.
public enum Factory {

    // MARK: DSP

    public struct RestoredDSP: Sendable {
        /// The factory image (exactly the original file for known versions).
        public let image: DSPImage
        public let versionName: String
        /// The bytes as loaded (patched or not).
        public let loadedBytes: [UInt8]
        public var wasModified: Bool { loadedBytes != image.bytes }
    }

    /// Restore a DSPTFV02/03 image to its factory state. Returns nil for unknown files
    /// (those are used as they are). `nameHint` (the file name) picks v02/v03, which share
    /// everything except the adjustable filters.
    public static func restoreDSP(bytes: [UInt8], nameHint: String? = nil) -> RestoredDSP? {
        let candidates = FactoryReference.dsp.filter { ref in
            guard ref.size == bytes.count else { return false }
            var m = bytes
            for o in FactoryReference.dspSlotOffsets { m.replaceSubrange(o..<(o + 20), with: [UInt8](repeating: 0, count: 20)) }
            m.replaceSubrange(ref.checksumOffset..<(ref.checksumOffset + 4), with: [0, 0, 0, 0])
            return SHA256.hex(m) == ref.fixedPartHash
        }
        guard !candidates.isEmpty else { return nil }
        let hint = nameHint?.uppercased() ?? ""
        let byName = candidates.first { hint.hasPrefix($0.name) }
        let ref = byName ?? candidates.max { exactSlotMatches(bytes, $0) < exactSlotMatches(bytes, $1) }!

        var out = bytes
        for o in FactoryReference.dspSlotOffsets {
            let words = ref.slots[o]!
            let enc = words.flatMap { w -> [UInt8] in
                let u = UInt32(bitPattern: w)
                return [UInt8(u >> 24 & 0xFF), UInt8(u >> 16 & 0xFF), UInt8(u >> 8 & 0xFF), UInt8(u & 0xFF)]
            }
            out.replaceSubrange(o..<(o + 20), with: enc)
        }
        let cs = ref.checksumOffset
        let sum = DSPImage.wordSum(out, end: cs - 4)
        out.replaceSubrange(cs..<(cs + 4), with: [UInt8(sum >> 24 & 0xFF), UInt8(sum >> 16 & 0xFF), UInt8(sum >> 8 & 0xFF), UInt8(sum & 0xFF)])
        guard let img = try? DSPImage(bytes: out) else { return nil }
        return RestoredDSP(image: img, versionName: ref.name, loadedBytes: bytes)
    }

    private static func exactSlotMatches(_ bytes: [UInt8], _ ref: FactoryReference.DSP) -> Int {
        FactoryReference.dspSlotOffsets.filter { o in
            (0..<5).map { Q824.rawInt(bytes[(o + 4 * $0)..<(o + 4 * $0 + 4)]) } == ref.slots[o]!
        }.count
    }

    /// Settings found in a patched DSP image, relative to its factory image.
    public struct DetectedDSP: Equatable, Sendable {
        public var subLowPassScale = 1.0
        public var mainHighPassScale = 1.0
        public var alwaysHighPassScale = 1.0
        public var wooferLowPassScale = 1.0
        public var tweeterHighPassScale = 1.0
        public var subQ: Double?
        public var mainHighPassQ: Double?
        public var alwaysHighPassQ: Double?
        public var subSlope12 = false
        public var subLevelDB = 0.0
        public var subInverted = false
        public var tweeterLevelDB = 0.0
        public var bassBoostDB: Double?
        public var bassBoostW0: Double?
        public var bassBoostQ: Double?
        /// EQ slots whose filter differs from factory: offset -> new filter.
        public var eq: [Int: Biquad] = [:]
        /// Human-readable list of what differs.
        public var summary: [String] = []
    }

    /// Compare a loaded (patched) image with its factory image, section by section.
    public static func detect(loaded bytes: [UInt8], factory: DSPImage, fs: Double) -> DetectedDSP {
        var d = DetectedDSP()
        func slot(_ off: Int) -> [Double] { DSPImage.slot(bytes, off) }
        func same(_ off: Int) -> Bool { bytes[off..<(off + 20)] == factory.bytes[off..<(off + 20)] }
        func hz(_ b: Biquad) -> String { String(format: "%.0f Hz", b.frequency(fs: fs)) }

        // sub-out low-pass (1 or 2 sections; the 2nd may be a pass-through = 12 dB/oct)
        if let first = factory.subLowPass.first, !same(first.offset), let f = Biquad.decode(stored: slot(first.offset)) {
            d.subLowPassScale = f.w0 / first.filter.w0
            if abs(f.q - first.filter.q) > 1e-3 { d.subQ = f.q }
            d.subLevelDB = f.gainDB - first.filter.gainDB
            d.subInverted = (f.gain < 0) != (first.filter.gain < 0)
            d.summary.append("Sub-out low-pass: \(hz(first.filter)) → \(hz(f))"
                             + String(format: ", Q %.2f", f.q)
                             + (abs(d.subLevelDB) > 0.05 ? String(format: ", level %+.1f dB", d.subLevelDB) : "")
                             + (d.subInverted ? ", inverted" : ""))
        }
        if factory.subLowPass.count == 2, !same(factory.subLowPass[1].offset) {
            let s = slot(factory.subLowPass[1].offset)
            if s == [0, 0, 1, 0, 0] {
                d.subSlope12 = true
                d.summary.append("Sub-out slope: 12 dB/oct")
            }
        }
        if let m = factory.mainHighPass.first, !same(m.offset), let f = Biquad.decode(stored: slot(m.offset)) {
            d.mainHighPassScale = f.w0 / m.filter.w0
            if abs(f.q - m.filter.q) > 1e-3 { d.mainHighPassQ = f.q }
            d.summary.append("Speaker high-pass: \(hz(m.filter)) → \(hz(f)), Q \(String(format: "%.2f", f.q))")
        }
        if let a = factory.alwaysHighPass.first, !same(a.offset), let f = Biquad.decode(stored: slot(a.offset)) {
            d.alwaysHighPassScale = f.w0 / a.filter.w0
            if abs(f.q - a.filter.q) > 1e-3 { d.alwaysHighPassQ = f.q }
            d.summary.append("Woofer protection: \(hz(a.filter)) → \(hz(f)), Q \(String(format: "%.2f", f.q))")
        }
        // woofer/tweeter crossover: ratio of the main (highest) corner
        func groupScale(_ secs: [DSPImage.Section]) -> Double? {
            guard secs.contains(where: { !same($0.offset) }) else { return nil }
            let new = secs.compactMap { Biquad.decode(stored: slot($0.offset))?.w0 }.max() ?? 0
            let old = secs.map(\.filter.w0).max() ?? 1
            return new > 0 ? new / old : nil
        }
        if let k = groupScale(factory.lowPass), abs(k - 1) > 1e-4 {
            d.wooferLowPassScale = k
            d.summary.append(String(format: "Woofer low-pass ×%.2f", k))
        }
        if let k = groupScale(factory.highPass), abs(k - 1) > 1e-4 {
            d.tweeterHighPassScale = k
            d.summary.append(String(format: "Tweeter high-pass ×%.2f", k))
        }
        if let t = factory.tweeterLevelSection, !same(t.offset), let f = Biquad.decode(stored: slot(t.offset)) {
            let lv = f.gainDB - t.filter.gainDB
            if abs(lv) > 0.05 {
                d.tweeterLevelDB = lv
                d.summary.append(String(format: "Tweeter level %+.1f dB", lv))
            }
        }
        if let b = factory.bassBoost, !same(b.offset), let f = Biquad.decodePeaking(stored: slot(b.offset)) {
            d.bassBoostDB = f.gainDB
            if abs(f.w0 - b.filter.w0) > 1e-7 { d.bassBoostW0 = f.w0 }
            if abs(f.q - b.filter.q) > 1e-3 { d.bassBoostQ = f.q }
            d.summary.append(String(format: "Fixed bass boost: %+.1f dB at %.0f Hz, Q %.2f", f.gainDB, f.frequency(fs: fs), f.q))
        }
        for s in factory.eqSections where !same(s.offset) {
            if let f = Biquad.decodePeaking(stored: slot(s.offset)) {
                d.eq[s.offset] = f
                d.summary.append(String(format: "EQ 0x%04X: %.0f Hz %+.1f dB Q %.1f → %.0f Hz %+.1f dB Q %.1f",
                                        s.offset, s.filter.frequency(fs: fs), s.filter.gainDB, s.filter.q,
                                        f.frequency(fs: fs), f.gainDB, f.q))
            }
        }
        return d
    }

    // MARK: MCU

    public struct RestoredMCU: Sendable {
        public let image: MCUImage
        public let versionName: String
        public let loadedTable: [UInt8]
        public let loadedBoostTable: [UInt8]
        public let loadedBassTone: [UInt8]
        public let loadedMidTone: [UInt8]
        public let loadedTrebleTone: [UInt8]
        public var wasModified: Bool {
            loadedTable != MCUImage.stockTable || loadedBoostTable != ((try? MCUImage.boostTableBytes(maxDB: 20)) ?? [])
                || loadedBassTone != ((try? MCUImage.bassToneTableBytes()) ?? [])
                || loadedMidTone != ((try? MCUImage.midToneTableBytes()) ?? [])
                || loadedTrebleTone != ((try? MCUImage.trebleToneTableBytes()) ?? [])
        }
    }

    /// Restore an MCUTFV02/03 file to its factory state. Returns nil for unknown files.
    public static func restoreMCU(bytes: [UInt8]) -> RestoredMCU? {
        for ref in FactoryReference.mcu where ref.size == bytes.count {
            let t = ref.tableOffset, b = ref.boostTableOffset
            let bt = ref.bassToneOffset, mt = ref.midToneOffset, tt = ref.trebleToneOffset
            let bassLen = 20 * MCUImage.bassToneSteps, midLen = 20 * MCUImage.midToneSteps, trebleLen = 20 * MCUImage.trebleToneSteps
            guard b + 820 <= bytes.count, tt + trebleLen <= bytes.count, mt + midLen <= bytes.count else { continue }
            var m = bytes
            for (o, n) in [(t, MCUImage.steps), (b, 820), (bt, bassLen), (mt, midLen), (tt, trebleLen)] {
                m.replaceSubrange(o..<(o + n), with: [UInt8](repeating: 0, count: n))
            }
            guard SHA256.hex(m) == ref.fixedPartHash else { continue }
            guard let shelf = try? MCUImage.boostTableBytes(maxDB: 20), let bass = try? MCUImage.bassToneTableBytes(),
                  let mid = try? MCUImage.midToneTableBytes(), let treble = try? MCUImage.trebleToneTableBytes() else { return nil }
            var out = bytes
            out.replaceSubrange(t..<(t + MCUImage.steps), with: MCUImage.stockTable)
            out.replaceSubrange(b..<(b + 820), with: shelf)
            out.replaceSubrange(bt..<(bt + bassLen), with: bass)
            out.replaceSubrange(mt..<(mt + midLen), with: mid)
            out.replaceSubrange(tt..<(tt + trebleLen), with: treble)
            guard let img = try? MCUImage(bytes: out) else { return nil }
            return RestoredMCU(image: img, versionName: ref.name,
                               loadedTable: Array(bytes[t..<(t + MCUImage.steps)]),
                               loadedBoostTable: Array(bytes[b..<(b + 820)]),
                               loadedBassTone: Array(bytes[bt..<(bt + bassLen)]),
                               loadedMidTone: Array(bytes[mt..<(mt + midLen)]),
                               loadedTrebleTone: Array(bytes[tt..<(tt + trebleLen)]))
        }
        return nil
    }

    /// Dynamic-bass settings found in a patched MCU file.
    public struct DetectedDynamic: Equatable, Sendable {
        public var shape = MCUImage.BoostShape.stock
        public var dynamicMax = MCUImage.maxBoostDB
        public var knee = MCUImage.stockKnee
        public var rate = MCUImage.stockRate
        public var maxBoost: Double?
        /// False when the table could not be reproduced exactly with knee/rate/max (shown as custom).
        public var curveMatched = true
        /// Extra correction bands found in the tone-control tables.
        public var toneBands = MCUImage.ToneBands()
        public var summary: [String] = []
    }

    public static func detectDynamic(_ r: RestoredMCU, limits: Limits = .expert) -> DetectedDynamic {
        var d = DetectedDynamic()
        // boost filter shape: unchanged table = stock; otherwise decode the strongest entry
        let stockBoost = (try? MCUImage.boostTableBytes(maxDB: MCUImage.maxBoostDB)) ?? []
        let boostIsStock = r.loadedBoostTable == stockBoost
        let top = Array(r.loadedBoostTable[(40 * 20)..<(41 * 20)])
        let s = (0..<5).map { Q824.decode(top[(4 * $0)..<(4 * $0 + 4)]) }
        if boostIsStock {
            // keep the defaults (stock shape, 20 dB)
        } else if let p = Biquad.decodePeaking(stored: s), p.gainDB > 0.05 {
            d.shape = MCUImage.BoostShape(kind: .peak, frequencyNormalised: p.w0 / (2 * .pi), q: p.q)
            d.dynamicMax = p.gainDB
        } else if let sh = Biquad.decodeLowShelf(stored: s), sh.gainDB > 0.05 {
            d.shape = MCUImage.BoostShape(kind: .shelf, frequencyNormalised: sh.w0 / (2 * .pi), q: sh.q)
            d.dynamicMax = sh.gainDB
        }
        // snap to the grid the app uses (0.5 dB, 1 Hz, 0.01 Q) when that reproduces the table exactly
        let snapped = MCUImage.BoostShape(kind: d.shape.kind,
                                          frequencyNormalised: (d.shape.frequencyNormalised * 96000).rounded() / 96000,
                                          q: (d.shape.q * 100).rounded() / 100)
        let snappedMax = (d.dynamicMax * 2).rounded() / 2
        if !boostIsStock, let bytes = try? MCUImage.boostTableBytes(maxDB: snappedMax, shape: snapped), bytes == r.loadedBoostTable {
            d.shape = snapped
            d.dynamicMax = snappedMax
        }
        if !d.shape.isStock || abs(d.dynamicMax - MCUImage.maxBoostDB) > 1e-6 {
            d.summary.append(String(format: "Dynamic boost: %@ %.0f Hz, Q %.2f, range %.1f dB", d.shape.kind.rawValue,
                                    d.shape.frequencyNormalised * 96000, d.shape.q, d.dynamicMax))
        }
        // curve: find knee / rate / cap that reproduce the table
        if r.loadedTable != MCUImage.stockTable {
            let dbpi = d.dynamicMax / Double(MCUImage.maxIndex)
            let maxIdx = Int(r.loadedTable.max() ?? 0)
            let cap: Double? = maxIdx < MCUImage.maxIndex ? Double(maxIdx) * dbpi : nil
            var found = false
            search: for knee in 0..<(MCUImage.steps - 1) {
                var rate = limits.rate.lowerBound
                while rate <= limits.rate.upperBound + 1e-9 {
                    if let c = try? MCUImage.curve(knee: knee, rate: rate, maxBoost: cap, dBPerIndex: dbpi, limits: limits),
                       c == r.loadedTable {
                        d.knee = knee; d.rate = rate; d.maxBoost = cap; found = true
                        break search
                    }
                    rate += 0.125
                }
            }
            d.curveMatched = found
            d.summary.append(found
                ? String(format: "Dynamic curve: knee %d, %.2f dB/step%@", d.knee, d.rate,
                         cap.map { String(format: ", max %.1f dB", $0) } ?? "")
                : "Dynamic curve: custom table (not reproducible with knee/rate/max; shown approximately)")
            if !found, let c = cap { d.maxBoost = c }
        }
        // extra correction bands in the tone tables
        func band(_ loaded: [UInt8], _ stock: [UInt8]?, zero: Int, label: String) -> (Biquad, Bool)? {
            guard let stock, loaded != stock else { return nil }
            let entry = Array(loaded[(20 * zero)..<(20 * zero + 20)])
            let s = (0..<5).map { Q824.decode(entry[(4 * $0)..<(4 * $0 + 4)]) }
            guard let p = Biquad.decodePeaking(stored: s) else { return nil }
            let steps = loaded.count / 20
            let all = (0..<steps).allSatisfy { Array(loaded[(20 * $0)..<(20 * $0 + 20)]) == entry }
            d.summary.append(String(format: "%@: %.0f Hz %+.1f dB Q %.2f (%@)", label, p.frequency(fs: 96000), p.gainDB, p.q,
                                    all ? "all positions" : "at position 0"))
            return (p, all)
        }
        let b1 = band(r.loadedBassTone, try? MCUImage.bassToneTableBytes(), zero: MCUImage.bassToneZero, label: "Extra band 1 (bass control)")
        let b2 = band(r.loadedMidTone, try? MCUImage.midToneTableBytes(), zero: MCUImage.midToneZero, label: "Extra band 2 (mid control)")
        let b3 = band(r.loadedTrebleTone, try? MCUImage.trebleToneTableBytes(), zero: MCUImage.trebleToneZero, label: "Extra band 3 (treble control)")
        d.toneBands = MCUImage.ToneBands(band1: b1?.0, band2: b2?.0, band3: b3?.0,
                                         allPositions: (b1?.1 ?? false) || (b2?.1 ?? false) || (b3?.1 ?? false))
        return d
    }
}

extension Biquad {
    /// Classify a stored slot as an RBJ low shelf. Returns nil when it is not one (or flat).
    public static func decodeLowShelf(stored s: [Double]) -> Biquad? {
        guard s.count == 5 else { return nil }
        let (B2, B1, B0, A2, A1) = (s[0], s[1], s[2], s[3], s[4])
        let den = 1 - A1 - A2
        guard den > 0 else { return nil }
        let G = (B0 + B1 + B2) / den          // DC gain = A²
        guard G > 0 else { return nil }
        let A = G.squareRoot()
        guard abs(A - 1) > 1e-6 else { return nil }
        let k = 1 - A2
        let c = (A1 * (A + 1) / k - (A - 1)) / ((A + 1) - A1 * (A - 1) / k)
        guard c > -1, c < 1 else { return nil }
        let P = (A + 1) + (A - 1) * c
        let R = P * (1 + A2) / (1 - A2)
        let alpha = R / (2 * A.squareRoot())
        guard alpha > 0 else { return nil }
        let w0 = acos(c)
        return Biquad(kind: .lowShelf, w0: w0, q: sin(w0) / (2 * alpha), gain: G)
    }
}
