import Foundation

/// Allowed ranges for every user setting. `standard` is the default; `expert` is much looser
/// but still bounded. Independent of the mode, every written filter must be stable and its
/// coefficients must fit the DSP's 8.24 format (checked when patching).
public struct Limits: Equatable, Sendable {
    public var crossoverScale: ClosedRange<Double>          // frequency factor for crossover filters
    public var alwaysHighPassMaxNormalised: Double          // Hz at 48 kHz terms (80 = 160 Hz at 96 kHz)
    public var subLevel: ClosedRange<Double>
    public var tweeterLevel: ClosedRange<Double>
    public var eqGain: ClosedRange<Double>
    public var eqQ: ClosedRange<Double>
    public var subQ: ClosedRange<Double>
    public var highPassQ: ClosedRange<Double>
    public var bassBoost: ClosedRange<Double>
    public var bassBoostQ: ClosedRange<Double>
    public var bassBoostFrequency: ClosedRange<Double>      // Hz at 96 kHz
    public var dynamicMax: ClosedRange<Double>              // dB, range of the dynamic boost table
    public var dynamicShelfFrequency: ClosedRange<Double>   // Hz at 96 kHz
    public var dynamicPeakFrequency: ClosedRange<Double>
    public var dynamicShelfQ: ClosedRange<Double>
    public var dynamicPeakQ: ClosedRange<Double>
    public var rate: ClosedRange<Double>                    // dB per volume step

    public static let standard = Limits(
        crossoverScale: 0.5...2.0, alwaysHighPassMaxNormalised: 80,
        subLevel: -12...6, tweeterLevel: -6...3, eqGain: -15...6, eqQ: 0.3...10,
        subQ: 0.5...0.9, highPassQ: 0.5...1.0,
        bassBoost: 0...12, bassBoostQ: 0.3...2.0, bassBoostFrequency: 25...120,
        dynamicMax: 0...28, dynamicShelfFrequency: 30...120, dynamicPeakFrequency: 25...150,
        dynamicShelfQ: 0.5...1.0, dynamicPeakQ: 0.4...2.0, rate: 0.5...4.0)

    public static let expert = Limits(
        crossoverScale: 0.25...4.0, alwaysHighPassMaxNormalised: 150,
        subLevel: -24...12, tweeterLevel: -12...6, eqGain: -24...12, eqQ: 0.2...16,
        subQ: 0.4...1.4, highPassQ: 0.4...1.5,
        bassBoost: 0...18, bassBoostQ: 0.2...4.0, bassBoostFrequency: 15...200,
        dynamicMax: 0...36, dynamicShelfFrequency: 15...250, dynamicPeakFrequency: 15...300,
        dynamicShelfQ: 0.3...2.0, dynamicPeakQ: 0.2...5.0, rate: 0.5...10.0)

    public static func forMode(expert: Bool) -> Limits { expert ? .expert : .standard }

    public func dynamicFrequency(_ k: MCUImage.BoostShape.Kind) -> ClosedRange<Double> {
        k == .shelf ? dynamicShelfFrequency : dynamicPeakFrequency
    }

    public func dynamicQ(_ k: MCUImage.BoostShape.Kind) -> ClosedRange<Double> {
        k == .shelf ? dynamicShelfQ : dynamicPeakQ
    }

    /// Accept values within 0.5% of a crossover-scale limit (e.g. 160 Hz on a 79.98 Hz filter).
    func scaleAllowed(_ k: Double) -> Bool {
        k >= crossoverScale.lowerBound * 0.995 && k <= crossoverScale.upperBound * 1.005
    }

    func clampScale(_ k: Double) -> Double {
        min(crossoverScale.upperBound, max(crossoverScale.lowerBound, k))
    }
}

extension Biquad {
    /// True when both poles lie inside the unit circle (with a tiny safety margin).
    public static func isStable(stored s: [Double]) -> Bool {
        guard s.count == 5 else { return false }
        let a2 = s[3], a1 = s[4]   // y[n] = ... + a1·y[n-1] + a2·y[n-2]
        // poles of z² − a1·z − a2: stable iff |a2| < 1 and |a1| < 1 − a2
        return abs(a2) < 1 - 1e-9 && abs(a1) < 1 - a2 - 1e-12
    }
}
