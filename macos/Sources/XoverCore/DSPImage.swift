import Foundation

/// A Klipsch The Fives DSP image (DSPTFV02/03.bin, ADAU145x self-boot, 8.24).
///
/// Editable parts:
///  - sub-out crossover: sub low-pass (2 sections) + speaker high-passes (Dynamic-Bass path and always-on)
///  - woofer/tweeter crossover: woofer low-pass (2 sections) + tweeter high-pass (2 sections)
///  - levels: sub-out level/polarity, tweeter level
///  - Klipsch's tonal EQ (peaking filters) and the fixed bass boost of the Dynamic-Bass block
public struct DSPImage: Sendable {
    /// Most likely real DSP rate (sub crossover is then the standard 80 Hz).
    public static let assumedSampleRate = 96000.0

    public struct Section: Equatable, Sendable {
        public let offset: Int
        public let filter: Biquad
    }

    public enum Group: String, CaseIterable, Sendable {
        case subLowPass = "Sub-out low-pass"
        case mainHighPass = "Speaker high-pass (sub connected / Dynamic Bass)"
        case alwaysHighPass = "Woofer protection high-pass (always on)"
        case wooferLowPass = "Woofer low-pass"
        case tweeterHighPass = "Tweeter high-pass"
        case bassBoost = "Fixed bass boost (Dynamic Bass)"
        case eq = "Factory tonal EQ"

        /// Expected number of sections; nil = any number.
        public var expectedCount: Int? {
            switch self {
            case .mainHighPass, .alwaysHighPass, .bassBoost: return 1
            case .eq: return nil
            default: return 2
            }
        }

        public static let crossoverGroups: [Group] = [.subLowPass, .mainHighPass, .alwaysHighPass, .wooferLowPass, .tweeterHighPass]
    }

    /// Frequency scale factor per crossover group (1 = unchanged).
    public struct Scales: Equatable, Sendable {
        public var subLowPass = 1.0
        public var mainHighPass = 1.0
        /// Unlike the others this one may exceed 2 (stock 50 Hz -> up to 160 Hz).
        public var alwaysHighPass = 1.0
        public var wooferLowPass = 1.0
        public var tweeterHighPass = 1.0

        public init(subLowPass: Double = 1, mainHighPass: Double = 1, alwaysHighPass: Double = 1,
                    wooferLowPass: Double = 1, tweeterHighPass: Double = 1) {
            self.subLowPass = subLowPass; self.mainHighPass = mainHighPass; self.alwaysHighPass = alwaysHighPass
            self.wooferLowPass = wooferLowPass; self.tweeterHighPass = tweeterHighPass
        }

        public subscript(group: Group) -> Double {
            switch group {
            case .subLowPass: return subLowPass
            case .mainHighPass: return mainHighPass
            case .alwaysHighPass: return alwaysHighPass
            case .wooferLowPass: return wooferLowPass
            case .tweeterHighPass: return tweeterHighPass
            case .bassBoost, .eq: return 1
            }
        }

        public var changedGroups: [Group] { Group.crossoverGroups.filter { abs(self[$0] - 1) > 1e-9 } }
    }

    /// Change to one of Klipsch's EQ filters. nil keeps the current value.
    public struct EQEdit: Equatable, Sendable {
        public var gainDB: Double
        public var w0: Double?
        public var q: Double?
        public init(gainDB: Double, w0: Double? = nil, q: Double? = nil) { self.gainDB = gainDB; self.w0 = w0; self.q = q }
    }

    /// Everything that can be changed in one patch.
    public struct Edits: Equatable, Sendable {
        public var scales = Scales()
        public var subLevelDB = 0.0
        public var subInverted = false
        public var tweeterLevelDB = 0.0
        /// New fixed bass boost in dB (0...12; above stock needs consent); nil = unchanged.
        public var bassBoostDB: Double?
        /// New centre frequency (normalised w0) and Q of the fixed boost; nil = unchanged.
        public var bassBoostW0: Double?
        public var bassBoostQ: Double?
        /// EQ edits keyed by section offset.
        public var eq: [Int: EQEdit] = [:]
        /// Set every Klipsch EQ filter to 0 dB (explicit `eq` edits take precedence).
        public var eqFlat = false
        /// Q of the sub-out low-pass sections (nil = unchanged).
        public var subQ: Double?
        /// Sub-out slope 12 dB/oct: the second sub low-pass section becomes a pass-through.
        public var subSlope12 = false
        /// Q of the speaker high-pass (sub connected / Dynamic Bass) and of the always-on one.
        public var mainHighPassQ: Double?
        public var alwaysHighPassQ: Double?

        public init(scales: Scales = Scales(), subLevelDB: Double = 0, subInverted: Bool = false,
                    tweeterLevelDB: Double = 0, bassBoostDB: Double? = nil, eq: [Int: EQEdit] = [:], eqFlat: Bool = false,
                    subQ: Double? = nil, subSlope12: Bool = false, mainHighPassQ: Double? = nil, alwaysHighPassQ: Double? = nil) {
            self.scales = scales; self.subLevelDB = subLevelDB; self.subInverted = subInverted
            self.tweeterLevelDB = tweeterLevelDB; self.bassBoostDB = bassBoostDB; self.eq = eq; self.eqFlat = eqFlat
            self.subQ = subQ; self.subSlope12 = subSlope12; self.mainHighPassQ = mainHighPassQ; self.alwaysHighPassQ = alwaysHighPassQ
        }

        // Standard-mode ranges (see `Limits` for expert mode).
        public static var subQRange: ClosedRange<Double> { Limits.standard.subQ }
        public static var bassBoostRange: ClosedRange<Double> { Limits.standard.bassBoost }
        public static var bassBoostQRange: ClosedRange<Double> { Limits.standard.bassBoostQ }
        /// Fixed boost frequency range in Hz at 96 kHz.
        public static var bassBoostFrequencyRange: ClosedRange<Double> { Limits.standard.bassBoostFrequency }
        public static var highPassQRange: ClosedRange<Double> { Limits.standard.highPassQ }
        /// Speaker high-pass Q above this adds a bump (more woofer excursion): needs consent.
        public static let highPassQSafeMax = 0.75

        public static var subLevelRange: ClosedRange<Double> { Limits.standard.subLevel }
        public static var tweeterLevelRange: ClosedRange<Double> { Limits.standard.tweeterLevel }
        public static var eqGainRange: ClosedRange<Double> { Limits.standard.eqGain }
        public static var eqQRange: ClosedRange<Double> { Limits.standard.eqQ }
    }

    public struct Change: Equatable, Sendable {
        public let group: Group
        public let offset: Int
        public let old: Biquad
        public let new: Biquad
    }

    public static let selfTestToleranceLSB = 3

    public let bytes: [UInt8]
    public let checksumOffset: Int
    public let sections: [Group: [Section]]

    public var subLowPass: [Section] { sections[.subLowPass] ?? [] }
    public var mainHighPass: [Section] { sections[.mainHighPass] ?? [] }
    public var alwaysHighPass: [Section] { sections[.alwaysHighPass] ?? [] }
    public var lowPass: [Section] { sections[.wooferLowPass] ?? [] }
    public var highPass: [Section] { sections[.tweeterHighPass] ?? [] }
    public var bassBoost: Section? { sections[.bassBoost]?.first }
    public var eqSections: [Section] { sections[.eq] ?? [] }
    public var allSections: [Section] { Group.allCases.flatMap { sections[$0] ?? [] } }
    public var hasSubCrossover: Bool { !subLowPass.isEmpty }
    /// The tweeter high-pass section that carries the tweeter level (highest corner).
    public var tweeterLevelSection: Section? { highPass.max { $0.filter.w0 < $1.filter.w0 } }

    public init(bytes: [UInt8]) throws {
        guard bytes.first == 0xAA, bytes.count >= 0x1000 else { throw PatchError.notDSPImage }
        let cs = DSPImage.findChecksum(bytes)
        guard cs.count == 1 else { throw PatchError.checksumNotFound(count: cs.count) }
        self.bytes = bytes
        self.checksumOffset = cs[0]
        self.sections = DSPImage.findSections(bytes, limit: cs[0])
    }

    public init(contentsOf url: URL) throws {
        try self.init(bytes: [UInt8](try Data(contentsOf: url)))
    }

    public var checksum: UInt32 { DSPImage.word(bytes, checksumOffset) }

    // MARK: checksum

    static func word(_ d: [UInt8], _ i: Int) -> UInt32 {
        UInt32(d[i]) << 24 | UInt32(d[i + 1]) << 16 | UInt32(d[i + 2]) << 8 | UInt32(d[i + 3])
    }

    /// 32-bit sum of all big-endian words in [0, end).
    public static func wordSum(_ d: [UInt8], end: Int) -> UInt32 {
        var s: UInt32 = 0
        var i = 0
        while i + 4 <= end { s &+= word(d, i); i += 4 }
        return s
    }

    /// Offsets of words equal to the sum of all words before the preceding word.
    public static func findChecksum(_ d: [UInt8]) -> [Int] {
        var prefix: [UInt32] = [0]
        var i = 0
        while i + 4 <= d.count { prefix.append(prefix.last! &+ word(d, i)); i += 4 }
        var hits: [Int] = []
        var pos = 8
        while pos + 4 <= d.count {
            let v = word(d, pos)
            if v != 0 && v == prefix[(pos - 4) / 4] { hits.append(pos) }
            pos += 4
        }
        return hits
    }

    // MARK: filters

    public static func slot(_ d: [UInt8], _ off: Int) -> [Double] {
        (0..<5).map { Q824.decode(d[(off + 4 * $0)..<(off + 4 * $0 + 4)]) }
    }

    /// Bass-management filters live below this offset (v02 and v03).
    static let bassRegionEnd = 0x0800
    /// Klipsch's tonal EQ lives above this offset.
    static let eqRegionStart = 0x0400

    /// Bass and tweeter high-passes are separated by position, because a raised bass
    /// high-pass can reach the frequency range of a lowered tweeter high-pass.
    static func findSections(_ d: [UInt8], limit: Int) -> [Group: [Section]] {
        var found: [Section] = []
        var peaks: [Section] = []
        var off = 0
        while off + 20 <= limit {
            let s = slot(d, off)
            if let f = Biquad.decode(stored: s) {
                found.append(Section(offset: off, filter: f))
            } else if let p = Biquad.decodePeaking(stored: s), abs(p.gainDB) >= 0.05 {
                peaks.append(Section(offset: off, filter: p))
            }
            off += 4
        }
        var g: [Group: [Section]] = [:]
        var bassHP: [Section] = []
        for s in found {
            // thresholds in normalised frequency (expressed at 48 kHz)
            let fn = s.filter.frequency(fs: 48000)
            switch s.filter.kind {
            case .lowPass where fn >= 300: g[.wooferLowPass, default: []].append(s)
            case .lowPass where fn < 150: g[.subLowPass, default: []].append(s) // stock 40, x2 limit 80
            case .highPass where s.offset >= bassRegionEnd && fn > 90 && fn < 8000:
                g[.tweeterHighPass, default: []].append(s)
            case .highPass where s.offset < bassRegionEnd && fn < 150: bassHP.append(s)
            default: break
            }
        }
        if let first = g[.subLowPass]?.first?.offset, let last = g[.subLowPass]?.last?.offset {
            // the Dynamic-Bass-path high-pass sits right before the sub low-pass,
            // the always-on speaker high-pass (0x07B0) comes after it
            g[.mainHighPass] = bassHP.filter { $0.offset >= first - 0x40 && $0.offset < first }
            g[.alwaysHighPass] = bassHP.filter { $0.offset > last }
        }
        let mainOff = g[.mainHighPass]?.first?.offset
        for p in peaks {
            if let m = mainOff, p.offset == m - 20 { g[.bassBoost, default: []].append(p) }
            else if p.offset >= eqRegionStart { g[.eq, default: []].append(p) }
        }
        return g
    }

    /// Highest allowed always-on speaker high-pass: 2x the stock 80 Hz sub crossover (normalised).
    public static let alwaysHighPassMaxNormalised = 80.0 // Hz expressed at 48 kHz (= 160 Hz at 96 kHz)

    /// Regenerate every known section from its decoded parameters and compare with the file.
    public func selfTest() throws {
        for s in allSections {
            let regen = try s.filter.storedCoefficients.map { try Q824.encodeInt($0) }
            let orig = (0..<5).map { Q824.rawInt(bytes[(s.offset + 4 * $0)..<(s.offset + 4 * $0 + 4)]) }
            let err = zip(regen, orig).map { abs(Int($0) - Int($1)) }.max() ?? 0
            if err > DSPImage.selfTestToleranceLSB { throw PatchError.selfTestFailed(offset: s.offset, lsb: err) }
        }
    }

    /// Highest corner frequency of a group (the "main" corner).
    public func reference(_ group: Group, fs: Double) -> Double {
        (sections[group] ?? []).map { $0.filter.frequency(fs: fs) }.max() ?? 0
    }
    public func lowPassReference(fs: Double) -> Double { reference(.wooferLowPass, fs: fs) }
    public func highPassReference(fs: Double) -> Double { reference(.tweeterHighPass, fs: fs) }
    public func subReference(fs: Double) -> Double { reference(.subLowPass, fs: fs) }

    // MARK: validation

    /// Validate requested scale factors without writing anything.
    public static func validate(_ scales: Scales, acceptTweeterRisk: Bool = false,
                                acceptWooferRisk: Bool = false, limits: Limits = .standard) throws {
        // values within 0.5% of a limit are accepted and clamped when patching
        // (e.g. 160 Hz on a 79.98 Hz stock filter is x2.0005)
        for g in Group.crossoverGroups where g != .alwaysHighPass && !limits.scaleAllowed(scales[g]) {
            throw PatchError.scaleOutOfRange(g.rawValue, scales[g])
        }
        if scales.alwaysHighPass < limits.crossoverScale.lowerBound {
            throw PatchError.scaleOutOfRange(Group.alwaysHighPass.rawValue, scales.alwaysHighPass)
        }
        if scales.alwaysHighPass < 0.999 && !acceptWooferRisk { throw PatchError.wooferRisk(scales.alwaysHighPass) }
        if scales.tweeterHighPass < 0.85 && !acceptTweeterRisk { throw PatchError.tweeterRisk(scales.tweeterHighPass) }
        if scales.mainHighPass < 0.85 && !acceptWooferRisk { throw PatchError.wooferRisk(scales.mainHighPass) }
    }

    /// Back-compatible form: woofer/tweeter only.
    public static func validate(lowPassScale lp: Double, highPassScale hp: Double, acceptTweeterRisk: Bool) throws {
        try validate(Scales(wooferLowPass: lp, tweeterHighPass: hp), acceptTweeterRisk: acceptTweeterRisk)
    }

    /// Check structure (section counts) for the crossover groups that would change.
    public func structureIssue(for scales: Scales, limits: Limits = .standard) -> PatchError? {
        for g in scales.changedGroups {
            let n = sections[g]?.count ?? 0
            if (g == .subLowPass || g == .mainHighPass || g == .alwaysHighPass) && !hasSubCrossover { return .noSubCrossover }
            if let e = g.expectedCount, n != e { return .unexpectedSectionCount(g.rawValue, found: n, expected: e) }
        }
        if let s = alwaysHighPass.first, scales.alwaysHighPass != 1 {
            let newNorm = s.filter.frequency(fs: 48000) * scales.alwaysHighPass
            if newNorm > limits.alwaysHighPassMaxNormalised * 1.005 {
                return .scaleOutOfRange(Group.alwaysHighPass.rawValue, scales.alwaysHighPass)
            }
        }
        return nil
    }

    /// Full validation of an edit set against this image (nil = OK).
    public func issue(for edits: Edits, acceptTweeterRisk: Bool = false, acceptWooferRisk: Bool = false,
                      limits: Limits = .standard) -> PatchError? {
        do {
            try DSPImage.validate(edits.scales, acceptTweeterRisk: acceptTweeterRisk, acceptWooferRisk: acceptWooferRisk,
                                  limits: limits)
        } catch let e as PatchError {
            return e
        } catch {
            return .internalVerificationFailed("\(error)")
        }
        if let s = structureIssue(for: edits.scales, limits: limits) { return s }
        if let q = edits.subQ, !limits.subQ.contains(q) {
            return .invalidCurveParameters(String(format: "Sub-out Q must be %.1f–%.1f.", limits.subQ.lowerBound, limits.subQ.upperBound))
        }
        for q in [edits.mainHighPassQ, edits.alwaysHighPassQ].compactMap({ $0 }) {
            if !limits.highPassQ.contains(q) {
                return .invalidCurveParameters(String(format: "Speaker high-pass Q must be %.1f–%.1f.",
                                                      limits.highPassQ.lowerBound, limits.highPassQ.upperBound))
            }
            if q > Edits.highPassQSafeMax && !acceptWooferRisk { return .wooferRisk(q) }
        }
        if (edits.subQ != nil || edits.subSlope12) && subLowPass.count != 2 { return .noSubCrossover }
        if edits.mainHighPassQ != nil && mainHighPass.count != 1 { return .noSubCrossover }
        if edits.alwaysHighPassQ != nil && alwaysHighPass.count != 1 { return .noSubCrossover }
        if edits.subLevelDB != 0 || edits.subInverted {
            if subLowPass.count != 2 { return .noSubCrossover }
            if !limits.subLevel.contains(edits.subLevelDB) {
                return .levelOutOfRange("Sub-out level", edits.subLevelDB, limits.subLevel)
            }
        }
        if edits.tweeterLevelDB != 0 {
            if highPass.count != 2 { return .unexpectedSectionCount(Group.tweeterHighPass.rawValue, found: highPass.count, expected: 2) }
            if !limits.tweeterLevel.contains(edits.tweeterLevelDB) {
                return .levelOutOfRange("Tweeter level", edits.tweeterLevelDB, limits.tweeterLevel)
            }
        }
        if edits.bassBoostDB != nil || edits.bassBoostW0 != nil || edits.bassBoostQ != nil {
            guard let s = bassBoost else { return .unexpectedSectionCount(Group.bassBoost.rawValue, found: 0, expected: 1) }
            if let b = edits.bassBoostDB {
                if !limits.bassBoost.contains(b) { return .levelOutOfRange("Fixed bass boost", b, limits.bassBoost) }
                if b > s.filter.gainDB + 0.01 && !acceptWooferRisk { return .boostIncrease(s.filter.gainDB) }
            }
            if let q = edits.bassBoostQ, !limits.bassBoostQ.contains(q) {
                return .invalidCurveParameters(String(format: "Fixed boost Q must be %.1f–%.1f.",
                                                      limits.bassBoostQ.lowerBound, limits.bassBoostQ.upperBound))
            }
            if let w = edits.bassBoostW0, !(w > 0 && w < .pi * 0.45) { return .frequencyOutOfRange(offset: s.offset) }
        }
        let eqOffsets = Set(eqSections.map(\.offset))
        for (off, e) in edits.eq {
            if !eqOffsets.contains(off) { return .notAnEQFilter(offset: off) }
            if !limits.eqGain.contains(e.gainDB) { return .levelOutOfRange("EQ gain", e.gainDB, limits.eqGain) }
            if let q = e.q, !limits.eqQ.contains(q) {
                return .invalidCurveParameters(String(format: "EQ Q must be %.1f–%.1f.", limits.eqQ.lowerBound, limits.eqQ.upperBound))
            }
            if let w = e.w0, !(w > 0 && w < .pi * 0.45) { return .frequencyOutOfRange(offset: off) }
        }
        return nil
    }

    // MARK: patching

    /// Build a patched image from an edit set. Only the targeted sections and the checksum change.
    public func patched(_ edits: Edits, acceptTweeterRisk: Bool = false, acceptWooferRisk: Bool = false,
                        force: Bool = false, limits: Limits = .standard) throws -> (bytes: [UInt8], changes: [Change]) {
        if !force, let issue = structureIssue(for: edits.scales, limits: limits) { throw issue }
        try selfTest()
        if let issue = issue(for: edits, acceptTweeterRisk: acceptTweeterRisk, acceptWooferRisk: acceptWooferRisk,
                             limits: limits) {
            if !(force && { if case .unexpectedSectionCount = issue { return true }; return false }()) { throw issue }
        }

        // offset -> (group, original, new)
        var work: [Int: (Group, Biquad, Biquad)] = [:]
        func edit(_ s: Section, _ g: Group, _ change: (inout Biquad) -> Void) {
            var e = work[s.offset] ?? (g, s.filter, s.filter)
            change(&e.2)
            work[s.offset] = e
        }

        for g in edits.scales.changedGroups {
            let k = g == .alwaysHighPass ? edits.scales[g] : limits.clampScale(edits.scales[g])
            for s in sections[g] ?? [] { edit(s, g) { $0.w0 *= k } }
        }
        if let s = subLowPass.first {
            if edits.subLevelDB != 0 { edit(s, .subLowPass) { $0.gain *= pow(10, edits.subLevelDB / 20) } }
            if edits.subInverted { edit(s, .subLowPass) { $0.gain = -$0.gain } }
        }
        if let q = edits.subQ { for s in subLowPass { edit(s, .subLowPass) { $0.q = q } } }
        if edits.subSlope12, subLowPass.count == 2 { edit(subLowPass[1], .subLowPass) { $0.kind = .passThrough } }
        if let q = edits.mainHighPassQ, let s = mainHighPass.first { edit(s, .mainHighPass) { $0.q = q } }
        if let q = edits.alwaysHighPassQ, let s = alwaysHighPass.first { edit(s, .alwaysHighPass) { $0.q = q } }
        if edits.tweeterLevelDB != 0, let s = tweeterLevelSection {
            edit(s, .tweeterHighPass) { $0.gain *= pow(10, edits.tweeterLevelDB / 20) }
        }
        if let s = bassBoost {
            if let b = edits.bassBoostDB, abs(b - s.filter.gainDB) > 1e-9 { edit(s, .bassBoost) { $0.gain = pow(10, b / 20) } }
            if let w = edits.bassBoostW0 { edit(s, .bassBoost) { $0.w0 = w } }
            if let q = edits.bassBoostQ { edit(s, .bassBoost) { $0.q = q } }
        }
        for s in eqSections {
            if let e = edits.eq[s.offset] {
                edit(s, .eq) {
                    $0.gain = pow(10, e.gainDB / 20)
                    if let w = e.w0 { $0.w0 = w }
                    if let q = e.q { $0.q = q }
                }
            } else if edits.eqFlat {
                edit(s, .eq) { $0.gain = 1 }
            }
        }

        var out = bytes
        var changes: [Change] = []
        var allowed = Set(checksumOffset..<(checksumOffset + 4))
        for off in work.keys.sorted() {
            let (g, old, nf) = work[off]!
            guard nf.kind == .passThrough || (nf.w0 > 0 && nf.w0 < .pi * 0.45) else {
                throw PatchError.frequencyOutOfRange(offset: off)
            }
            let encoded = try nf.storedCoefficients.flatMap { try Q824.encode($0) }
            out.replaceSubrange(off..<(off + 20), with: encoded)
            allowed.formUnion(off..<(off + 20))
            // hard check (any mode): the filter as stored must be stable
            guard Biquad.isStable(stored: DSPImage.slot(out, off)) else {
                throw PatchError.internalVerificationFailed(String(format: "filter at 0x%04x would be unstable", off))
            }
            if nf.kind == .passThrough {
                changes.append(Change(group: g, offset: off, old: old, new: nf))
                continue
            }
            let slot = DSPImage.slot(out, off)
            let check = nf.kind == .peaking ? Biquad.decodePeaking(stored: slot) : Biquad.decode(stored: slot)
            guard let check, check.kind == nf.kind else {
                throw PatchError.internalVerificationFailed("patched section does not decode")
            }
            changes.append(Change(group: g, offset: off, old: old, new: check))
        }

        let newSum = DSPImage.wordSum(out, end: checksumOffset - 4)
        out.replaceSubrange(checksumOffset..<(checksumOffset + 4),
                            with: [UInt8(newSum >> 24 & 0xFF), UInt8(newSum >> 16 & 0xFF), UInt8(newSum >> 8 & 0xFF), UInt8(newSum & 0xFF)])
        guard DSPImage.findChecksum(out) == [checksumOffset] else {
            throw PatchError.internalVerificationFailed("checksum")
        }
        for i in 0..<bytes.count where bytes[i] != out[i] && !allowed.contains(i) {
            throw PatchError.internalVerificationFailed(String(format: "unexpected change at 0x%04x", i))
        }
        return (out, changes)
    }

    /// Crossover-only form.
    public func patched(_ scales: Scales, acceptTweeterRisk: Bool = false, acceptWooferRisk: Bool = false,
                        force: Bool = false, limits: Limits = .standard) throws -> (bytes: [UInt8], changes: [Change]) {
        try patched(Edits(scales: scales), acceptTweeterRisk: acceptTweeterRisk, acceptWooferRisk: acceptWooferRisk,
                    force: force, limits: limits)
    }

    /// Back-compatible form: woofer/tweeter only.
    public func patched(lowPassScale lp: Double, highPassScale hp: Double,
                        acceptTweeterRisk: Bool = false, force: Bool = false) throws -> (bytes: [UInt8], changes: [Change]) {
        try patched(Scales(wooferLowPass: lp, tweeterHighPass: hp), acceptTweeterRisk: acceptTweeterRisk, force: force)
    }
}
