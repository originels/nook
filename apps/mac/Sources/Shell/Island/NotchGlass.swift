import SwiftUI

// MARK: - NotchGlass
// The open notch in Liquid Glass, as an option of the Hub: black around the camera, then clear glass
// on the side of the middle of the screen. The closed notch always stays black.

enum NotchGlass {
    static let key = "nook.notch.glass"

    static var isAvailable: Bool {
        if #available(macOS 26.0, *) { true } else { false }
    }

    /// How much of the screen shows through, from the top of the fade to the bottom.
    private static let fade: [(at: CGFloat, clear: Double)] = [
        (0, 0), (0.13, 0.18), (0.28, 0.50), (0.43, 0.72), (0.59, 0.88), (0.76, 1), (1, 1)
    ]

    /// Where the black ends, and what stays of it at the far end so that the words are readable. Home
    /// has buttons there; the other pages have text down to their last line. On the other edges of the
    /// screen the far end is a side or the top of the page: there are words there on every page.
    private static func fade(for view: IslandView, edge: NotchSpot.Edge) -> (start: CGFloat, kept: Double) {
        guard edge == .top else { return (0.56, 0.40) }
        return view == .overview || view == .menuGrid ? (0.56, 0.26) : (0.70, 0.38)
    }

    /// The edge of the screen the notch is on: black along it, glass towards the middle of the screen.
    static var edge: NotchSpot.Edge {
        let place = IslandPlacement.current
        return place == .edge ? IslandPlacement.spot.edge : place.isBottom ? .bottom : .top
    }

    /// The black over the glass. The same stops on or off, so that the change is animated.
    static func black(_ isOn: Bool, view: IslandView, edge: NotchSpot.Edge) -> LinearGradient {
        let (start, kept) = fade(for: view, edge: edge)
        let stops = [Gradient.Stop(color: .black, location: 0)] + fade.map {
            Gradient.Stop(color: .black.opacity(isOn ? 1 - $0.clear * (1 - kept) : 1), location: start + $0.at * (1 - start))
        }
        let (from, to): (UnitPoint, UnitPoint) = switch edge {
        case .top:    (.top, .bottom)
        case .bottom: (.bottom, .top)
        case .left:   (.leading, .trailing)
        case .right:  (.trailing, .leading)
        }
        return LinearGradient(stops: stops, startPoint: from, endPoint: to)
    }
}

/// The glass itself, only under the part that is not black: its edge must not show around the camera.
struct NotchGlassPane: View {
    let edge: NotchSpot.Edge
    let corner: CGFloat
    /// Along its edge the notch starts and ends after its curve.
    let inset: CGFloat

    var body: some View {
        if #available(macOS 26.0, *) {
            GeometryReader { geo in
                let side = edge == .left || edge == .right
                Color.clear
                    .frame(width: side ? geo.size.width * 0.55 : nil, height: side ? nil : geo.size.height * 0.55)
                    .glassEffect(.clear, in: shape)
                    .padding(side ? .vertical : .horizontal, inset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: far)
            }
        }
    }

    private var far: Alignment {
        switch edge {
        case .top: .bottom
        case .bottom: .top
        case .left: .trailing
        case .right: .leading
        }
    }

    /// Round at the two corners away from the edge.
    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: edge == .bottom || edge == .right ? corner : 0,
                               bottomLeadingRadius: edge == .top || edge == .right ? corner : 0,
                               bottomTrailingRadius: edge == .top || edge == .left ? corner : 0,
                               topTrailingRadius: edge == .bottom || edge == .left ? corner : 0, style: .continuous)
    }
}

private struct OnGlassKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True for what is drawn over the glass: its buttons let it through.
    var isOnGlass: Bool {
        get { self[OnGlassKey.self] }
        set { self[OnGlassKey.self] = newValue }
    }
}
