import Charts
import XoverCore
import SwiftUI

/// Sub-out level and polarity, tweeter level, fixed bass boost and Klipsch's tonal EQ.
struct LevelsEQView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        if let dsp = model.dsp?.image {
            PaneLayout {
                Toggle("Include level and EQ changes in export", isOn: $model.levelsEnabled)
                    .toggleStyle(.switch)

                Card(title: "Levels", systemImage: "slider.vertical.3") {
                    if dsp.hasSubCrossover {
                        levelRow("Sub-out level", value: $model.subLevelDB,
                                 range: model.limits.subLevel,
                                 help: "Sub-out relative to the speakers. Turn down if the sub gets too loud with Dynamic Bass on.")
                        Toggle(isOn: $model.subInverted) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Invert sub polarity (180°)")
                                Text("Try both settings while sitting in your listening position: keep the one with more bass around the crossover frequency.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Divider()
                    }
                    if dsp.tweeterLevelSection != nil {
                        levelRow("Tweeter level", value: $model.tweeterLevelDB,
                                 range: model.limits.tweeterLevel,
                                 help: "Treble above the woofer/tweeter crossover. Small steps (1–2 dB) make a clear difference.")
                    }
                    if let boost = dsp.bassBoost {
                        Divider()
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Fixed bass boost (Dynamic Bass on)").font(.subheadline.bold())
                                Spacer()
                                Text(String(format: "%+.1f dB (stock %+.1f dB at %.0f Hz)", model.bassBoostDB,
                                            boost.filter.gainDB, boost.filter.frequency(fs: model.sampleRate)))
                                    .monospacedDigit().foregroundStyle(.secondary)
                            }
                            Slider(value: $model.bassBoostDB, in: model.limits.bassBoost, step: 0.5)
                            Text("Peaking boost of the Dynamic Bass mode, at every volume, on top of the volume-dependent boost; it feeds the speakers and the sub. Above stock needs the woofer-risk confirmation. Frequency and Q: Dynamic Bass → Boost shape.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }

                Card(title: "Factory tonal EQ", systemImage: "waveform.path.ecg") {
                    Text("The speaker's built-in voicing filters. Cuts are safe; boosts are limited to +6 dB.")
                        .font(.callout).foregroundStyle(.secondary)
                    if model.eqBands.isEmpty {
                        Text("No EQ filters found in this image.").foregroundStyle(.secondary)
                    }
                    ForEach($model.eqBands) { $band in
                        eqRow($band)
                        Divider()
                    }
                    HStack {
                        Button("Flatten all (0 dB)") { model.flattenEQ() }
                        Button("Reset levels & EQ") { model.resetLevels() }
                    }
                }

                extraBandsCard

                if let issue = model.levelsIssue {
                    Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            } charts: {
                Card(title: "Factory tonal EQ response", systemImage: "chart.xyaxis.line") {
                    if model.eqBands.isEmpty {
                        Text("No EQ filters found in this image.").foregroundStyle(.secondary)
                    } else {
                        eqChart(dsp).frame(height: 260)
                        Text("Combined response of the EQ filters only (not the crossovers or the drivers).")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } else {
            ContentUnavailableView("No DSP image loaded", systemImage: "slider.vertical.3",
                                   description: Text("Load DSPTFV02.bin or DSPTFV03.bin on the Firmware page."))
        }
    }

    private func levelRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, help: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.subheadline.bold())
                Spacer()
                Text(String(format: "%+.1f dB", value.wrappedValue)).monospacedDigit()
                Button("0") { value.wrappedValue = 0 }.buttonStyle(.borderless)
            }
            Slider(value: value, in: range, step: 0.5) {
                EmptyView()
            } minimumValueLabel: {
                Text(String(format: "%+.0f", range.lowerBound)).font(.caption)
            } maximumValueLabel: {
                Text(String(format: "%+.0f", range.upperBound)).font(.caption)
            }
            Text(help).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func eqRow(_ band: Binding<EQBand>) -> some View {
        let b = band.wrappedValue
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(String(format: "0x%04X", b.offset)).font(.caption.monospaced()).foregroundStyle(.secondary)
                Text(String(format: "stock: %.0f Hz, Q %.1f, %+.1f dB", b.stockFrequency, b.stockQ, b.stockGainDB))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if b.changed {
                    Button("Reset") {
                        band.wrappedValue.gainDB = b.stockGainDB
                        band.wrappedValue.frequency = b.stockFrequency
                        band.wrappedValue.q = b.stockQ
                    }
                    .buttonStyle(.borderless)
                }
            }
            HStack(spacing: 12) {
                Text(String(format: "%+.1f dB", b.gainDB)).monospacedDigit().frame(width: 64, alignment: .leading)
                Slider(value: band.gainDB, in: model.limits.eqGain, step: 0.5)
                TextField("Hz", value: band.frequency, format: .number.precision(.fractionLength(0)))
                    .frame(width: 70).multilineTextAlignment(.trailing)
                Text("Hz")
                TextField("Q", value: band.q, format: .number.precision(.fractionLength(1)))
                    .frame(width: 50).multilineTextAlignment(.trailing)
                Text("Q")
            }
        }
    }

    // MARK: extra correction bands

    private var extraBandsCard: some View {
        @Bindable var model = model
        return Card(title: "Extra correction bands", systemImage: "plus.forwardslash.minus") {
            Text("Three extra peaking filters for room or furniture resonances (e.g. a table). They replace the bass, mid and treble tone-control filters of the Klipsch app (stored in the MCU file), which sit in the full signal path.")
                .font(.callout).foregroundStyle(.secondary)
            Picker("When active", selection: $model.extraBandsAllPositions) {
                Text("Always (the replaced tone controls stop working)").tag(true)
                Text("Only when that tone control is at 0").tag(false)
            }
            .pickerStyle(.radioGroup)
            Text(model.extraBandsAllPositions
                 ? "Each band is active at every position of its tone control, so touching bass/mid/treble in the app changes nothing and the correction can't be lost."
                 : "Each band is active while its tone control is at 0 in the app. Other positions give the normal tone control without the band; back at 0 the band returns.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(0..<3, id: \.self) { i in
                Divider()
                extraBandRow(i, title: ["Band 1 (replaces bass control)", "Band 2 (replaces mid control)",
                                        "Band 3 (replaces treble control)"][i])
            }
            if let issue = model.toneIssue {
                Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            Text("Tip: cut a bit less than the measured peak (resonances vary around the room). Q ≈ frequency ÷ width of the peak.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func extraBandRow(_ i: Int, title: String) -> some View {
        @Bindable var model = model
        let logFreq = Binding<Double>(
            get: { log10(max(20, model.extraBands[i].frequency)) },
            set: { model.extraBands[i].frequency = (pow(10, $0)).rounded() })
        return VStack(alignment: .leading, spacing: 6) {
            Toggle(title, isOn: $model.extraBands[i].enabled).font(.subheadline.bold())
            HStack(spacing: 12) {
                Text("Frequency").frame(width: 76, alignment: .leading)
                Slider(value: logFreq, in: log10(20)...log10(min(20000, 0.45 * model.sampleRate)))
                TextField("Hz", value: $model.extraBands[i].frequency, format: .number.precision(.fractionLength(0)))
                    .frame(width: 70).multilineTextAlignment(.trailing)
                Text("Hz")
            }
            HStack(spacing: 12) {
                Text("Gain").frame(width: 76, alignment: .leading)
                Slider(value: $model.extraBands[i].gainDB, in: model.limits.eqGain, step: 0.5)
                Text(String(format: "%+.1f dB", model.extraBands[i].gainDB)).monospacedDigit().frame(width: 70, alignment: .trailing)
            }
            HStack(spacing: 12) {
                Text("Q").frame(width: 76, alignment: .leading)
                Slider(value: $model.extraBands[i].q, in: model.limits.eqQ, step: 0.1)
                Text(String(format: "%.1f", model.extraBands[i].q)).monospacedDigit().frame(width: 70, alignment: .trailing)
            }
        }
        .disabled(model.mcu == nil)
        .opacity(model.extraBands[i].enabled ? 1 : 0.6)
    }

    private func eqChart(_ dsp: DSPImage) -> some View {
        let fs = model.sampleRate
        let freqs = (0..<160).map { 20 * pow(1000.0, Double($0) / 159) }
        var points: [ResponsePoint] = []
        let stock = model.eqBands.map {
            Biquad.peaking(w0: 2 * .pi * $0.stockFrequency / fs, q: $0.stockQ, gainDB: $0.stockGainDB)
        }
        let new = model.eqBands.map {
            Biquad.peaking(w0: 2 * .pi * min($0.frequency, 0.45 * fs) / fs, q: max(0.1, $0.q), gainDB: $0.gainDB)
        }
        let extras = model.toneBands
        let withExtras = new + [extras.band1, extras.band2, extras.band3].compactMap { $0 }
        for (name, filters) in [("Stock", stock), ("New", withExtras)] {
            for f in freqs {
                let db = filters.reduce(0.0) { $0 + $1.magnitudeDB(at: f, fs: fs) }
                points.append(ResponsePoint(id: points.count, series: name, frequency: f, db: db))
            }
        }
        return Chart(points) { p in
            LineMark(x: .value("Frequency", p.frequency), y: .value("dB", p.db), series: .value("Curve", p.series))
                .foregroundStyle(by: .value("Curve", p.series))
                .lineStyle(StrokeStyle(lineWidth: p.series == "Stock" ? 1.5 : 2.5, dash: p.series == "Stock" ? [5, 4] : []))
        }
        .chartForegroundStyleScale(["Stock": Color.secondary, "New": Color.accentColor])
        .chartXScale(domain: 20.0...20000.0, type: .log)
        .chartYScale(domain: -16.0...8.0)
        .chartXAxis {
            AxisMarks(values: [20.0, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000]) { v in
                AxisGridLine()
                AxisValueLabel {
                    if let f = v.as(Double.self) { Text(f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))") }
                }
            }
        }
        .chartYAxisLabel("dB")
    }
}
