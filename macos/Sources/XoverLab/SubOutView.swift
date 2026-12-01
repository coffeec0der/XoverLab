import Charts
import XoverCore
import SwiftUI

/// Sub-out crossover: subwoofer low-pass, speaker high-pass (sub-detect / Dynamic Bass),
/// slope and Q, and the always-on woofer protection high-pass.
struct SubOutView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        if let dsp = model.dsp?.image, dsp.hasSubCrossover {
            PaneLayout {
                Toggle("Include sub-out crossover changes in export", isOn: $model.subEnabled)
                    .toggleStyle(.switch)

                Text("Everything below the crossover goes to the subwoofer output (low-pass), and the speakers are high-passed. Raising the speakers' high-pass takes deep bass away from the 4.5\" woofers, so they can play louder before they over-excurse and distort.")
                    .foregroundStyle(.secondary)
                Text("The speaker high-pass switches on when a subwoofer is plugged in, and also with Dynamic Bass on (with or without a sub). It is one shared filter: raising it also makes the speakers go less deep with Dynamic Bass on and no sub. A second, always-on high-pass protects the woofers (stock 50 Hz). Confirmed on hardware.")
                    .font(.callout).foregroundStyle(.secondary)

                crossoverCard(dsp)
                slopeCard(dsp)
                if model.hasAlwaysHighPass { protectionCard(dsp) }

                if let issue = model.subIssue {
                    Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }

            } charts: {
                Card(title: "Frequency response") {
                    chart(dsp).frame(height: 300)
                    Text("\"Sum\" = speakers + sub added with phase, including sub level and polarity from Levels & EQ. Electrical filters only: the woofer's own acoustic roll-off and your room change the real result, so use this to compare settings, not as an exact prediction.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Card(title: "Sections that will change") {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                        GridRow { Text("Offset"); Text("Section"); Text("Stock"); Text("New") }
                            .font(.caption.bold())
                        ForEach(rows(dsp)) { row in
                            GridRow {
                                Text(String(format: "0x%04X", row.id)).monospaced()
                                Text(row.name)
                                Text(row.stock)
                                Text(row.new).bold()
                            }
                            .font(.callout)
                        }
                    }
                }
            }
        } else if model.dsp != nil {
            ContentUnavailableView("No sub-out crossover found", systemImage: "hifispeaker.2",
                                   description: Text("This DSP image does not contain the expected sub-out filters."))
        } else {
            ContentUnavailableView("No DSP image loaded", systemImage: "hifispeaker.2",
                                   description: Text("Load DSPTFV02.bin or DSPTFV03.bin on the Firmware page."))
        }
    }

    // MARK: cards

    private func crossoverCard(_ dsp: DSPImage) -> some View {
        @Bindable var model = model
        return Card(title: "Crossover frequency") {
            Picker("Assumed DSP sample rate", selection: $model.sampleRate) {
                Text("96 kHz (likely)").tag(96000.0)
                Text("48 kHz").tag(48000.0)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 360)
            Divider()
            row(title: "Subwoofer-out low-pass", detail: model.subSlope12 ? "12 dB/oct" : "24 dB/oct",
                stock: model.stockSubHz, scale: $model.subLowPassScale, hz: $model.subLowPassHz)
            Toggle("Keep speaker high-pass at the same frequency (recommended)", isOn: $model.subLinked)
            row(title: "Speaker high-pass", detail: "sub connected / Dynamic Bass, 12 dB/oct",
                stock: model.stockSubHz, scale: $model.mainHighPassScale, hz: $model.mainHighPassHz)
                .disabled(model.subLinked)
            if model.mainHighPassScale < 0.85 || model.mainHighPassQ > DSPImage.Edits.highPassQSafeMax
                || model.alwaysHighPassHz < model.stockAlwaysHz - 0.5 {
                Toggle("I understand this sends more deep bass to the 4.5\" woofers", isOn: $model.acceptWooferRisk)
                    .foregroundStyle(.orange)
            }
            HStack {
                Button("Reset to stock") { model.resetSub() }
                ForEach([60.0, 80, 100, 120], id: \.self) { f in
                    Button("\(Int(f)) Hz") {
                        model.subLinked = true
                        model.subLowPassHz = f
                    }
                }
            }
        }
    }

    private func slopeCard(_ dsp: DSPImage) -> some View {
        @Bindable var model = model
        return Card(title: "Slope & Q", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
            Text("Q shapes the knee at the crossover; the slope far from it stays the same. Lower Q = softer, earlier roll-off. The presets were chosen by summing speakers + sub (with a model of the woofer's own roll-off) and keeping the sum as flat as possible.")
                .font(.callout).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(AppModel.qPresets) { p in
                    HStack {
                        Button(p.name) { model.apply(p) }
                            .buttonStyle(.bordered)
                            .tint(isActive(p) ? .accentColor : nil)
                        Text(p.detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Divider()
            qSlider("Sub-out low-pass Q", value: $model.subQ, range: model.limits.subQ, stock: model.stockSubQ)
            qSlider("Speaker high-pass Q", value: $model.mainHighPassQ, range: model.limits.highPassQ,
                    stock: model.stockMainHighPassQ)
            Toggle(isOn: $model.subSlope12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sub-out 12 dB/octave (advanced)")
                    Text("Disables the second sub low-pass section. Matches the speakers' 12 dB slope electrically and normally needs the sub polarity inverted (Levels & EQ). With the woofer's own roll-off a dip of several dB around the crossover is likely, so the presets don't use it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func protectionCard(_ dsp: DSPImage) -> some View {
        @Bindable var model = model
        let customHz = Binding(get: { model.alwaysHighPassCustomHz }, set: { model.alwaysHighPassCustomHz = $0 })
        let maxHz = model.limits.alwaysHighPassMaxNormalised * model.sampleRate / 48000
        return Card(title: "Woofer protection high-pass (always on)", systemImage: "shield") {
            Text("Active in every situation, with or without a sub and Dynamic Bass. Stock it only removes the deepest bass the woofers cannot play. Raising it also thins out the speakers without a sub; with a sub it stacks with the speaker high-pass and makes the woofer slope steeper.")
                .font(.callout).foregroundStyle(.secondary)
            Toggle("Follow the speaker high-pass frequency", isOn: $model.applyInBothModes)
            HStack {
                Text("Frequency").font(.subheadline.bold())
                Spacer()
                Text(String(format: "stock %.0f Hz", model.stockAlwaysHz)).foregroundStyle(.secondary)
                TextField("Hz", value: customHz, format: .number.precision(.fractionLength(0)))
                    .frame(width: 70).multilineTextAlignment(.trailing)
                    .disabled(model.applyInBothModes)
                Text("Hz")
            }
            Slider(value: customHz, in: (model.stockAlwaysHz * 0.6)...maxHz, step: 1) {
                EmptyView()
            } minimumValueLabel: {
                Text(String(format: "%.0f", model.stockAlwaysHz * 0.6)).font(.caption)
            } maximumValueLabel: {
                Text(String(format: "%.0f", maxHz)).font(.caption)
            }
            .disabled(model.applyInBothModes)
            if model.applyInBothModes {
                Text(String(format: "Follows the speaker high-pass: %.0f Hz.", model.alwaysHighPassHz))
                    .font(.caption).foregroundStyle(.secondary)
            }
            qSlider("Q", value: $model.alwaysHighPassQ, range: model.limits.highPassQ, stock: model.stockAlwaysHighPassQ)
            Button("Back to stock") {
                model.applyInBothModes = false
                model.alwaysHighPassCustomHz = model.stockAlwaysHz
                model.alwaysHighPassQ = model.stockAlwaysHighPassQ
            }
        }
    }

    private func isActive(_ p: AppModel.QPreset) -> Bool {
        !model.subSlope12
            && abs(model.subQ - (p.subQ ?? model.stockSubQ)) < 1e-3
            && abs(model.mainHighPassQ - (p.mainQ ?? model.stockMainHighPassQ)) < 1e-3
    }

    private func qSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, stock: Double) -> some View {
        HStack {
            Text(title).frame(width: 170, alignment: .leading)
            Slider(value: value, in: range, step: 0.01)
            Text(String(format: "%.2f", value.wrappedValue)).monospacedDigit().frame(width: 40, alignment: .trailing)
            Text(String(format: "(stock %.2f)", stock)).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row(title: String, detail: String, stock: Double,
                     scale: Binding<Double>, hz: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.subheadline.bold())
                Text(detail).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "stock %.0f Hz", stock)).foregroundStyle(.secondary)
                TextField("Hz", value: hz, format: .number.precision(.fractionLength(0)))
                    .frame(width: 70)
                    .multilineTextAlignment(.trailing)
                Text("Hz")
            }
            Slider(value: scale, in: model.limits.crossoverScale, step: 0.0125) {
                EmptyView()
            } minimumValueLabel: {
                Text(String(format: "%.0f", stock * model.limits.crossoverScale.lowerBound)).font(.caption)
            } maximumValueLabel: {
                Text(String(format: "%.0f", stock * model.limits.crossoverScale.upperBound)).font(.caption)
            }
        }
    }

    // MARK: new filter sets (mirror what the export writes)

    private func newSub(_ dsp: DSPImage) -> [Biquad] {
        let s = model.dspScales
        let e = model.dspEdits
        var out: [Biquad] = []
        for (i, sec) in dsp.subLowPass.enumerated() {
            var f = sec.filter.withFrequencyScaled(by: min(model.limits.crossoverScale.upperBound, max(model.limits.crossoverScale.lowerBound, s.subLowPass)))
            if let q = e.subQ { f.q = q }
            if i == 1 && e.subSlope12 { f.kind = .passThrough }
            if i == 0 {
                f.gain *= pow(10, e.subLevelDB / 20)
                if e.subInverted { f.gain = -f.gain }
            }
            out.append(f)
        }
        return out
    }

    private func newMain(_ dsp: DSPImage) -> [Biquad] {
        let e = model.dspEdits
        return dsp.mainHighPass.map {
            var f = $0.filter.withFrequencyScaled(by: min(model.limits.crossoverScale.upperBound, max(model.limits.crossoverScale.lowerBound, e.scales.mainHighPass)))
            if let q = e.mainHighPassQ { f.q = q }
            return f
        }
    }

    private func newAlways(_ dsp: DSPImage) -> [Biquad] {
        let e = model.dspEdits
        return dsp.alwaysHighPass.map {
            var f = $0.filter.withFrequencyScaled(by: e.scales.alwaysHighPass)
            if let q = e.alwaysHighPassQ { f.q = q }
            return f
        }
    }

    private func path(_ filters: [Biquad], _ f: Double, _ fs: Double) -> (Double, Double) {
        filters.reduce((1.0, 0.0)) { acc, b in
            let r = b.response(at: f, fs: fs)
            return (acc.0 * r.re - acc.1 * r.im, acc.0 * r.im + acc.1 * r.re)
        }
    }

    private func db(_ c: (Double, Double)) -> Double { max(-40, 10 * log10(max(1e-12, c.0 * c.0 + c.1 * c.1))) }

    private struct SectionRow: Identifiable {
        let id: Int
        let name: String
        let stock: String
        let new: String
    }

    private func rows(_ dsp: DSPImage) -> [SectionRow] {
        let fs = model.sampleRate
        func txt(_ b: Biquad) -> String {
            b.kind == .passThrough ? "pass-through"
                : String(format: "%.0f Hz, Q %.2f%@", b.frequency(fs: fs), b.q, b.isInverted ? ", inverted" : "")
        }
        var out: [SectionRow] = []
        for (sec, n) in zip(dsp.subLowPass, newSub(dsp)) {
            out.append(SectionRow(id: sec.offset, name: "Sub-out low-pass", stock: txt(sec.filter), new: txt(n)))
        }
        for (sec, n) in zip(dsp.mainHighPass, newMain(dsp)) {
            out.append(SectionRow(id: sec.offset, name: "Speaker high-pass", stock: txt(sec.filter), new: txt(n)))
        }
        for (sec, n) in zip(dsp.alwaysHighPass, newAlways(dsp)) {
            out.append(SectionRow(id: sec.offset, name: "Woofer protection", stock: txt(sec.filter), new: txt(n)))
        }
        return out
    }

    private func chart(_ dsp: DSPImage) -> some View {
        let fs = model.sampleRate
        let freqs = (0..<120).map { 15 * pow(1000.0 / 15.0, Double($0) / 119) } // 15 Hz ... 1 kHz
        let stockSub = dsp.subLowPass.map(\.filter)
        let stockSpk = (dsp.mainHighPass + dsp.alwaysHighPass).map(\.filter)
        let nSub = newSub(dsp)
        let nSpk = newMain(dsp) + newAlways(dsp)
        let nNoSub = newAlways(dsp)
        let changed = model.subChanged || model.qChanged || abs(model.alwaysHighPassHz - model.stockAlwaysHz) > 0.5
            || model.dspEdits.subLevelDB != 0 || model.dspEdits.subInverted
        var points: [ResponsePoint] = []
        for f in freqs {
            let ss = path(stockSub, f, fs), sp = path(stockSpk, f, fs)
            points.append(ResponsePoint(id: points.count, series: "Sub-out (stock)", frequency: f, db: db(ss)))
            points.append(ResponsePoint(id: points.count, series: "Speakers (stock)", frequency: f, db: db(sp)))
            points.append(ResponsePoint(id: points.count, series: "Sum (stock)", frequency: f, db: db((ss.0 + sp.0, ss.1 + sp.1))))
            if changed {
                let ns = path(nSub, f, fs), np = path(nSpk, f, fs)
                points.append(ResponsePoint(id: points.count, series: "Sub-out (new)", frequency: f, db: db(ns)))
                points.append(ResponsePoint(id: points.count, series: "Speakers (new)", frequency: f, db: db(np)))
                points.append(ResponsePoint(id: points.count, series: "Sum (new)", frequency: f, db: db((ns.0 + np.0, ns.1 + np.1))))
                if abs(model.alwaysHighPassHz - model.stockAlwaysHz) > 0.5 || model.dspEdits.alwaysHighPassQ != nil {
                    points.append(ResponsePoint(id: points.count, series: "Speakers, no sub & DB off (new)", frequency: f,
                                                db: db(path(nNoSub, f, fs))))
                }
            }
        }
        return Chart(points) { p in
            LineMark(x: .value("Frequency", p.frequency), y: .value("dB", p.db), series: .value("Curve", p.series))
                .foregroundStyle(by: .value("Curve", p.series))
                .lineStyle(StrokeStyle(lineWidth: p.series.contains("stock") ? 1.5 : 2.5,
                                       dash: p.series.contains("stock") ? [5, 4] : []))
        }
        .chartForegroundStyleScale([
            "Sub-out (stock)": Color.purple.opacity(0.45), "Sub-out (new)": Color.purple,
            "Speakers (stock)": Color.green.opacity(0.45), "Speakers (new)": Color.green,
            "Sum (stock)": Color.primary.opacity(0.35), "Sum (new)": Color.primary,
            "Speakers, no sub & DB off (new)": Color.teal,
        ])
        .chartXScale(domain: 15.0...1000.0, type: .log)
        .chartYScale(domain: -40.0...8.0)
        .chartXAxis {
            AxisMarks(values: [20.0, 40, 60, 80, 100, 150, 200, 300, 500, 1000]) { v in
                AxisGridLine()
                AxisValueLabel {
                    if let f = v.as(Double.self) { Text(f >= 1000 ? "1k" : "\(Int(f))") }
                }
            }
        }
        .chartYAxisLabel("dB")
        .chartXAxisLabel("Hz")
    }
}
