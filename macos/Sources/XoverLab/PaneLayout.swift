import SwiftUI

/// Settings on the left and charts on the right when the window is wide (e.g. 21:9 screens),
/// each column scrolling on its own; everything stacked in one column when it is narrow.
struct PaneLayout<Settings: View, Charts: View>: View {
    /// Detail-area width from which the two-column layout is used.
    static var wideThreshold: CGFloat { 1150 }

    @ViewBuilder var settings: Settings
    @ViewBuilder var charts: Charts

    var body: some View {
        GeometryReader { geo in
            if geo.size.width >= Self.wideThreshold {
                HStack(alignment: .top, spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) { settings }
                            .padding(24)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(width: min(760, geo.size.width * 0.48))
                    Divider()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) { charts }
                            .padding(24)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        settings
                        charts
                    }
                    .padding(24)
                    .frame(maxWidth: 900, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// Single-column page (no charts), centred up to a readable width.
struct SinglePane<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            content
                .padding(24)
                .frame(maxWidth: 900, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
