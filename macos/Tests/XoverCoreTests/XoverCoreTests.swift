import Foundation
import XCTest
@testable import XoverCore

/// Builds a synthetic DSP image with a known crossover and a valid checksum
/// (no Klipsch firmware needed).
func makeSyntheticDSP() throws -> [UInt8] {
    var d = [UInt8](repeating: 0, count: 0x2800)
    d[0] = 0xAA
    let fs = 48000.0
    func w(_ f: Double) -> Double { 2 * .pi * f / fs }
    let sections: [(Int, Biquad)] = [
        (0x0A30, Biquad(kind: .highPass, w0: w(200), q: 0.40, gain: 1.0)),
        (0x0A80, Biquad(kind: .lowPass, w0: w(1175), q: 0.35, gain: pow(10, 1.0 / 20))),
        (0x0ABC, Biquad(kind: .highPass, w0: w(650), q: 0.39, gain: pow(10, 3.0 / 20))),
        (0x0AE4, Biquad(kind: .lowPass, w0: w(1175), q: 0.35, gain: pow(10, 10.0 / 20))),
        // sub-out crossover: main high-pass + 2x sub low-pass at 40 Hz (= 80 Hz at 96 kHz)
        (0x01B0, Biquad(kind: .highPass, w0: w(40), q: 0.71, gain: 1.0)),
        (0x01C8, Biquad(kind: .lowPass, w0: w(40), q: 0.71, gain: 1.0)),
        (0x01DC, Biquad(kind: .lowPass, w0: w(40), q: 0.71, gain: 1.0)),
        (0x07B0, Biquad(kind: .highPass, w0: w(25), q: 0.73, gain: 1.0)), // always-on speaker HP (50 Hz at 96k)
        (0x019C, Biquad.peaking(w0: w(20), q: 0.5, gainDB: 8)),            // fixed bass boost (40 Hz at 96k)
        (0x0448, Biquad.peaking(w0: w(1050), q: 8, gainDB: -2)),           // tonal EQ
        (0x045C, Biquad.peaking(w0: w(5500), q: 2, gainDB: 2)),
    ]
    for (off, f) in sections {
        d.replaceSubrange(off..<(off + 20), with: try f.storedCoefficients.flatMap { try Q824.encode($0) })
    }
    d.replaceSubrange(0x2758..<0x275C, with: [0, 0, 0x03, 0x46])
    let s = DSPImage.wordSum(d, end: 0x2758)
    d.replaceSubrange(0x275C..<0x2760, with: [UInt8(s >> 24), UInt8(s >> 16 & 0xFF), UInt8(s >> 8 & 0xFF), UInt8(s & 0xFF)])
    return d
}

func makeSyntheticMCU() -> [UInt8] {
    var d = [UInt8](repeating: 0xFF, count: 0xC000)
    d.replaceSubrange(0..<8, with: [0xA8, 0x2A, 0x00, 0x20, 0x89, 0x01, 0x01, 0x08])
    d.replaceSubrange(0xAF89..<(0xAF89 + 61), with: MCUImage.stockTable)
    return d
}

final class BiquadTests: XCTestCase {
    func testRoundTripDecode() throws {
        let f = Biquad(kind: .lowPass, w0: 2 * .pi * 1050 / 48000, q: 0.36, gain: 1.0)
        let back = try XCTUnwrap(Biquad.decode(stored: f.storedCoefficients))
        XCTAssertEqual(back.kind, .lowPass)
        XCTAssertEqual(back.frequency(fs: 48000), 1050, accuracy: 1e-6)
        XCTAssertEqual(back.q, 0.36, accuracy: 1e-9)
        XCTAssertEqual(back.gainDB, 0, accuracy: 1e-9)
    }

    func testMagnitude() {
        let hp = Biquad(kind: .highPass, w0: 2 * .pi * 1000 / 48000, q: 1 / 2.0.squareRoot(), gain: 1)
        XCTAssertEqual(hp.magnitudeDB(at: 1000, fs: 48000), -3.01, accuracy: 0.02)
        XCTAssertEqual(hp.magnitudeDB(at: 20000, fs: 48000), 0, accuracy: 0.2)
        XCTAssertLessThan(hp.magnitudeDB(at: 50, fs: 48000), -50)
    }

    func testQ824() throws {
        XCTAssertEqual(try Q824.encode(1.0), [0x01, 0x00, 0x00, 0x00])
        XCTAssertEqual(try Q824.encode(-2.0), [0xFE, 0x00, 0x00, 0x00])
        XCTAssertEqual(Q824.decode([0xFF, 0x00, 0x00, 0x00][...]), -1.0)
        XCTAssertThrowsError(try Q824.encode(200))
    }
}

final class DSPImageTests: XCTestCase {
    func testParseSynthetic() throws {
        let img = try DSPImage(bytes: try makeSyntheticDSP())
        XCTAssertEqual(img.checksumOffset, 0x275C)
        XCTAssertEqual(img.lowPass.map(\.offset), [0x0A80, 0x0AE4])
        XCTAssertEqual(img.highPass.map(\.offset), [0x0A30, 0x0ABC])
        XCTAssertEqual(img.lowPassReference(fs: 48000), 1175, accuracy: 0.05)
        XCTAssertEqual(img.highPassReference(fs: 48000), 650, accuracy: 0.05)
        XCTAssertEqual(img.subLowPass.map(\.offset), [0x01C8, 0x01DC])
        XCTAssertEqual(img.mainHighPass.map(\.offset), [0x01B0])
        XCTAssertEqual(img.alwaysHighPass.map(\.offset), [0x07B0])
        XCTAssertEqual(img.reference(.alwaysHighPass, fs: 96000), 50, accuracy: 0.05)
        XCTAssertEqual(img.subReference(fs: 96000), 80, accuracy: 0.05)
        XCTAssertNoThrow(try img.selfTest())
    }

    func testSubCrossoverPatch() throws {
        let img = try DSPImage(bytes: try makeSyntheticDSP())
        let k = 100.0 / 80.0
        let (out, changes) = try img.patched(DSPImage.Scales(subLowPass: k, mainHighPass: k))
        XCTAssertEqual(changes.map(\.offset).sorted(), [0x01B0, 0x01C8, 0x01DC])
        let re = try DSPImage(bytes: out)
        XCTAssertEqual(re.subReference(fs: 96000), 100, accuracy: 0.1)
        XCTAssertEqual(re.reference(.mainHighPass, fs: 96000), 100, accuracy: 0.1)
        XCTAssertEqual(re.lowPassReference(fs: 48000), 1175, accuracy: 0.05) // woofer/tweeter untouched
        XCTAssertEqual(re.subLowPass.first?.filter.q ?? 0, 0.71, accuracy: 0.005)
        XCTAssertNoThrow(try re.selfTest())
        // lowering the main high-pass needs explicit consent
        XCTAssertThrowsError(try img.patched(DSPImage.Scales(mainHighPass: 0.75))) {
            XCTAssertEqual($0 as? PatchError, .wooferRisk(0.75))
        }
        XCTAssertNoThrow(try img.patched(DSPImage.Scales(mainHighPass: 0.75), acceptWooferRisk: true))
    }

    /// Patched files must still be recognised at the extremes of the allowed range.
    func testExtremesStillDetected() throws {
        let img = try DSPImage(bytes: try makeSyntheticDSP())
        for k in [0.5, 2.0] {
            let (out, _) = try img.patched(DSPImage.Scales(subLowPass: k, mainHighPass: k, wooferLowPass: k, tweeterHighPass: k),
                                           acceptTweeterRisk: true, acceptWooferRisk: true)
            let re = try DSPImage(bytes: out)
            XCTAssertEqual(re.subLowPass.count, 2, "k=\(k)")
            XCTAssertEqual(re.mainHighPass.count, 1, "k=\(k)")
            XCTAssertEqual(re.alwaysHighPass.count, 1, "k=\(k)")
            XCTAssertEqual(re.lowPass.count, 2, "k=\(k)")
            XCTAssertEqual(re.highPass.count, 2, "k=\(k)")
            XCTAssertNoThrow(try re.selfTest())
        }
        XCTAssertNoThrow(try DSPImage.validate(DSPImage.Scales(subLowPass: 2.0005, mainHighPass: 2.0005)))
    }

    func testAlwaysOnHighPassFollowsMain() throws {
        let img = try DSPImage(bytes: try makeSyntheticDSP())
        // everything at 160 Hz (96 kHz): main/sub x2, always-on 50 -> 160 = x3.2
        let scales = DSPImage.Scales(subLowPass: 2, mainHighPass: 2,
                                     alwaysHighPass: 160.0 / img.reference(.alwaysHighPass, fs: 96000))
        let (out, _) = try img.patched(scales)
        let re = try DSPImage(bytes: out)
        XCTAssertEqual(re.reference(.alwaysHighPass, fs: 96000), 160, accuracy: 0.1)
        XCTAssertEqual(re.reference(.mainHighPass, fs: 96000), 160, accuracy: 0.1)
        XCTAssertEqual(re.alwaysHighPass.map(\.offset), [0x07B0])   // still told apart by position
        XCTAssertEqual(re.highPass.map(\.offset), [0x0A30, 0x0ABC])
        XCTAssertNil(img.structureIssue(for: scales))
        XCTAssertNotNil(img.structureIssue(for: DSPImage.Scales(alwaysHighPass: 4.0))) // 200 Hz, above the 160 Hz limit
        XCTAssertThrowsError(try img.patched(DSPImage.Scales(alwaysHighPass: 0.8))) {             // below stock
            XCTAssertEqual($0 as? PatchError, .wooferRisk(0.8))
        }
    }

    func testPatchScalesAndFixesChecksum() throws {
        let img = try DSPImage(bytes: try makeSyntheticDSP())
        let (out, changes) = try img.patched(lowPassScale: 1.1, highPassScale: 1.1)
        XCTAssertEqual(changes.count, 4)
        let re = try DSPImage(bytes: out)
        XCTAssertEqual(re.lowPassReference(fs: 48000), 1292.5, accuracy: 0.1)
        XCTAssertEqual(re.highPassReference(fs: 48000), 715, accuracy: 0.1)
        for (a, b) in zip(img.lowPass + img.highPass, re.lowPass + re.highPass) {
            XCTAssertEqual(a.filter.q, b.filter.q, accuracy: 1e-3)
            XCTAssertEqual(a.filter.gainDB, b.filter.gainDB, accuracy: 0.01)
        }
        XCTAssertNoThrow(try re.selfTest())
    }

    func testSafetyLimits() throws {
        let img = try DSPImage(bytes: try makeSyntheticDSP())
        XCTAssertThrowsError(try img.patched(lowPassScale: 1, highPassScale: 0.8)) {
            XCTAssertEqual($0 as? PatchError, .tweeterRisk(0.8))
        }
        XCTAssertNoThrow(try img.patched(lowPassScale: 1, highPassScale: 0.8, acceptTweeterRisk: true))
        XCTAssertThrowsError(try img.patched(lowPassScale: 2.5, highPassScale: 1))
    }

    func testRejectsBadChecksum() throws {
        var d = try makeSyntheticDSP()
        d[0x275F] ^= 0x01
        XCTAssertThrowsError(try DSPImage(bytes: d))
    }

    func testRejectsNonDSP() {
        XCTAssertThrowsError(try DSPImage(bytes: makeSyntheticMCU())) {
            XCTAssertEqual($0 as? PatchError, .notDSPImage)
        }
    }
}

final class MCUImageTests: XCTestCase {
    func testStockCurveReproduced() throws {
        XCTAssertEqual(try MCUImage.curve(knee: 20, rate: 0.5), MCUImage.stockTable)
    }

    func testRecommendedCurve() throws {
        let c = try MCUImage.curve(knee: 24, rate: 1.0)
        XCTAssertEqual(Array(c[0...24]), Array(MCUImage.stockTable[0...24]))
        XCTAssertEqual(MCUImage.boostDB(c[33]), 9.0)
        XCTAssertEqual(MCUImage.boostDB(c[42]), 0.0)
        for (n, s) in zip(c, MCUImage.stockTable) { XCTAssertLessThanOrEqual(n, s) } // reduce-only
        XCTAssertEqual(zip(c, MCUImage.stockTable).filter { $0 != $1 }.count, 35)
    }

    func testPatchTouchesOnlyTable() throws {
        let img = try MCUImage(bytes: makeSyntheticMCU())
        XCTAssertEqual(img.tableOffset, 0xAF89)
        let (out, _) = try img.patched(knee: 24, rate: 1.0)
        let diff = (0..<out.count).filter { out[$0] != img.bytes[$0] }
        XCTAssertTrue(diff.allSatisfy { (0xAF89..<0xAF89 + 61).contains($0) })
        XCTAssertThrowsError(try MCUImage(bytes: out)) // patched file is no longer "stock"
    }

    func testInvalidParameters() {
        XCTAssertThrowsError(try MCUImage.curve(knee: 60, rate: 1))
        XCTAssertThrowsError(try MCUImage.curve(knee: 20, rate: 5))
        XCTAssertThrowsError(try MCUImage.curve(knee: 20, rate: 0.5, maxBoost: 22))
    }

    func testMaxBoostCap() throws {
        let c = try MCUImage.curve(knee: 20, rate: 0.5, maxBoost: 12)
        XCTAssertEqual(c.map { MCUImage.boostDB($0) }.max(), 12)
        XCTAssertEqual(Array(c[36...]), Array(MCUImage.stockTable[36...])) // below the cap: stock
    }

    func testShelfTableAndDynamicRange() throws {
        // stock shelf: index 40 = +20 dB below the 50 Hz corner, flat at index 0
        let w0 = 2 * Double.pi * 50 / 96000
        let top = Biquad(kind: .lowShelf, w0: w0, q: 1 / 2.0.squareRoot(), gain: pow(10, 20.0 / 20))
        XCTAssertEqual(top.magnitudeDB(at: 5, fs: 96000), 20, accuracy: 0.2)
        XCTAssertEqual(top.magnitudeDB(at: 5000, fs: 96000), 0, accuracy: 0.05)

        var d = makeSyntheticMCU()
        let shelf = try MCUImage.boostTableBytes(maxDB: 20)
        d.replaceSubrange(0xB58B..<(0xB58B + shelf.count), with: shelf)
        let img = try MCUImage(bytes: d)
        XCTAssertEqual(img.boostTableOffset, 0xB58B)
        let (out, table) = try img.patched(knee: 20, rate: 0.5, dynamicMax: 24)
        XCTAssertEqual(table, MCUImage.stockTable)                       // same curve, bigger range
        XCTAssertEqual(Array(out[0xB58B..<(0xB58B + shelf.count)]), try MCUImage.boostTableBytes(maxDB: 24))
        XCTAssertEqual(MCUImage.boostDB(40, dynamicMax: 24), 24)
        XCTAssertThrowsError(try img.patched(knee: 20, rate: 0.5, dynamicMax: 30))                      // standard: max 28
        XCTAssertNoThrow(try img.patched(knee: 20, rate: 0.5, dynamicMax: 30, limits: .expert))          // expert: max 36
        XCTAssertThrowsError(try img.patched(knee: 20, rate: 0.5, dynamicMax: 40, limits: .expert))
        // other shapes: peak at 60 Hz rewrites the table, entry 0 stays flat
        let pk = MCUImage.BoostShape(kind: .peak, frequencyNormalised: 60.0 / 96000, q: 0.8)
        let (pout, _) = try img.patched(knee: 20, rate: 0.5, shape: pk)
        let peakTop = try XCTUnwrap(Biquad.decodePeaking(stored: DSPImage.slot(pout, 0xB58B + 40 * 20)))
        XCTAssertEqual(peakTop.gainDB, 20, accuracy: 0.05)
        XCTAssertEqual(peakTop.frequency(fs: 96000), 60, accuracy: 0.2)
        XCTAssertThrowsError(try img.patched(knee: 20, rate: 0.5,
                                             shape: MCUImage.BoostShape(kind: .peak, frequencyNormalised: 300.0 / 96000, q: 0.8)))
        XCTAssertThrowsError(try MCUImage(bytes: makeSyntheticMCU()).patched(knee: 20, rate: 0.5, dynamicMax: 22)) // no shelf table
    }
}

final class LevelAndEQTests: XCTestCase {
    func testPeakingRoundTrip() throws {
        let p = Biquad.peaking(w0: 2 * .pi * 1900 / 96000, q: 3, gainDB: 3.6)
        let back = try XCTUnwrap(Biquad.decodePeaking(stored: p.storedCoefficients))
        XCTAssertEqual(back.frequency(fs: 96000), 1900, accuracy: 1e-6)
        XCTAssertEqual(back.q, 3, accuracy: 1e-9)
        XCTAssertEqual(back.gainDB, 3.6, accuracy: 1e-9)
        XCTAssertEqual(p.magnitudeDB(at: 1900, fs: 96000), 3.6, accuracy: 1e-6)
        XCTAssertNil(Biquad.decode(stored: p.storedCoefficients)) // not mistaken for LP/HP
    }

    func testDetectsBoostAndEQ() throws {
        let img = try DSPImage(bytes: try makeSyntheticDSP())
        XCTAssertEqual(img.bassBoost?.offset, 0x019C)
        XCTAssertEqual(img.bassBoost?.filter.gainDB ?? 0, 8, accuracy: 0.01)
        XCTAssertEqual(img.eqSections.map(\.offset), [0x0448, 0x045C])
        XCTAssertNoThrow(try img.selfTest())
    }

    func testLevelsPolarityEQ() throws {
        let img = try DSPImage(bytes: try makeSyntheticDSP())
        var e = DSPImage.Edits()
        e.subLevelDB = -3
        e.subInverted = true
        e.tweeterLevelDB = -1.5
        e.bassBoostDB = 4
        e.eq[0x045C] = DSPImage.EQEdit(gainDB: 0)
        e.eq[0x0448] = DSPImage.EQEdit(gainDB: -1, w0: 2 * .pi * 2000 / 96000, q: 4)
        let (out, changes) = try img.patched(e)
        XCTAssertEqual(changes.map(\.offset).sorted(), [0x019C, 0x01C8, 0x0448, 0x045C, 0x0ABC])
        let re = try DSPImage(bytes: out)
        let sub = try XCTUnwrap(re.subLowPass.first?.filter)
        XCTAssertTrue(sub.isInverted)
        XCTAssertEqual(sub.gainDB, -3, accuracy: 0.05)
        XCTAssertEqual(re.subLowPass.count, 2)
        XCTAssertEqual(re.tweeterLevelSection?.filter.gainDB ?? 0, 3 - 1.5, accuracy: 0.01)
        XCTAssertEqual(re.bassBoost?.filter.gainDB ?? 0, 4, accuracy: 0.01)
        XCTAssertEqual(re.eqSections.map(\.offset), [0x0448])          // 0x045C is flat now
        XCTAssertEqual(re.eqSections[0].filter.frequency(fs: 96000), 2000, accuracy: 0.1)
        XCTAssertNoThrow(try re.selfTest())
    }

    func testQAndSlope() throws {
        let img = try DSPImage(bytes: try makeSyntheticDSP())
        var e = DSPImage.Edits(subQ: 0.5, subSlope12: true, mainHighPassQ: 0.5, alwaysHighPassQ: 0.6)
        e.subInverted = true
        let (out, changes) = try img.patched(e)
        XCTAssertEqual(changes.map(\.offset).sorted(), [0x01B0, 0x01C8, 0x01DC, 0x07B0])
        XCTAssertEqual(Array(out[0x01DC..<0x01F0]), [0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        let re = try DSPImage(bytes: out)
        XCTAssertEqual(re.subLowPass.count, 1)                       // second section is now a pass-through
        XCTAssertEqual(re.subLowPass[0].filter.q, 0.5, accuracy: 0.01)
        XCTAssertTrue(re.subLowPass[0].filter.isInverted)
        XCTAssertEqual(re.mainHighPass.first?.filter.q ?? 0, 0.5, accuracy: 0.01)
        XCTAssertEqual(re.alwaysHighPass.first?.filter.q ?? 0, 0.6, accuracy: 0.01)
        XCTAssertNotNil(img.issue(for: DSPImage.Edits(mainHighPassQ: 1.0)))           // bump: needs consent
        XCTAssertNil(img.issue(for: DSPImage.Edits(mainHighPassQ: 1.0), acceptWooferRisk: true))
        XCTAssertNotNil(img.issue(for: DSPImage.Edits(subQ: 1.2)))
    }

    func testExpertLimitsAndStability() throws {
        let img = try DSPImage(bytes: try makeSyntheticDSP())
        XCTAssertNotNil(img.issue(for: DSPImage.Edits(subLevelDB: 10)))
        XCTAssertNil(img.issue(for: DSPImage.Edits(subLevelDB: 10), limits: .expert))
        XCTAssertNotNil(img.issue(for: DSPImage.Edits(eq: [0x045C: .init(gainDB: 10)])))
        XCTAssertNil(img.issue(for: DSPImage.Edits(eq: [0x045C: .init(gainDB: 10)]), limits: .expert))
        XCTAssertNotNil(img.issue(for: DSPImage.Edits(bassBoostDB: 16), acceptWooferRisk: true))
        XCTAssertNil(img.issue(for: DSPImage.Edits(bassBoostDB: 16), acceptWooferRisk: true, limits: .expert))
        XCTAssertNoThrow(try img.patched(DSPImage.Edits(bassBoostDB: 16), acceptWooferRisk: true, limits: .expert))
        // stability helper
        XCTAssertTrue(Biquad.isStable(stored: Biquad(kind: .highPass, w0: 0.01, q: 0.7, gain: 1).storedCoefficients))
        XCTAssertFalse(Biquad.isStable(stored: [0, 0, 1, -1.01, 0]))
        XCTAssertFalse(Biquad.isStable(stored: [0, 0, 1, -0.5, 1.6]))
    }

    func testComplexResponseMatchesMagnitude() {
        let f = Biquad(kind: .lowPass, w0: 2 * .pi * 120 / 96000, q: 0.71, gain: 1)
        let r = f.response(at: 120, fs: 96000)
        XCTAssertEqual(10 * log10(r.re * r.re + r.im * r.im), f.magnitudeDB(at: 120, fs: 96000), accuracy: 1e-9)
    }

    func testLevelLimits() throws {
        let img = try DSPImage(bytes: try makeSyntheticDSP())
        XCTAssertNotNil(img.issue(for: DSPImage.Edits(subLevelDB: 8)))
        XCTAssertNotNil(img.issue(for: DSPImage.Edits(tweeterLevelDB: 4)))
        XCTAssertNotNil(img.issue(for: DSPImage.Edits(bassBoostDB: 10)))         // above stock: needs consent
        XCTAssertNil(img.issue(for: DSPImage.Edits(bassBoostDB: 10), acceptWooferRisk: true))
        XCTAssertNotNil(img.issue(for: DSPImage.Edits(bassBoostDB: 14), acceptWooferRisk: true))
        XCTAssertNotNil(img.issue(for: DSPImage.Edits(eq: [0x045C: .init(gainDB: 9)])))
        XCTAssertNotNil(img.issue(for: DSPImage.Edits(eq: [0x0123: .init(gainDB: 0)])))
        XCTAssertNil(img.issue(for: DSPImage.Edits(subLevelDB: -12, tweeterLevelDB: 3, bassBoostDB: 0, eqFlat: true)))
    }
}

final class SHA256Tests: XCTestCase {
    func testKnownVector() {
        XCTAssertEqual(SHA256.hex(Array("abc".utf8)),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(SHA256.hex([]), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    }
}

/// Optional: restoring patched real firmware files and reading their settings back.
final class RestoreRealFirmwareTests: XCTestCase {
    func testRestoreAndDetect() throws {
        guard let dir = ProcessInfo.processInfo.environment["FIVES_FW_DIR"] else { throw XCTSkip("FIVES_FW_DIR not set") }
        let base = URL(fileURLWithPath: dir)
        func load(_ n: String) throws -> [UInt8] { [UInt8](try Data(contentsOf: base.appendingPathComponent(n))) }
        let original = try load("DSPTFV03.bin")
        let originalMCU = try load("MCUTFV03.bin")

        // untouched files are recognised and unchanged
        let r0 = try XCTUnwrap(Factory.restoreDSP(bytes: original, nameHint: "DSPTFV03.bin"))
        XCTAssertEqual(r0.image.bytes, original)
        XCTAssertFalse(r0.wasModified)

        for name in ["DSPTFV03_scale1.1", "DSPTFV03_sub100", "DSPTFV03_sub120_always", "DSPTFV03_levels_eq",
                     "DSPTFV03_eqflat", "DSPTFV03_q06", "DSPTFV03_lr2", "DSPTFV03_fixed10_60"] {
            let r = try XCTUnwrap(Factory.restoreDSP(bytes: try load("expected/\(name).bin"), nameHint: "DSPTFV03.bin"), name)
            XCTAssertEqual(r.image.bytes, original, name)     // exact factory file back
            XCTAssertTrue(r.wasModified, name)
        }

        let fs = 96000.0
        let a = Factory.detect(loaded: try load("expected/DSPTFV03_sub120_always.bin"), factory: r0.image, fs: fs)
        XCTAssertEqual(a.subLowPassScale * r0.image.subReference(fs: fs), 120, accuracy: 0.1)
        XCTAssertEqual(a.mainHighPassScale * r0.image.reference(.mainHighPass, fs: fs), 120, accuracy: 0.1)
        XCTAssertEqual(a.alwaysHighPassScale * r0.image.reference(.alwaysHighPass, fs: fs), 120, accuracy: 0.2)

        let l = Factory.detect(loaded: try load("expected/DSPTFV03_levels_eq.bin"), factory: r0.image, fs: fs)
        XCTAssertEqual(l.subLevelDB, -3, accuracy: 0.05)
        XCTAssertTrue(l.subInverted)
        XCTAssertEqual(l.tweeterLevelDB, -1.5, accuracy: 0.02)
        XCTAssertEqual(l.bassBoostDB ?? 0, 4, accuracy: 0.02)
        XCTAssertEqual(l.eq[0x045C]?.gainDB ?? 9, 0, accuracy: 0.02)
        XCTAssertEqual(l.eq[0x0A94]?.frequency(fs: fs) ?? 0, 1900, accuracy: 0.5)
        XCTAssertEqual(l.eq[0x0A94]?.q ?? 0, 2, accuracy: 0.01)

        let q = Factory.detect(loaded: try load("expected/DSPTFV03_lr2.bin"), factory: r0.image, fs: fs)
        XCTAssertTrue(q.subSlope12)
        XCTAssertEqual(q.subQ ?? 0, 0.5, accuracy: 0.01)
        XCTAssertEqual(q.mainHighPassQ ?? 0, 0.5, accuracy: 0.01)

        // MCU
        let m0 = try XCTUnwrap(Factory.restoreMCU(bytes: originalMCU))
        XCTAssertFalse(m0.wasModified)
        XCTAssertEqual(m0.image.bytes, originalMCU)
        let mk = try XCTUnwrap(Factory.restoreMCU(bytes: try load("expected/MCUTFV03_k24_r1.bin")))
        XCTAssertEqual(mk.image.bytes, originalMCU)
        let dk = Factory.detectDynamic(mk)
        XCTAssertTrue(dk.curveMatched)
        XCTAssertEqual(dk.knee, 24); XCTAssertEqual(dk.rate, 1.0)

        let dm = Factory.detectDynamic(try XCTUnwrap(Factory.restoreMCU(bytes: try load("expected/MCUTFV03_match.bin"))))
        XCTAssertEqual(dm.shape.kind, .shelf)
        XCTAssertEqual(dm.shape.frequencyNormalised * 96000, 66, accuracy: 1e-6)
        XCTAssertEqual(dm.shape.q, 0.75, accuracy: 1e-9)
        XCTAssertEqual(dm.dynamicMax, 25.5, accuracy: 1e-9)

        let dp = Factory.detectDynamic(try XCTUnwrap(Factory.restoreMCU(bytes: try load("expected/MCUTFV03_peak60.bin"))))
        XCTAssertEqual(dp.shape.kind, .peak)
        XCTAssertEqual(dp.shape.frequencyNormalised * 96000, 60, accuracy: 1e-6)

        let dc = Factory.detectDynamic(try XCTUnwrap(Factory.restoreMCU(bytes: try load("expected/MCUTFV03_max12.bin"))))
        XCTAssertEqual(dc.maxBoost ?? 0, 12, accuracy: 1e-9)
        XCTAssertTrue(dc.curveMatched)

        // extra bands: Swift output == CLI output, restore gives the original back, detection reads them
        let mcu = try MCUImage(bytes: originalMCU)
        XCTAssertTrue(mcu.supportsToneBands)
        let bands = MCUImage.ToneBands(band1: Biquad.peaking(w0: 2 * .pi * 194 / 96000, q: 6.5, gainDB: -7),
                                       band2: Biquad.peaking(w0: 2 * .pi * 271 / 96000, q: 9, gainDB: -4))
        var three = bands
        three.band3 = Biquad.peaking(w0: 2 * .pi * 3000 / 96000, q: 1, gainDB: -2)
        for (b0, all, file) in [(bands, false, "MCUTFV03_bands.bin"), (bands, true, "MCUTFV03_bands_all.bin"),
                                (three, false, "MCUTFV03_bands3.bin"), (three, true, "MCUTFV03_bands3_all.bin")] {
            var b = b0; b.allPositions = all
            let (out, _) = try mcu.patched(knee: 20, rate: 0.5, toneBands: b)
            XCTAssertTrue(out == (try load("expected/\(file)")), file)
            // only the tone tables may differ from the original
            let changed = (0..<out.count).filter { out[$0] != originalMCU[$0] }
            XCTAssertTrue(changed.allSatisfy { (0xB9C7..<(0xB9C7 + 320)).contains($0) || (0xBB07..<(0xBB07 + 340)).contains($0)
                || (0xBC5B..<(0xBC5B + 340)).contains($0) }, file)
            let rr = try XCTUnwrap(Factory.restoreMCU(bytes: out))
            XCTAssertEqual(rr.image.bytes, originalMCU)
            let det = Factory.detectDynamic(rr)
            XCTAssertEqual(det.toneBands.band1?.frequency(fs: 96000) ?? 0, 194, accuracy: 0.1)
            XCTAssertEqual(det.toneBands.band2?.gainDB ?? 0, -4, accuracy: 0.01)
            XCTAssertEqual(det.toneBands.allPositions, all)
            XCTAssertEqual(det.toneBands.band3 != nil, b0.band3 != nil)
        }
    }
}

/// Optional: byte-for-byte parity with the Python reference tool on real firmware.
/// Set FIVES_FW_DIR to a folder containing DSPTFV03.bin, MCUTFV03.bin and the Python
/// outputs expected/DSPTFV03_scale1.1.bin (`--fs 48000 patch --scale 1.1`),
/// expected/DSPTFV03_sub100.bin (`patch --sub-xover 100`) and
/// expected/MCUTFV03_k24_r1.bin (`dynbass --knee 24 --rate 1.0`).
final class RealFirmwareParityTests: XCTestCase {
    func testParityWithPython() throws {
        guard let dir = ProcessInfo.processInfo.environment["FIVES_FW_DIR"] else {
            throw XCTSkip("FIVES_FW_DIR not set")
        }
        let base = URL(fileURLWithPath: dir)
        let dsp = try DSPImage(contentsOf: base.appendingPathComponent("DSPTFV03.bin"))
        let (dout, _) = try dsp.patched(lowPassScale: 1.1, highPassScale: 1.1)
        let dexp = [UInt8](try Data(contentsOf: base.appendingPathComponent("expected/DSPTFV03_scale1.1.bin")))
        XCTAssertEqual(dout, dexp)

        let k = 100.0 / dsp.subReference(fs: 96000)
        let (sout, _) = try dsp.patched(DSPImage.Scales(subLowPass: k, mainHighPass: k))
        let sexp = [UInt8](try Data(contentsOf: base.appendingPathComponent("expected/DSPTFV03_sub100.bin")))
        XCTAssertEqual(sout, sexp)

        // --sub-xover 120 --speaker-hp-always
        let k120 = 120.0 / dsp.subReference(fs: 96000)
        let aTarget = dsp.reference(.mainHighPass, fs: 96000) * k120
        let (aout, _) = try dsp.patched(DSPImage.Scales(subLowPass: k120, mainHighPass: k120,
                                                        alwaysHighPass: aTarget / dsp.reference(.alwaysHighPass, fs: 96000)))
        let aexp = [UInt8](try Data(contentsOf: base.appendingPathComponent("expected/DSPTFV03_sub120_always.bin")))
        XCTAssertEqual(aout, aexp)

        // --sub-level -3 --sub-invert --tweeter-level -1.5 --bass-boost 4 --eq 0x045c:0 --eq 0x0a94:1.5:1900:2
        var e = DSPImage.Edits(subLevelDB: -3, subInverted: true, tweeterLevelDB: -1.5, bassBoostDB: 4)
        e.eq[0x045C] = DSPImage.EQEdit(gainDB: 0)
        e.eq[0x0A94] = DSPImage.EQEdit(gainDB: 1.5, w0: 2 * .pi * 1900 / 96000, q: 2)
        let (lout, _) = try dsp.patched(e)
        let lexp = [UInt8](try Data(contentsOf: base.appendingPathComponent("expected/DSPTFV03_levels_eq.bin")))
        XCTAssertEqual(lout, lexp)

        // --sub-xover 120 --main-hp-q 0.6
        let k120b = 120.0 / dsp.subReference(fs: 96000)
        let (qout, _) = try dsp.patched(DSPImage.Edits(scales: DSPImage.Scales(subLowPass: k120b, mainHighPass: k120b),
                                                       mainHighPassQ: 0.6))
        let qexp = [UInt8](try Data(contentsOf: base.appendingPathComponent("expected/DSPTFV03_q06.bin")))
        XCTAssertEqual(qout, qexp)

        // --sub-xover 100 --sub-slope 12 --sub-q 0.5 --main-hp-q 0.5 --sub-invert
        let k100 = 100.0 / dsp.subReference(fs: 96000)
        let (lr2, _) = try dsp.patched(DSPImage.Edits(scales: DSPImage.Scales(subLowPass: k100, mainHighPass: k100),
                                                      subInverted: true, subQ: 0.5, subSlope12: true, mainHighPassQ: 0.5))
        let lr2exp = [UInt8](try Data(contentsOf: base.appendingPathComponent("expected/DSPTFV03_lr2.bin")))
        XCTAssertEqual(lr2, lr2exp)

        // --bass-boost 10 --bass-boost-freq 60 --bass-boost-q 0.9 --i-accept-woofer-risk
        var fb = DSPImage.Edits(bassBoostDB: 10)
        fb.bassBoostW0 = 2 * .pi * 60 / 96000
        fb.bassBoostQ = 0.9
        let (fbout, _) = try dsp.patched(fb, acceptWooferRisk: true)
        let fbexp = [UInt8](try Data(contentsOf: base.appendingPathComponent("expected/DSPTFV03_fixed10_60.bin")))
        XCTAssertEqual(fbout, fbexp)

        // --eq-flat
        let (fout, _) = try dsp.patched(DSPImage.Edits(eqFlat: true))
        let fexp = [UInt8](try Data(contentsOf: base.appendingPathComponent("expected/DSPTFV03_eqflat.bin")))
        XCTAssertEqual(fout, fexp)

        let mcu = try MCUImage(contentsOf: base.appendingPathComponent("MCUTFV03.bin"))
        let (mout, _) = try mcu.patched(knee: 24, rate: 1.0)
        let mexp = [UInt8](try Data(contentsOf: base.appendingPathComponent("expected/MCUTFV03_k24_r1.bin")))
        XCTAssertEqual(mout, mexp)

        // dynbass --max-boost 12
        let (cout, _) = try mcu.patched(knee: 20, rate: 0.5, maxBoost: 12)
        let cexp = [UInt8](try Data(contentsOf: base.appendingPathComponent("expected/MCUTFV03_max12.bin")))
        XCTAssertEqual(cout, cexp)

        // dynbass --dyn-max 24 --knee 24 --rate 1.0 --i-reduced-fixed-boost
        XCTAssertNotNil(mcu.boostTableOffset)
        let (rout, _) = try mcu.patched(knee: 24, rate: 1.0, dynamicMax: 24)
        let rexp = [UInt8](try Data(contentsOf: base.appendingPathComponent("expected/MCUTFV03_dyn24.bin")))
        XCTAssertEqual(rout, rexp)

        // dynbass --dyn-type peak --dyn-freq 60 --dyn-q 0.8
        let peak = MCUImage.BoostShape(kind: .peak, frequencyNormalised: 60.0 / 96000, q: 0.8)
        let (pout, _) = try mcu.patched(knee: 20, rate: 0.5, shape: peak)
        let pexp = [UInt8](try Data(contentsOf: base.appendingPathComponent("expected/MCUTFV03_peak60.bin")))
        XCTAssertEqual(pout, pexp)

        // dynbass --dyn-type shelf --dyn-freq 70 --dyn-max 24 --i-accept-woofer-risk
        let shelf70 = MCUImage.BoostShape(kind: .shelf, frequencyNormalised: 70.0 / 96000, q: 1 / 2.0.squareRoot())
        let (sout2, _) = try mcu.patched(knee: 20, rate: 0.5, dynamicMax: 24, shape: shelf70)
        let sexp2 = [UInt8](try Data(contentsOf: base.appendingPathComponent("expected/MCUTFV03_shelf70_24.bin")))
        XCTAssertEqual(sout2, sexp2)

        // dynbass --dyn-freq 66 --dyn-q 0.75 --dyn-max 25.5 --i-reduced-fixed-boost  ("match stock")
        let match = MCUImage.BoostShape(kind: .shelf, frequencyNormalised: 66.0 / 96000, q: 0.75)
        let (mout2, _) = try mcu.patched(knee: 20, rate: 0.5, dynamicMax: 25.5, shape: match)
        let mexp2 = [UInt8](try Data(contentsOf: base.appendingPathComponent("expected/MCUTFV03_match.bin")))
        XCTAssertEqual(mout2, mexp2)

        // expert: dynbass --expert --dyn-max 32 --dyn-type peak --dyn-freq 45 --dyn-q 3 --i-accept-woofer-risk
        let pk3 = MCUImage.BoostShape(kind: .peak, frequencyNormalised: 45.0 / 96000, q: 3)
        let (eout, _) = try mcu.patched(knee: 20, rate: 0.5, dynamicMax: 32, shape: pk3, limits: .expert)
        let eexp = [UInt8](try Data(contentsOf: base.appendingPathComponent("expected/MCUTFV03_expert.bin")))
        XCTAssertEqual(eout, eexp)
    }
}
