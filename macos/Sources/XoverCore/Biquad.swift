import Foundation

/// Signed 8.24 fixed point, as used by the ADAU145x SigmaDSP.
public enum Q824 {
    public static let one = Double(1 << 24)

    public static func decode(_ bytes: ArraySlice<UInt8>) -> Double {
        let b = Array(bytes)
        let u = UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3])
        return Double(Int32(bitPattern: u)) / one
    }

    public static func rawInt(_ bytes: ArraySlice<UInt8>) -> Int32 {
        let b = Array(bytes)
        return Int32(bitPattern: UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3]))
    }

    /// Round half-to-even (matches the Python reference implementation).
    public static func encodeInt(_ x: Double) throws -> Int32 {
        let v = (x * one).rounded(.toNearestOrEven)
        guard v >= Double(Int32.min), v <= Double(Int32.max) else {
            throw PatchError.coefficientOutOfRange(x)
        }
        return Int32(v)
    }

    public static func encode(_ x: Double) throws -> [UInt8] {
        let u = UInt32(bitPattern: try encodeInt(x))
        return [UInt8(u >> 24 & 0xFF), UInt8(u >> 16 & 0xFF), UInt8(u >> 8 & 0xFF), UInt8(u & 0xFF)]
    }
}

/// A 2nd-order low-pass or high-pass section (RBJ cookbook form with passband gain).
public struct Biquad: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case lowPass = "Low-pass", highPass = "High-pass", peaking = "Peaking EQ", lowShelf = "Low shelf"
        case passThrough = "Pass-through"
        case highShelf = "High shelf"
    }

    public var kind: Kind
    /// Normalised angular frequency (radians/sample).
    public var w0: Double
    public var q: Double
    /// Linear gain: passband gain for low/high-pass (negative = inverted polarity),
    /// centre gain for peaking (always positive).
    public var gain: Double

    public init(kind: Kind, w0: Double, q: Double, gain: Double) {
        self.kind = kind; self.w0 = w0; self.q = q; self.gain = gain
    }

    public func frequency(fs: Double) -> Double { w0 * fs / (2 * .pi) }
    public var gainDB: Double { 20 * log10(abs(gain)) }
    public var isInverted: Bool { gain < 0 }

    public static func peaking(w0: Double, q: Double, gainDB: Double) -> Biquad {
        Biquad(kind: .peaking, w0: w0, q: q, gain: pow(10, gainDB / 20))
    }

    public func withFrequencyScaled(by k: Double) -> Biquad {
        var c = self; c.w0 *= k; return c
    }

    /// Coefficients in SigmaStudio storage order: B2 B1 B0 A2 A1 (A terms negated).
    public var storedCoefficients: [Double] {
        let c = cos(w0), s = sin(w0)
        let alpha = s / (2 * q)
        if kind == .passThrough { return [0, 0, 1, 0, 0] }
        if kind == .highShelf {
            let A = sqrt(gain) // 10^(dB/40)
            let r = 2 * A.squareRoot() * alpha
            let b0 = A * ((A + 1) + (A - 1) * c + r)
            let b1 = -2 * A * ((A - 1) + (A + 1) * c)
            let b2 = A * ((A + 1) + (A - 1) * c - r)
            let a0 = (A + 1) - (A - 1) * c + r
            let a1 = 2 * ((A - 1) - (A + 1) * c)
            let a2 = (A + 1) - (A - 1) * c - r
            return [b2 / a0, b1 / a0, b0 / a0, -a2 / a0, -a1 / a0]
        }
        if kind == .lowShelf {
            let A = sqrt(gain) // 10^(dB/40)
            let r = 2 * A.squareRoot() * alpha
            let b0 = A * ((A + 1) - (A - 1) * c + r)
            let b1 = 2 * A * ((A - 1) - (A + 1) * c)
            let b2 = A * ((A + 1) - (A - 1) * c - r)
            let a0 = (A + 1) + (A - 1) * c + r
            let a1 = -2 * ((A - 1) + (A + 1) * c)
            let a2 = (A + 1) + (A - 1) * c - r
            return [b2 / a0, b1 / a0, b0 / a0, -a2 / a0, -a1 / a0]
        }
        if kind == .peaking {
            let A = sqrt(gain) // 10^(dB/40)
            let p0 = 1 + alpha / A
            return [(1 - alpha * A) / p0, -2 * c / p0, (1 + alpha * A) / p0, -(1 - alpha / A) / p0, 2 * c / p0]
        }
        let a0 = 1 + alpha
        let b0: Double, b1: Double
        switch kind {
        case .lowPass:  b0 = (1 - c) / 2 * gain; b1 = (1 - c) * gain
        case .highPass: b0 = (1 + c) / 2 * gain; b1 = -(1 + c) * gain
        case .peaking, .lowShelf, .passThrough, .highShelf: fatalError("handled above")
        }
        let b2 = b0
        return [b2 / a0, b1 / a0, b0 / a0, -(1 - alpha) / a0, 2 * c / a0]
    }

    /// Classify a stored slot (B2 B1 B0 A2 A1). Returns nil if it is not a 2nd-order LP/HP.
    public static func decode(stored s: [Double]) -> Biquad? {
        guard s.count == 5 else { return nil }
        let (B2, B1, B0, A2, A1) = (s[0], s[1], s[2], s[3], s[4])
        guard A2 > -1, A2 < 0, A1 > 0, A1 < 2, B0 != 0 else { return nil }
        let alpha = (1 + A2) / (1 - A2)
        let c = A1 * (1 + alpha) / 2
        guard c > -1, c < 1 else { return nil }
        let w0 = acos(c)
        let q = sin(w0) / (2 * alpha)
        // Allow a few LSB of quantisation: low-frequency low-passes have numerator
        // coefficients of only ~100 LSB.
        let lsb = 3.0 / Q824.one
        guard abs(B0 - B2) <= max(1e-5 * abs(B0), lsb) else { return nil }
        let tol = max(3e-4 * abs(B0), 2 * lsb)
        if abs(B1 - 2 * B0) < tol {
            return Biquad(kind: .lowPass, w0: w0, q: q, gain: B0 * (1 + alpha) / ((1 - c) / 2))
        }
        if abs(B1 + 2 * B0) < tol {
            return Biquad(kind: .highPass, w0: w0, q: q, gain: B0 * (1 + alpha) / ((1 + c) / 2))
        }
        return nil
    }

    /// Classify a stored slot as an RBJ peaking EQ.
    public static func decodePeaking(stored s: [Double]) -> Biquad? {
        guard s.count == 5 else { return nil }
        let (B2, B1, B0, A2, A1) = (s[0], s[1], s[2], s[3], s[4])
        _ = B2
        guard A2 > -1, A2 < 0, A1 > 0, A1 < 2, abs(B1 + A1) <= 4 / Q824.one else { return nil }
        let beta = (1 + A2) / (1 - A2)          // alpha / A
        let c = A1 * (1 + beta) / 2
        guard c > -1, c < 1 else { return nil }
        let alphaA = B0 * (1 + beta) - 1        // alpha * A
        guard alphaA > 0 else { return nil }
        let A = (alphaA / beta).squareRoot()
        let w0 = acos(c)
        return Biquad(kind: .peaking, w0: w0, q: sin(w0) / (2 * beta * A), gain: A * A)
    }

    /// Decode as LP/HP first, otherwise as peaking.
    public static func decodeAny(stored s: [Double]) -> Biquad? {
        decode(stored: s) ?? decodePeaking(stored: s)
    }

    /// Complex frequency response at `f` (for summing parallel paths).
    public func response(at f: Double, fs: Double) -> (re: Double, im: Double) {
        let s = storedCoefficients
        let (b2, b1, b0, a2, a1) = (s[0], s[1], s[2], s[3], s[4])
        let w = 2 * Double.pi * f / fs
        let c1 = cos(w), s1 = -sin(w), c2 = cos(2 * w), s2 = -sin(2 * w)
        let nr = b0 + b1 * c1 + b2 * c2, ni = b1 * s1 + b2 * s2
        let dr = 1 - a1 * c1 - a2 * c2, di = -a1 * s1 - a2 * s2
        let d = dr * dr + di * di
        return ((nr * dr + ni * di) / d, (ni * dr - nr * di) / d)
    }

    /// Magnitude response in dB at frequency `f` for sample rate `fs`.
    public func magnitudeDB(at f: Double, fs: Double) -> Double {
        let s = storedCoefficients
        let (b2, b1, b0, a2, a1) = (s[0], s[1], s[2], s[3], s[4])
        let w = 2 * Double.pi * f / fs
        // z^-1 = e^{-jw}
        let c1 = cos(w), s1 = -sin(w), c2 = cos(2 * w), s2 = -sin(2 * w)
        let nr = b0 + b1 * c1 + b2 * c2, ni = b1 * s1 + b2 * s2
        let dr = 1 - a1 * c1 - a2 * c2, di = -a1 * s1 - a2 * s2
        let mag = sqrt((nr * nr + ni * ni) / (dr * dr + di * di))
        return 20 * log10(max(mag, 1e-12))
    }
}

public enum PatchError: Error, LocalizedError, Equatable {
    case notDSPImage
    case notMCUImage
    case checksumNotFound(count: Int)
    case selfTestFailed(offset: Int, lsb: Int)
    case unexpectedSections(lowPass: Int, highPass: Int)
    case unexpectedSectionCount(String, found: Int, expected: Int)
    case scaleOutOfRange(String, Double)
    case tweeterRisk(Double)
    case wooferRisk(Double)
    case levelOutOfRange(String, Double, ClosedRange<Double>)
    case notAnEQFilter(offset: Int)
    case boostIncrease(Double)
    case noSubCrossover
    case frequencyOutOfRange(offset: Int)
    case coefficientOutOfRange(Double)
    case dynamicBassTableNotFound(count: Int)
    case invalidCurveParameters(String)
    case internalVerificationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notDSPImage:
            return "This does not look like a DSPTFVxx (ADAU145x) image. FIVESDSP files (a different DSP chip) are not supported."
        case .notMCUImage:
            return "This does not look like an MCU firmware file (MCUTFVxx / FIVESMCU)."
        case .checksumNotFound(let n):
            return "Could not locate a unique valid checksum (found \(n)). Refusing to touch this file."
        case .selfTestFailed(let off, let lsb):
            return String(format: "Self-test failed at 0x%04x (max difference %d LSB). The filter model does not match this file.", off, lsb)
        case .unexpectedSections(let lp, let hp):
            return "Found \(lp) low-pass and \(hp) high-pass crossover sections (expected 2 and 2)."
        case .unexpectedSectionCount(let name, let found, let expected):
            return "Found \(found) \(name.lowercased()) sections (expected \(expected))."
        case .scaleOutOfRange(let name, let k):
            return String(format: "%@ change ×%.2f is outside the allowed 0.5–2.0 range.", name, k)
        case .tweeterRisk(let k):
            return String(format: "Lowering the tweeter high-pass by more than 15%% (×%.2f) risks tweeter damage.", k)
        case .wooferRisk(let k):
            return String(format: "Lowering the main-speaker high-pass by more than 15%% (×%.2f) sends more deep bass to the 4.5\" woofer (more excursion and distortion).", k)
        case .levelOutOfRange(let name, let v, let r):
            return String(format: "%@ %+.1f dB is outside the allowed %+.0f…%+.0f dB range.", name, v, r.lowerBound, r.upperBound)
        case .notAnEQFilter(let off):
            return String(format: "0x%04x is not one of the EQ filters in this image.", off)
        case .boostIncrease(let maxDB):
            return String(format: "Raising the fixed bass boost above stock (%.1f dB) adds deep bass and woofer excursion; confirm the woofer risk to allow it.", maxDB)
        case .noSubCrossover:
            return "No sub-out crossover was found in this image."
        case .frequencyOutOfRange(let off):
            return String(format: "New frequency out of range at 0x%04x.", off)
        case .coefficientOutOfRange(let x):
            return "Coefficient \(x) is out of 8.24 range."
        case .dynamicBassTableNotFound(let n):
            return "Stock dynamic-bass table found \(n) times (need exactly 1). Use an unmodified original MCU file."
        case .invalidCurveParameters(let s):
            return s
        case .internalVerificationFailed(let s):
            return "Internal verification failed: \(s). Nothing was written."
        }
    }
}
