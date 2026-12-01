import Charts
import XoverCore
import SwiftUI

struct ResponsePoint: Identifiable {
    let id: Int
    let series: String
    let frequency: Double
    let db: Double
}

struct CrossoverView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        if let dsp = model.dsp?.image {
            PaneLayout {
                Card(title: "Leave this at stock", systemImage: "exclamationmark.octagon") {
                    Text("The woofer, tweeter and cabinet of the speaker are designed for Klipsch's crossover. Moving it is not what the speaker is made for: lowering it can overload and damage the tweeter, and raising it pushes the woofer into a range it doesn't play well. This page is for experiments only.")
                        .font(.callout)
                    if !model.expertMode {
                        Label("Locked. Turn on Expert mode (bottom of the sidebar) to change the crossover.", systemImage: "lock.fill")
                            .font(.callout.bold()).foregroundStyle(.orange)
                    }
                }

                Toggle("Include crossover change in export", isOn: $model.crossoverEnabled)
                    .toggleStyle(.switch)
                    .disabled(!model.expertMode)

                Card(title: "Settings") {
                    Picker("Assumed DSP sample rate", selection: $model.sampleRate) {
                        Text("48 kHz").tag(48000.0)
                        Text("96 kHz").tag(96000.0)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 360)
                    Text("96 kHz is most likely: it puts the sub-out crossover at the standard 80 Hz and matches the older firmware. The patch moves the crossover by the same ratio either way.")
                        .font(.caption).foregroundStyle(.secondary)

                    Divider()

                    frequencyRow(title: "Woofer low-pass", stock: model.stockLowPassHz,
                                 scale: $model.lowPassScale, hz: $model.lowPassHz)
                    Toggle("Move the tweeter high-pass with the woofer (keep the factory ratio)", isOn: $model.linked)
                    frequencyRow(title: "Tweeter high-pass", stock: model.stockHighPassHz,
                                 scale: $model.highPassScale, hz: $model.highPassHz)
                        .disabled(model.linked)

                    if model.highPassScale < 0.85 {
                        Toggle("I understand that lowering the tweeter high-pass this far can damage the tweeter",
                               isOn: $model.acceptTweeterRisk)
                            .foregroundStyle(.orange)
                    }
                    if let issue = model.crossoverIssue {
                        Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    Button("Reset to stock") { model.resetCrossover() }
                }
                .disabled(!model.expertMode)

            } charts: {
                Card(title: "Frequency response of the crossover filters") {
                    responseChart(dsp)
                        .frame(height: 300)
                    Text("Only the crossover sections are shown, not the factory EQ or the drivers' own response.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Card(title: "Sections that will change") {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                        GridRow {
                            Text("Offset"); Text("Type"); Text("Stock"); Text("New"); Text("Q"); Text("Gain")
                        }
                        .font(.caption.bold())
                        ForEach(dsp.lowPass + dsp.highPass, id: \.offset) { s in
                            let k = s.filter.kind == .lowPass ? model.lowPassScale : model.highPassScale
                            GridRow {
                                Text(String(format: "0x%04X", s.offset)).monospaced()
                                Text(s.filter.kind.rawValue)
                                Text(hz(s.filter.frequency(fs: model.sampleRate)))
                                Text(hz(s.filter.frequency(fs: model.sampleRate) * k)).bold()
                                Text(String(format: "%.2f", s.filter.q))
                                Text(String(format: "%+.1f dB", s.filter.gainDB))
                            }
                            .font(.callout)
                        }
                    }
                }
            }
        } else {
            ContentUnavailableView("No DSP image loaded", systemImage: "waveform",
                                   description: Text("Load DSPTFV02.bin or DSPTFV03.bin on the Firmware page."))
        }
    }

    private func frequencyRow(title: String, stock: Double, scale: Binding<Double>, hz hzBinding: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.subheadline.bold())
                Spacer()
                Text("stock \(hz(stock))").foregroundStyle(.secondary)
                TextField("Hz", value: hzBinding, format: .number.precision(.fractionLength(0)))
                    .frame(width: 80)
                    .multilineTextAlignment(.trailing)
                Text("Hz")
                Text(String(format: "×%.2f", scale.wrappedValue))
                    .monospacedDigit().foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
            }
            Slider(value: scale, in: model.limits.crossoverScale, step: 0.01) {
                EmptyView()
            } minimumValueLabel: {
                Text(String(format: "×%.2g", model.limits.crossoverScale.lowerBound)).font(.caption)
            } maximumValueLabel: {
                Text(String(format: "×%.2g", model.limits.crossoverScale.upperBound)).font(.caption)
            }
        }
    }

    private func hz(_ v: Double) -> String {
        v >= 1000 ? String(format: "%.2f kHz", v / 1000) : String(format: "%.0f Hz", v)
    }

    private func responseChart(_ dsp: DSPImage) -> some View {
        let fs = model.sampleRate
        let freqs = (0..<160).map { 20 * pow(1000.0, Double($0) / 159) } // 20 Hz ... 20 kHz
        var points: [ResponsePoint] = []
        func add(_ name: String, _ sections: [DSPImage.Section], scale: Double) {
            let scaled = sections.map { $0.filter.withFrequencyScaled(by: scale) }
            for f in freqs {
                let db = scaled.reduce(0.0) { $0 + $1.magnitudeDB(at: f, fs: fs) }
                points.append(ResponsePoint(id: points.count, series: name, frequency: f, db: max(-40, db)))
            }
        }
        add("Woofer (stock)", dsp.lowPass, scale: 1)
        add("Tweeter (stock)", dsp.highPass, scale: 1)
        if model.crossoverChanged {
            add("Woofer (new)", dsp.lowPass, scale: model.lowPassScale)
            add("Tweeter (new)", dsp.highPass, scale: model.highPassScale)
        }
        return Chart(points) { p in
            LineMark(x: .value("Frequency", p.frequency), y: .value("dB", p.db), series: .value("Curve", p.series))
                .foregroundStyle(by: .value("Curve", p.series))
                .lineStyle(StrokeStyle(lineWidth: p.series.contains("stock") ? 1.5 : 2.5,
                                       dash: p.series.contains("stock") ? [5, 4] : []))
        }
        .chartForegroundStyleScale([
            "Woofer (stock)": Color.blue.opacity(0.5), "Woofer (new)": Color.blue,
            "Tweeter (stock)": Color.orange.opacity(0.5), "Tweeter (new)": Color.orange,
        ])
        .chartXScale(domain: 20.0...20000.0, type: .log)
        .chartYScale(domain: -40.0...15.0)
        .chartXAxis {
            AxisMarks(values: [20.0, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000]) { v in
                AxisGridLine()
                AxisValueLabel {
                    if let f = v.as(Double.self) { Text(f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))") }
                }
            }
        }
        .chartYAxisLabel("dB")
        .chartXAxisLabel("Hz")
    }
}
