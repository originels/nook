import Foundation

/// Resting island dimensions, using a physical notch only when the screen has one.
struct IslandScreenGeometry {
    static let fallbackNotchWidth: CGFloat = 184
    /// Without a notch Nook is a Dynamic Island: a black pill floating just under the top edge.
    static let islandWidth: CGFloat = 126
    static let islandHeight: CGFloat = 30
    /// The space between the top of the screen and the island.
    static let islandGap: CGFloat = 5

    let hasNotch: Bool
    let width: CGFloat
    let height: CGFloat

    /// Away from the Mac's notch there is nothing to leave room for in the middle.
    static let onEdge = IslandScreenGeometry()
    private init() { (hasNotch, width, height) = (false, 8, 32) }

    init(screenWidth: CGFloat, safeAreaTop: CGFloat,
         auxiliaryLeftWidth: CGFloat?, auxiliaryRightWidth: CGFloat?,
         menuBarHeight: CGFloat) {
        hasNotch = safeAreaTop > 0
        if hasNotch {
            if let left = auxiliaryLeftWidth, let right = auxiliaryRightWidth {
                let measuredWidth = screenWidth - left - right + 4
                width = measuredWidth > 0 && measuredWidth < screenWidth
                    ? measuredWidth : Self.fallbackNotchWidth
            } else {
                width = Self.fallbackNotchWidth
            }
            height = safeAreaTop
        } else {
            width = Self.islandWidth
            height = Self.islandHeight
        }
    }
}

/// Shared by the compact view and the greeting's collapse destination.
struct IslandRestingLayout {
    let width: CGFloat
    let height: CGFloat

    var botDiameter: CGFloat { min(20, max(0, height - 6)) }
    var botCenterY: CGFloat { height / 2 }
    var miniGridScale: CGFloat { min(1, max(0, height - 4) / 28) }
    var miniGridCenterX: CGFloat { width - 40 }
}
