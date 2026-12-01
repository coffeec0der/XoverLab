import Charts
import XoverCore
import SwiftUI

struct CurvePoint: Identifiable {
    let id: Int
    let series: String
    let step: Int
    let db: Double
}

struct DynamicBassView: View {
    @Environment(AppModel.self) private var model

    private struct CurvePreset: Identifiable {
        let name: String, knee: Int, rate: Double
        var id: String { name }
    }

    private let presets = [
        CurvePreset(name: "Stock", knee: 20, rate: 0.5),
        CurvePreset(name: "Gentle", knee: 26, rate: 0.75),
        CurvePreset(name: "Recommended", knee: 24, rate: 1.0),
        CurvePreset(name: "Strong", knee: 22, rate: 1.5),
    ]

    var body: some View {
        @Bindable var model = model
        if let mcu = model.mcu?.image {
            PaneLayout {
                Toggle("Include dynamic bass change in export", isOn: $model.dynamicBassEnabled)
                    .toggleStyle(.switch)

                Text("Dynamic Bass has two parts: a volume-dependent low shelf of up to +20 dB below ~50 Hz (in the MCU firmware), and a fixed +8 dB boost at 40 Hz (in the DSP, at every volume). The dynamic part only backs off 0.5 dB per volume step, so deep bass keeps getting louder as you turn up.")
                    .foregroundStyle(.secondary)

                Card(title: "Dynamic vs. fixed", systemImage: "arrow.left.arrow.right") {
                    Text("Move bass from the fixed boost to the dynamic one: a little less bass at low volume, much less at high volume (where the woofers struggle). The numbers below show the effect at 30 Hz.")
                        .font(.callout).foregroundStyle(.secondary)
                    HStack {
                        Button("Match stock at low volume, roll off to zero") { model.matchStockDynamicOnly() }
                            .buttonStyle(.borderedProminent)
                            .disabled(!mcu.supportsDynamicRange || model.dsp == nil)
                            .help("Fixed boost 0; dynamic low shelf 25.5 dB at 66 Hz, Q 0.75 — matches stock within 1 dB at low volume")
                        Button("More dynamic, less fixed") { model.moreDynamicLessFixed() }
                            .disabled(!mcu.supportsDynamicRange || model.dsp == nil)
                        Button("Stock balance") {
                            model.dynamicMax = MCUImage.maxBoostDB
                            model.bassBoostDB = model.stockBassBoostDB
                        }
                    }
                    LabeledContent("Dynamic range (shelf at low volume)") {
                        HStack {
                            Slider(value: $model.dynamicMax, in: 10...model.limits.dynamicMax.upperBound, step: 0.5)
                            Text(String(format: "%.1f dB", model.dynamicMax)).monospacedDigit().frame(width: 60, alignment: .trailing)
                        }
                        .frame(width: 320)
                        .disabled(!mcu.supportsDynamicRange)
                    }
                    if model.dsp != nil {
                        LabeledContent("Fixed boost (DSP)") {
                            HStack {
                                Slider(value: $model.bassBoostDB, in: model.limits.bassBoost, step: 0.5)
                                Text(String(format: "%+.1f dB", model.bassBoostDB)).monospacedDigit().frame(width: 60, alignment: .trailing)
                            }
                            .frame(width: 320)
                        }
                    } else {
                        Text("Load the DSP file too to change the fixed boost.").font(.caption).foregroundStyle(.secondary)
                    }
                    if !mcu.supportsDynamicRange {
                        Text("Changing the dynamic range is only supported for MCUTFV02/03.").font(.caption).foregroundStyle(.secondary)
                    }
                    if needsRiskConsent {
                        Toggle("I understand that more boost than stock means more woofer excursion and possible damage at high volume",
                               isOn: $model.acceptWooferRisk)
                            .foregroundStyle(.orange)
                    }
                    Text("More than stock (dynamic above 20 dB, or fixed above 8 dB) needs the confirmation above, unless the dynamic increase is balanced by a lower fixed boost. Flash the DSP and MCU files together.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Card(title: "Boost shape", systemImage: "waveform.path") {
                    Text("Where the boosts act. A low shelf keeps rising towards the deepest bass (most excursion); a peak boosts only around its frequency, so a peak at 50–70 Hz gives punch the woofers can actually play.")
                        .font(.callout).foregroundStyle(.secondary)
                    Text("Dynamic boost (MCU, changes with volume)").font(.subheadline.bold())
                    Picker("Type", selection: Binding(get: { model.dynamicKind }, set: { model.setDynamicKind($0) })) {
                        ForEach(MCUImage.BoostShape.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 300)
                    .disabled(!mcu.supportsDynamicRange)
                    LabeledContent(model.dynamicKind == .shelf ? "Corner frequency" : "Centre frequency") {
                        HStack {
                            Slider(value: $model.dynamicFrequency, in: model.dynamicFrequencyRange, step: 1)
                            Text(String(format: "%.0f Hz", model.dynamicFrequency)).monospacedDigit().frame(width: 56, alignment: .trailing)
                        }
                        .frame(width: 320)
                    }
                    .disabled(!mcu.supportsDynamicRange)
                    LabeledContent("Q") {
                        HStack {
                            Slider(value: $model.dynamicQ, in: model.limits.dynamicQ(model.dynamicKind), step: 0.01)
                            Text(String(format: "%.2f", model.dynamicQ)).monospacedDigit().frame(width: 56, alignment: .trailing)
                        }
                        .frame(width: 320)
                    }
                    .disabled(!mcu.supportsDynamicRange)
                    Button("Stock shape (shelf, 50 Hz)") { model.resetDynamicShape() }
                    if model.dsp != nil {
                        Divider()
                        Text("Fixed boost (DSP, every volume)").font(.subheadline.bold())
                        LabeledContent("Centre frequency") {
                            HStack {
                                Slider(value: $model.bassBoostFrequency,
                                       in: (model.limits.bassBoostFrequency.lowerBound * model.sampleRate / 96000)...(model.limits.bassBoostFrequency.upperBound * model.sampleRate / 96000),
                                       step: 1)
                                Text(String(format: "%.0f Hz", model.bassBoostFrequency)).monospacedDigit().frame(width: 56, alignment: .trailing)
                            }
                            .frame(width: 320)
                        }
                        LabeledContent("Q") {
                            HStack {
                                Slider(value: $model.bassBoostQ, in: model.limits.bassBoostQ, step: 0.01)
                                Text(String(format: "%.2f", model.bassBoostQ)).monospacedDigit().frame(width: 56, alignment: .trailing)
                            }
                            .frame(width: 320)
                        }
                        Button("Stock fixed boost (40 Hz, Q 0.5)") {
                            model.bassBoostFrequency = model.stockBassBoostFrequency
                            model.bassBoostQ = model.stockBassBoostQ
                        }
                    }
                    if let issue = model.levelsIssue {
                        Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                }

                Card(title: "Curve over volume") {
                    HStack {
                        ForEach(presets) { p in
                            Button(p.name) { model.knee = p.knee; model.rate = p.rate; model.maxBoost = model.dynamicMax }
                                .buttonStyle(.bordered)
                                .tint(model.knee == p.knee && model.rate == p.rate && model.maxBoostCap == nil ? .accentColor : nil)
                        }
                    }
                    LabeledContent("Knee (volume step where faster roll-off starts)") {
                        HStack {
                            Slider(value: Binding(get: { Double(model.knee) }, set: { model.knee = Int($0.rounded()) }),
                                   in: 0...59, step: 1)
                            Text("\(model.knee)").monospacedDigit().frame(width: 30, alignment: .trailing)
                        }
                        .frame(width: 320)
                    }
                    LabeledContent("Roll-off (dB of boost removed per step)") {
                        HStack {
                            Slider(value: $model.rate, in: model.limits.rate, step: 0.25)
                            Text(String(format: "%.2f", model.rate)).monospacedDigit().frame(width: 44, alignment: .trailing)
                        }
                        .frame(width: 320)
                    }
                    LabeledContent("Maximum dynamic boost (all volumes)") {
                        HStack {
                            Slider(value: $model.maxBoost, in: 0...model.dynamicMax, step: 0.5)
                            Text(String(format: "%.1f dB", model.maxBoost)).monospacedDigit().frame(width: 60, alignment: .trailing)
                        }
                        .frame(width: 320)
                    }
                    Text("Stock: knee 20, 0.5 dB/step. 1.0 dB/step keeps the deep-bass level constant above the knee.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                if let issue = model.dynamicBassIssue {
                    Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }

            } charts: {
                if let curve = model.dynamicBassCurve {
                    stats(curve)
                    Card(title: "Total Dynamic Bass boost at 30 Hz per volume step") {
                        boostChart(curve).frame(height: 220)
                        Text("Dynamic shelf plus fixed peaking boost at 30 Hz, with Dynamic Bass on.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Card(title: "Frequency response of the Dynamic Bass boost") {
                        responseChart(curve).frame(height: 260)
                        Text("Boost added by Dynamic Bass (dynamic + fixed), on top of the normal sound. \"Low volume\" = volume step 10, \"medium\" = step 33 (≈ −30 dB, estimated). Dashed = stock. The dynamic and fixed parts are shown separately at low volume.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } else {
            ContentUnavailableView("No MCU firmware loaded", systemImage: "cpu",
                                   description: Text("Load MCUTFV02.bin, MCUTFV03.bin or FIVESMCU.bin on the Firmware page."))
        }
    }

    // MARK: totals

    private var needsRiskConsent: Bool {
        model.bassBoostDB > model.stockBassBoostDB + 0.01
            || (model.dynamicMax > MCUImage.maxBoostDB + 1e-9
                && model.dynamicMax - MCUImage.maxBoostDB > model.fixedBoostReduction + 1e-9)
    }

    /// Total Dynamic-Bass boost (dynamic + fixed) in dB at `f` for a table entry.
    /// `stock` selects the factory shapes, otherwise the shapes set in the app.
    private func totalBoost(index: UInt8, dynamicMax: Double, fixedDB: Double, at f: Double = 30, stock: Bool = false) -> Double {
        let fs = model.sampleRate
        let shape = stock ? MCUImage.BoostShape.stock : model.dynamicShape
        var total = shape.filter(gainDB: MCUImage.boostDB(index, dynamicMax: dynamicMax)).magnitudeDB(at: f, fs: fs)
        if fixedDB > 0 {
            let freq = stock || model.dsp == nil ? (model.dsp == nil ? 40 * fs / 96000 : model.stockBassBoostFrequency) : model.bassBoostFrequency
            let q = stock || model.dsp == nil ? (model.dsp == nil ? 0.5 : model.stockBassBoostQ) : model.bassBoostQ
            total += Biquad.peaking(w0: 2 * .pi * freq / fs, q: q, gainDB: fixedDB).magnitudeDB(at: f, fs: fs)
        }
        return total
    }

    private var stockFixed: Double { model.dsp == nil ? 8 : model.stockBassBoostDB }
    private var newFixed: Double {
        guard model.dsp != nil else { return 8 }
        return model.levelsEnabled ? model.bassBoostDB : model.stockBassBoostDB
    }

    private func stats(_ curve: [UInt8]) -> some View {
        let stock = MCUImage.stockTable
        func pair(_ s: Int) -> String {
            String(format: "%+.1f → %+.1f dB",
                   totalBoost(index: stock[s], dynamicMax: MCUImage.maxBoostDB, fixedDB: stockFixed, stock: true),
                   totalBoost(index: curve[s], dynamicMax: model.dynamicMax, fixedDB: newFixed))
        }
        return HStack(spacing: 16) {
            stat("Low volume (step 10)", pair(10))
            stat("≈ −30 dB (step 33)", pair(33))
            stat("High volume (step 50)", pair(50))
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title + ", 30 Hz").font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.monospacedDigit().bold())
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }

    private func series(_ curve: [UInt8]) -> [CurvePoint] {
        var pts: [CurvePoint] = []
        for s in 0..<MCUImage.steps {
            pts.append(CurvePoint(id: pts.count, series: "Stock", step: s,
                                  db: totalBoost(index: MCUImage.stockTable[s], dynamicMax: MCUImage.maxBoostDB, fixedDB: stockFixed, stock: true)))
            pts.append(CurvePoint(id: pts.count, series: "New", step: s,
                                  db: totalBoost(index: curve[s], dynamicMax: model.dynamicMax, fixedDB: newFixed)))
        }
        return pts
    }

    private func boostChart(_ curve: [UInt8]) -> some View {
        Chart(series(curve)) { p in
            LineMark(x: .value("Volume step", p.step), y: .value("Boost (dB)", p.db), series: .value("Curve", p.series))
                .foregroundStyle(by: .value("Curve", p.series))
                .lineStyle(StrokeStyle(lineWidth: p.series == "Stock" ? 1.5 : 2.5, dash: p.series == "Stock" ? [5, 4] : []))
        }
        .chartForegroundStyleScale(["Stock": Color.secondary, "New": Color.accentColor])
        .chartXScale(domain: 0...60)
        .chartXAxisLabel("Volume step (0 = quietest, 60 = max)")
        .chartYAxisLabel("dB")
    }

    /// Boost (dB) of the dynamic and fixed filters across frequency.
    private func responseChart(_ curve: [UInt8]) -> some View {
        let fs = model.sampleRate
        let freqs = (0..<120).map { 15 * pow(500.0 / 15.0, Double($0) / 119) } // 15 Hz ... 500 Hz
        let stockShape = MCUImage.BoostShape.stock
        let stockFixedFilter = Biquad.peaking(w0: 2 * .pi * (model.dsp == nil ? 40 * fs / 96000 : model.stockBassBoostFrequency) / fs,
                                              q: model.dsp == nil ? 0.5 : model.stockBassBoostQ, gainDB: stockFixed)
        let newFixedFilter = Biquad.peaking(w0: 2 * .pi * (model.dsp == nil ? 40 * fs / 96000 : model.bassBoostFrequency) / fs,
                                            q: model.dsp == nil ? 0.5 : model.bassBoostQ, gainDB: newFixed)
        func dyn(_ shape: MCUImage.BoostShape, _ index: UInt8, _ range: Double) -> Biquad {
            shape.filter(gainDB: MCUImage.boostDB(index, dynamicMax: range))
        }
        let stockLow = dyn(stockShape, MCUImage.stockTable[10], MCUImage.maxBoostDB)
        let stockMid = dyn(stockShape, MCUImage.stockTable[33], MCUImage.maxBoostDB)
        let newLow = dyn(model.dynamicShape, curve[10], model.dynamicMax)
        let newMid = dyn(model.dynamicShape, curve[33], model.dynamicMax)
        var points: [ResponsePoint] = []
        func add(_ name: String, _ filters: [Biquad]) {
            for f in freqs {
                let db = filters.reduce(0.0) { $0 + $1.magnitudeDB(at: f, fs: fs) }
                points.append(ResponsePoint(id: points.count, series: name, frequency: f, db: db))
            }
        }
        add("Stock, low volume", [stockLow, stockFixedFilter])
        add("Stock, medium volume", [stockMid, stockFixedFilter])
        add("New, low volume", [newLow, newFixedFilter])
        add("New, medium volume", [newMid, newFixedFilter])
        add("New dynamic part (low vol.)", [newLow])
        add("New fixed part", [newFixedFilter])
        return Chart(points) { p in
            LineMark(x: .value("Frequency", p.frequency), y: .value("Boost (dB)", p.db), series: .value("Curve", p.series))
                .foregroundStyle(by: .value("Curve", p.series))
                .lineStyle(StrokeStyle(lineWidth: p.series.hasPrefix("Stock") ? 1.5 : (p.series.contains("part") ? 1.2 : 2.5),
                                       dash: p.series.hasPrefix("Stock") ? [5, 4] : (p.series.contains("part") ? [2, 3] : [])))
        }
        .chartForegroundStyleScale([
            "Stock, low volume": Color.blue.opacity(0.5), "New, low volume": Color.blue,
            "Stock, medium volume": Color.orange.opacity(0.5), "New, medium volume": Color.orange,
            "New dynamic part (low vol.)": Color.purple, "New fixed part": Color.green,
        ])
        .chartXScale(domain: 15.0...500.0, type: .log)
        .chartXAxis {
            AxisMarks(values: [20.0, 30, 40, 50, 60, 80, 100, 150, 200, 300, 500]) { v in
                AxisGridLine()
                AxisValueLabel {
                    if let f = v.as(Double.self) { Text("\(Int(f))") }
                }
            }
        }
        .chartYAxisLabel("dB")
        .chartXAxisLabel("Hz")
    }
}
