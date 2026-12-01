# XoverLab for macOS

A native SwiftUI app for macOS 14 (Sonoma) or later. On first launch it shows the
[disclaimer](../DISCLAIMER.md), which has to be accepted; it stays available under
**Help → Disclaimer & Supported Models**. It does the same as
`cli/xoverlab.py`, with no Python needed.

- **Firmware:** drop the Klipsch update folder (or individual `.bin` files). The app
  detects `DSPTFV*` and `MCUTFV*`/`FIVESMCU`, validates the checksum and runs the self-test.
- **Sub-Out:** move the sub-out low-pass and the speakers' high-pass (stock 80 Hz),
  linked or separate, with presets (60/80/100/120 Hz). The speaker high-pass switches on
  automatically when a sub is plugged in (and with Dynamic Bass on). Slope & Q with presets
  chosen from the summed response, optional 12 dB/oct sub slope, and separate control of the
  always-on woofer protection high-pass (frequency and Q). The chart shows speakers, sub and
  their phase-correct sum.
- **Woofer / Tweeter** (locked unless Expert mode is on; leave at stock): sliders and number fields for the woofer low-pass and tweeter
  high-pass (linked or separate), a 48/96 kHz toggle, and a live frequency-response
  chart of stock vs new.
- **Extra correction bands:** three extra peaking filters (frequency, gain, Q) that replace the
  bass/mid/treble tone-control filters, active always or only at position 0.
- **Levels & EQ:** sub-out level and polarity, tweeter level, fixed bass boost
  (reduce-only), and Klipsch's tonal EQ (gain/frequency/Q per filter, or flatten all)
  with a response chart.
- **Dynamic Bass:** boost shape (dynamic boost as shelf or peak with frequency and Q; fixed
  boost frequency and Q), "More dynamic, less fixed" (fixed boost down, dynamic range up to 24 dB),
  presets (Stock / Gentle / Recommended / Strong), knee, roll-off and maximum-boost sliders,
  and charts of the total boost at 30 Hz per volume step.
- **Export:** **Prepare USB Stick** writes the complete update package (every original
  file, with the patched ones swapped in) plus `XoverLab-changes.txt`. It doesn't format the
  stick: format it as FAT32 in Disk Utility first (the app shows how and refuses a non-FAT drive).
- **Presets:** save and load all settings as a JSON file; reset everything to stock.
- **Loading already-patched files:** the app recognises patched DSPTFV02/03 and MCUTFV02/03
  files (by a fingerprint of everything XoverLab never changes), restores the exact factory
  values internally and loads the changes it finds into the settings. Exports always start from
  the factory files, so nothing is patched twice.
- **Expert mode** (sidebar): much looser limits, with a confirmation; filter validity and
  stability are always checked.
- **Wide screens:** on a wide window (e.g. 21:9) settings and charts sit side by side, each
  scrolling on its own; on narrower windows everything is stacked.

## Download

A ready-to-use universal build (Apple silicon + Intel) is attached to the
[**Latest build** release](https://github.com/coffeec0der/XoverLab/releases/tag/latest).
GitHub Actions rebuilds it on every push. Download `XoverLab-macOS.zip`,
unzip it and move the app to Applications.

The app is not notarized. The first time you open it, macOS blocks it: go to
**System Settings → Privacy & Security** and click **Open Anyway**, or run
`xattr -dr com.apple.quarantine "/Applications/XoverLab.app"`.

## Build and run

Requirements: macOS 14+, and Xcode 15+ or the Swift 5.9+ command-line tools.

```bash
cd macos

# run directly
swift run XoverLab

# or build a double-clickable app bundle -> macos/build/XoverLab.app
./scripts/build-app.sh
./scripts/build-app.sh --universal   # Apple silicon + Intel (needs full Xcode)
```

You can also open `macos/Package.swift` in Xcode and run the **XoverLab** scheme.

The bundle is ad-hoc signed, not notarized (see Download above for how to open it).

## Layout

| Path | Purpose |
|---|---|
| `Sources/XoverCore/` | Firmware parsing and patching (platform-independent, also builds on Linux) |
| `Sources/XoverLab/` | SwiftUI app (macOS only) |
| `Tests/XoverCoreTests/` | Unit tests on synthetic images, plus an optional real-firmware parity test |

## Tests

```bash
cd macos && swift test
```

The tests build synthetic DSP and MCU images, so no Klipsch files are needed.
To also check byte-for-byte parity with the Python tool on real firmware, set
`FIVES_FW_DIR` to a folder containing `DSPTFV03.bin`, `MCUTFV03.bin` and the
Python outputs `expected/DSPTFV03_scale1.1.bin` (`patch --scale 1.1`) and
`expected/MCUTFV03_k24_r1.bin` (`dynbass --knee 24 --rate 1.0`), plus the other
`expected/*.bin` files named in `Tests/XoverCoreTests/XoverCoreTests.swift`.
