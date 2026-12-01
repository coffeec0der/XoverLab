import Foundation

// Generated from the factory update files (DSPTFV02/03, MCUTFV02/03). Contains no firmware: only the
// coefficients of the user-adjustable filter slots (so a patched file can be restored to factory
// values) and SHA-256 fingerprints of everything XoverLab never changes.
enum FactoryReference {
    struct DSP {
        let name: String
        let size: Int
        let checksumOffset: Int
        /// SHA-256 of the image with all adjustable slots and the checksum zeroed.
        let fixedPartHash: String
        /// Factory coefficients (raw 8.24 words B2 B1 B0 A2 A1) per adjustable slot.
        let slots: [Int: [Int32]]
    }

    struct MCU {
        let name: String
        let size: Int
        let tableOffset: Int
        let boostTableOffset: Int
        let bassToneOffset: Int
        let midToneOffset: Int
        let trebleToneOffset: Int
        /// SHA-256 of the file with the dynamic-bass table, boost filters and tone tables zeroed.
        let fixedPartHash: String
    }

    static let dspSlotOffsets: [Int] = [0x019C, 0x01B0, 0x01C8, 0x01DC, 0x0448, 0x045C, 0x049C, 0x04B0, 0x07B0, 0x0A30, 0x0A44, 0x0A80, 0x0A94, 0x0ABC, 0x0AE4]

    static let dsp: [DSP] = [
        DSP(name: "DSPTFV02", size: 10240, checksumOffset: 0x275C, fixedPartHash: "43ca14264d33bc1d5153a0ecfa0a3274fbda0aa73bc97ddb2c321eff301181b3", slots: [
            0x019C: [16680051, -33498982, 16819046, -16721881, 33498982],
            0x01B0: [16715466, -33430932, 16715466, -16653945, 33430703],
            0x01C8: [115, 229, 115, -16653945, 33430703],
            0x01DC: [115, 229, 115, -16653945, 33430703],
            0x0448: [16209639, -32611323, 16712158, -16144581, 32611323],
            0x045C: [10616961, -20994960, 17307817, -11147562, 20994960],
            0x049C: [16586899, -33278784, 16744672, -16554355, 33278784],
            0x04B0: [66463, 132925, 66463, -11412799, 27924165],
            0x07B0: [16745873, -33491745, 16745873, -16714587, 33491688],
            0x0A30: [15348356, -30696713, 15348356, -15742658, 32511341],
            0x0A44: [14740799, -30387464, 16718619, -14682202, 30387464],
            0x0A80: [15693249, -30533432, 16214102, -15130135, 30533432],
            0x0A94: [15708842, -32421208, 16869238, -15800864, 32421208],
            0x0ABC: [23810902, -47621803, 23810902, -13333268, 29984169],
            0x0AE4: [210173, 420346, 210173, -11412799, 27924165],
        ]),
        DSP(name: "DSPTFV03", size: 10240, checksumOffset: 0x275C, fixedPartHash: "43ca14264d33bc1d5153a0ecfa0a3274fbda0aa73bc97ddb2c321eff301181b3", slots: [
            0x019C: [16680051, -33498982, 16819046, -16721881, 33498982],
            0x01B0: [16715466, -33430932, 16715466, -16653945, 33430703],
            0x01C8: [115, 229, 115, -16653945, 33430703],
            0x01DC: [115, 229, 115, -16653945, 33430703],
            0x0448: [16490727, -32921675, 16744378, -16457888, 32921675],
            0x045C: [11922705, -21996097, 17333656, -12479145, 21996097],
            0x049C: [16607444, -33295179, 16748185, -16578413, 33295179],
            0x04B0: [15683336, -30393691, 16413743, -15319863, 30393691],
            0x07B0: [16739650, -33479301, 16739650, -16702174, 33479211],
            0x0A30: [16242856, -32485712, 16242856, -15714063, 32480145],
            0x0A44: [14740799, -30387464, 16718619, -14682202, 30387464],
            0x0A80: [91160, 182319, 91160, -10752159, 27204391],
            0x0A94: [16080327, -32745100, 16919602, -16222713, 32745100],
            0x0ABC: [21331485, -42662970, 21331485, -13480583, 30148341],
            0x0AE4: [256923, 513846, 256923, -10752159, 27204391],
        ]),
    ]

    static let mcu: [MCU] = [
        MCU(name: "MCUTFV02", size: 49208, tableOffset: 0x0AFA1, boostTableOffset: 0x0B5A3, bassToneOffset: 0x0B9DF, midToneOffset: 0x0BB1F, trebleToneOffset: 0x0BC73, fixedPartHash: "3fb0ec99a3bdf4e2cce8f614ffb1c41f9733a4956d1b85dcac1ceac2a9b2ebc7"),
        MCU(name: "MCUTFV03", size: 49184, tableOffset: 0x0AF89, boostTableOffset: 0x0B58B, bassToneOffset: 0x0B9C7, midToneOffset: 0x0BB07, trebleToneOffset: 0x0BC5B, fixedPartHash: "4c83e639b3b3ff3b04749c744e2c1c4c19544d1d076c036ef6d5834255814e61"),
    ]
}
