import Foundation

/// The Fives MCU firmware (MCUTFV02/03.bin, FIVESMCU.bin).
///
/// Holds
///  - a 61-byte table: volume step (0...60) -> dynamic-bass index (0...40), and
///  - 41 pre-computed RBJ low-shelf filters (50 Hz at 96 kHz, Q 1/√2), index i = +0.5·i dB (0 to +20 dB),
///    which the MCU writes into the DSP. Verified bit-exact.
/// Stock: +20 dB up to step 20, then -0.5 dB per volume step, 0 dB at step 60.
/// While Dynamic Bass is on, the DSP adds a fixed peaking boost (+8 dB at 40 Hz).
public struct MCUImage: Sendable {
    public static let steps = 61
    public static let maxIndex = 40
    public static let stockTable: [UInt8] = Array(repeating: 40, count: 21) + (0...39).reversed().map { UInt8($0) }
    public static let stockKnee = 20
    public static let stockRate = 0.5
    /// Stock shelf gain of the highest index.
    public static let maxBoostDB = 20.0
    /// Standard-mode ceiling for the dynamic boost range (see `Limits`).
    public static var dynamicMaxLimitDB: Double { Limits.standard.dynamicMax.upperBound }
    static let shelfCornerNormalised = 50.0 / 96000.0
    static let shelfQ = 1 / 2.0.squareRoot()

    /// Shape of the 41 dynamic boost filters.
    public struct BoostShape: Equatable, Sendable {
        public enum Kind: String, Sendable, CaseIterable { case shelf = "Low shelf", peak = "Peak" }
        public var kind: Kind
        /// Corner (shelf) or centre (peak) frequency divided by the DSP sample rate.
        public var frequencyNormalised: Double
        public var q: Double

        public init(kind: Kind, frequencyNormalised: Double, q: Double) {
            self.kind = kind; self.frequencyNormalised = frequencyNormalised; self.q = q
        }

        public static let stock = BoostShape(kind: .shelf, frequencyNormalised: shelfCornerNormalised, q: shelfQ)
        /// Standard-mode ranges in Hz at 96 kHz, and Q (see `Limits` for expert mode).
        public static func frequencyRange(_ k: Kind) -> ClosedRange<Double> { Limits.standard.dynamicFrequency(k) }
        public static func qRange(_ k: Kind) -> ClosedRange<Double> { Limits.standard.dynamicQ(k) }

        public var isStock: Bool {
            kind == .shelf && abs(frequencyNormalised - BoostShape.stock.frequencyNormalised) < 1e-12
                && abs(q - BoostShape.stock.q) < 1e-9
        }

        public func filter(gainDB: Double) -> Biquad {
            Biquad(kind: kind == .shelf ? .lowShelf : .peaking, w0: 2 * .pi * frequencyNormalised, q: q,
                   gain: pow(10, gainDB / 20))
        }

        func validate(_ limits: Limits = .standard) throws {
            let hz = frequencyNormalised * 96000
            let fr = limits.dynamicFrequency(kind)
            guard hz >= fr.lowerBound - 1e-6, hz <= fr.upperBound + 1e-6 else {
                throw PatchError.invalidCurveParameters(String(format: "Dynamic boost frequency %.0f Hz is out of range.", hz))
            }
            guard limits.dynamicQ(kind).contains(q) else {
                throw PatchError.invalidCurveParameters(String(format: "Dynamic boost Q %.2f is out of range.", q))
            }
        }
    }

    // MARK: tone controls
    /// Bass: 16 low shelves (200 Hz, Q 1/√2, (i − 9) dB). Mid: 17 peaks (1 kHz, Q 0.5, (i − 10) dB,
    /// position 10 stored as pass-through). Treble: 17 high shelves (4 kHz, Q 1/√2, (i − 10) dB,
    /// position 10 stored as a 0 dB peak). All regenerate bit-exact.
    public static let bassToneSteps = 16, bassToneZero = 9
    public static let midToneSteps = 17, midToneZero = 10
    public static let trebleToneSteps = 17, trebleToneZero = 10

    public static func bassToneTableBytes() throws -> [UInt8] {
        try (0..<bassToneSteps).flatMap { i -> [UInt8] in
            let f = Biquad(kind: .lowShelf, w0: 2 * .pi * 200 / 96000, q: 1 / 2.0.squareRoot(),
                           gain: pow(10, Double(i - bassToneZero) / 20))
            return try f.storedCoefficients.flatMap { try Q824.encode($0) }
        }
    }

    public static func midToneTableBytes() throws -> [UInt8] {
        try (0..<midToneSteps).flatMap { i -> [UInt8] in
            let f = i == midToneZero
                ? Biquad(kind: .passThrough, w0: 1, q: 1, gain: 1)
                : Biquad.peaking(w0: 2 * .pi * 1000 / 96000, q: 0.5, gainDB: Double(i - midToneZero))
            return try f.storedCoefficients.flatMap { try Q824.encode($0) }
        }
    }

    public static func trebleToneTableBytes() throws -> [UInt8] {
        let w0 = 2 * Double.pi * 4000 / 96000, q = 1 / 2.0.squareRoot()
        return try (0..<trebleToneSteps).flatMap { i -> [UInt8] in
            let f = i == trebleToneZero
                ? Biquad.peaking(w0: w0, q: q, gainDB: 0)
                : Biquad(kind: .highShelf, w0: w0, q: q, gain: pow(10, Double(i - trebleToneZero) / 20))
            return try f.storedCoefficients.flatMap { try Q824.encode($0) }
        }
    }

    /// Three extra correction bands that replace the tone-control filters.
    public struct ToneBands: Equatable, Sendable {
        /// Replaces the bass control (peaking filter), nil = unchanged.
        public var band1: Biquad?
        /// Replaces the mid control, nil = unchanged.
        public var band2: Biquad?
        /// Replaces the treble control, nil = unchanged.
        public var band3: Biquad?
        /// true: at every knob position (controls disabled); false: only at position 0.
        public var allPositions: Bool

        public init(band1: Biquad? = nil, band2: Biquad? = nil, band3: Biquad? = nil, allPositions: Bool = false) {
            self.band1 = band1; self.band2 = band2; self.band3 = band3; self.allPositions = allPositions
        }

        public var isEmpty: Bool { band1 == nil && band2 == nil && band3 == nil }
    }

    public let bytes: [UInt8]
    public let tableOffset: Int
    /// Offsets of the stock tone-control tables (nil when not found / not stock).
    public let bassToneOffset: Int?
    public let midToneOffset: Int?
    public let trebleToneOffset: Int?
    public var supportsToneBands: Bool { bassToneOffset != nil && midToneOffset != nil && trebleToneOffset != nil }
    /// Offset of the 41 low-shelf filters (nil for formats where they could not be located, e.g. FIVESMCU).
    public let boostTableOffset: Int?

    public init(bytes: [UInt8]) throws {
        // ARM Cortex-M vector table: reset vector must point into flash (0x08xxxxxx)
        guard bytes.count >= 0x8000 else { throw PatchError.notMCUImage }
        let reset = UInt32(bytes[4]) | UInt32(bytes[5]) << 8 | UInt32(bytes[6]) << 16 | UInt32(bytes[7]) << 24
        guard reset >> 24 == 0x08 else { throw PatchError.notMCUImage }
        let hits = MCUImage.find(MCUImage.stockTable, in: bytes)
        guard hits.count == 1 else { throw PatchError.dynamicBassTableNotFound(count: hits.count) }
        self.bytes = bytes
        self.tableOffset = hits[0]
        let shelf = (try? MCUImage.boostTableBytes(maxDB: MCUImage.maxBoostDB)) ?? []
        let bh = shelf.isEmpty ? [] : MCUImage.find(shelf, in: bytes)
        self.boostTableOffset = bh.count == 1 ? bh[0] : nil
        let bt = (try? MCUImage.bassToneTableBytes()).map { MCUImage.find($0, in: bytes) } ?? []
        let mt = (try? MCUImage.midToneTableBytes()).map { MCUImage.find($0, in: bytes) } ?? []
        let tt = (try? MCUImage.trebleToneTableBytes()).map { MCUImage.find($0, in: bytes) } ?? []
        self.bassToneOffset = bt.count == 1 ? bt[0] : nil
        self.midToneOffset = mt.count == 1 ? mt[0] : nil
        self.trebleToneOffset = tt.count == 1 ? tt[0] : nil
    }

    public init(contentsOf url: URL) throws {
        try self.init(bytes: [UInt8](try Data(contentsOf: url)))
    }

    public var supportsDynamicRange: Bool { boostTableOffset != nil }

    static func find(_ needle: [UInt8], in hay: [UInt8]) -> [Int] {
        guard !needle.isEmpty, hay.count >= needle.count else { return [] }
        var hits: [Int] = []
        let first = needle[0]
        for i in 0...(hay.count - needle.count) where hay[i] == first {
            if hay[i..<(i + needle.count)].elementsEqual(needle) { hits.append(i) }
        }
        return hits
    }

    /// The 41 boost filters with entry i = i/40 · maxDB (stock: low shelf, 50 Hz, Q 1/√2, maxDB = 20).
    public static func boostTableBytes(maxDB: Double, shape: BoostShape = .stock) throws -> [UInt8] {
        try (0...maxIndex).flatMap { i -> [UInt8] in
            let bytes = try shape.filter(gainDB: maxDB * Double(i) / Double(maxIndex)).storedCoefficients.flatMap { try Q824.encode($0) }
            // hard check (any mode): every boost filter must be stable as stored
            let stored = (0..<5).map { Q824.decode(bytes[(4 * $0)..<(4 * $0 + 4)]) }
            guard Biquad.isStable(stored: stored) else {
                throw PatchError.internalVerificationFailed("dynamic boost filter \(i) would be unstable")
            }
            return bytes
        }
    }

    /// Stock indices up to `knee`; above it the boost falls `rate` dB per volume step from the value at
    /// the knee, optionally capped at `maxBoost` dB. Never exceeds the stock index (reduce-only).
    /// `dBPerIndex` is 0.5 for the stock shelf table (dynamicMax/40 when rescaled).
    public static func curve(knee: Int, rate: Double, maxBoost: Double? = nil, dBPerIndex: Double = 0.5,
                             limits: Limits = .standard) throws -> [UInt8] {
        guard (0..<(steps - 1)).contains(knee) else {
            throw PatchError.invalidCurveParameters("Knee must be between 0 and 59.")
        }
        guard limits.rate.contains(rate) else {
            throw PatchError.invalidCurveParameters(String(format: "Rate must be %.1f–%.1f dB per volume step (stock is 0.5).",
                                                           limits.rate.lowerBound, limits.rate.upperBound))
        }
        let top = dBPerIndex * Double(maxIndex)
        if let m = maxBoost, !(0...top + 1e-9).contains(m) {
            throw PatchError.invalidCurveParameters(String(format: "Maximum boost must be 0–%.1f dB.", top))
        }
        let cap = maxBoost.map { Int(($0 / dBPerIndex).rounded(.toNearestOrEven)) } ?? maxIndex
        let stock = stockTable
        let start = Double(stock[knee]) * dBPerIndex
        return (0..<steps).map { s in
            var v: Int
            if s <= knee {
                v = Int(stock[s])
            } else {
                v = Int((max(0.0, start - rate * Double(s - knee)) / dBPerIndex).rounded(.toNearestOrEven))
                v = min(v, Int(stock[s]))
            }
            return UInt8(max(0, min(maxIndex, cap, v)))
        }
    }

    /// Shelf gain in dB for a table entry.
    public static func boostDB(_ index: UInt8, dynamicMax: Double = maxBoostDB) -> Double {
        Double(index) * dynamicMax / Double(maxIndex)
    }

    /// Deep-bass level at the woofer relative to stock step 20, assuming ~1 dB per volume step (shelf part only).
    public static func relativeBassDB(step: Int, table: [UInt8], dynamicMax: Double = maxBoostDB) -> Double {
        Double(step - 20) + boostDB(table[step], dynamicMax: dynamicMax) - maxBoostDB
    }

    /// Patch the curve and (optionally) rescale the shelf filters to 0...dynamicMax dB.
    public func patched(knee: Int, rate: Double, maxBoost: Double? = nil,
                        dynamicMax: Double = MCUImage.maxBoostDB,
                        shape: BoostShape = .stock, limits: Limits = .standard,
                        toneBands: ToneBands = ToneBands()) throws -> (bytes: [UInt8], table: [UInt8]) {
        try shape.validate(limits)
        guard dynamicMax > 0, dynamicMax <= limits.dynamicMax.upperBound else {
            throw PatchError.invalidCurveParameters(String(format: "Dynamic range must be 0–%.0f dB.", limits.dynamicMax.upperBound))
        }
        let table = try MCUImage.curve(knee: knee, rate: rate, maxBoost: maxBoost,
                                       dBPerIndex: dynamicMax / Double(MCUImage.maxIndex), limits: limits)
        var out = bytes
        var allowed = Set(tableOffset..<(tableOffset + MCUImage.steps))
        out.replaceSubrange(tableOffset..<(tableOffset + MCUImage.steps), with: table)
        if abs(dynamicMax - MCUImage.maxBoostDB) > 1e-9 || !shape.isStock {
            guard let b = boostTableOffset else {
                throw PatchError.invalidCurveParameters("Changing the dynamic boost range or shape is only supported for MCUTFV02/03.")
            }
            let shelf = try MCUImage.boostTableBytes(maxDB: dynamicMax, shape: shape)
            out.replaceSubrange(b..<(b + shelf.count), with: shelf)
            allowed.formUnion(b..<(b + shelf.count))
        }
        if !toneBands.isEmpty {
            guard let bOff = bassToneOffset, let mOff = midToneOffset, let tOff = trebleToneOffset else {
                throw PatchError.invalidCurveParameters("Extra bands need the stock tone-control tables (MCUTFV02/03).")
            }
            for (band, off, steps, zero) in [(toneBands.band1, bOff, MCUImage.bassToneSteps, MCUImage.bassToneZero),
                                             (toneBands.band2, mOff, MCUImage.midToneSteps, MCUImage.midToneZero),
                                             (toneBands.band3, tOff, MCUImage.trebleToneSteps, MCUImage.trebleToneZero)] {
                guard let band else { continue }
                guard band.kind == .peaking, limits.eqGain.contains(band.gainDB), limits.eqQ.contains(band.q),
                      band.w0 > 0, band.w0 < .pi * 0.45 else {
                    throw PatchError.invalidCurveParameters("Extra band is outside the allowed range.")
                }
                let entry = try band.storedCoefficients.flatMap { try Q824.encode($0) }
                let stored = (0..<5).map { Q824.decode(entry[(4 * $0)..<(4 * $0 + 4)]) }
                guard Biquad.isStable(stored: stored) else {
                    throw PatchError.internalVerificationFailed("extra band would be unstable")
                }
                for i in toneBands.allPositions ? Array(0..<steps) : [zero] {
                    out.replaceSubrange((off + 20 * i)..<(off + 20 * i + 20), with: entry)
                    allowed.formUnion((off + 20 * i)..<(off + 20 * i + 20))
                }
            }
        }
        for i in 0..<bytes.count where bytes[i] != out[i] && !allowed.contains(i) {
            throw PatchError.internalVerificationFailed("change outside the dynamic-bass / tone tables")
        }
        return (out, table)
    }
}
