import SwiftUI

// MARK: - NotchPosition
// The notch can leave the Mac's own one: it stays stuck to an edge of the screen and slides along it.
// Locked by default; unlocked, it is dragged with the mouse (IslandWindowController+Move).

/// A place along an edge: 0 is the left or the bottom, 1 the right or the top.
struct NotchSpot: Codable, Equatable {
    enum Edge: String, Codable { case top, bottom, left, right }
    var edge = Edge.top
    var along: CGFloat = 0.5
    var isSide: Bool { edge == .left || edge == .right }

    static let key = "nook.position.spot"
    static var saved: NotchSpot {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(NotchSpot.self, from: $0) } ?? NotchSpot()
    }
}

@MainActor
final class NotchPosition: ObservableObject {
    static let shared = NotchPosition()

    @Published var locked = UserDefaults.standard.object(forKey: "nook.position.locked") as? Bool ?? true {
        didSet { UserDefaults.standard.set(locked, forKey: "nook.position.locked") }
    }
    /// It follows the mouse right now.
    @Published var moving = false

    func reset() { AppState.shared.islandPlacement = .notch }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(IslandPlacement.spot), forKey: NotchSpot.key)
    }
}

/// Right click on the closed notch, or on the top strip of the open one.
struct NotchPositionMenu: View {
    @ObservedObject var state: AppState
    @ObservedObject private var position = NotchPosition.shared

    var body: some View {
        Button(position.locked ? tr("Déverrouiller la position") : tr("Verrouiller la position"), systemImage: position.locked ? "lock.open" : "lock") {
            position.locked.toggle()
        }
        if state.islandPlacement != .notch { Button(tr("Remettre à l’encoche")) { position.reset() } }
    }
}

/// The notch's shape, turned towards the edge it hangs from. At the bottom of the screen it floats a
/// little above the edge: a pill instead, its four corners rounded the same.
struct EdgeNotchShape: Shape {
    var edge: NotchSpot.Edge
    var flare: CGFloat
    var corner: CGFloat
    var floating = true

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(flare, corner) }
        set { (flare, corner) = (newValue.first, newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        if floating && edge == .bottom {
            let r = min(corner, rect.width / 2, rect.height / 2)
            return Path(roundedRect: rect, cornerRadius: r, style: .continuous)
        }
        let side = edge == .left || edge == .right
        let size = side ? CGSize(width: rect.height, height: rect.width) : rect.size
        let notch = NookNotchShape(topCornerRadius: flare, bottomCornerRadius: corner).path(in: CGRect(origin: .zero, size: size))
        switch edge {
        case .top:    return notch.applying(.init(translationX: rect.minX, y: rect.minY))
        case .bottom: return notch.applying(.init(a: 1, b: 0, c: 0, d: -1, tx: rect.minX, ty: rect.maxY))
        case .left:   return notch.applying(.init(a: 0, b: 1, c: 1, d: 0, tx: rect.minX, ty: rect.minY))
        case .right:  return notch.applying(.init(a: 0, b: 1, c: -1, d: 0, tx: rect.maxX, ty: rect.minY))
        }
    }
}

/// The island, the floating buttons and the messages, for a notch on an edge of the screen.
struct EdgeLayout: Layout {
    /// Not read below, where the placement is: they tell SwiftUI to place everything again.
    let spot: NotchSpot
    let screen: CGRect
    /// Where the floating buttons are.
    let buttons: FloatingButtons.Place

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let size = subviews[0].sizeThatFits(.unspecified)
        let panel = IslandPlacement.edge.islandRect(panelSize: bounds.size, size: size)
        let island = CGRect(x: bounds.minX + panel.minX, y: bounds.maxY - panel.maxY, width: size.width, height: size.height)
        subviews[0].place(at: island.origin, proposal: .init(size))

        let above = IslandPlacement.buttonsAbove(panel)
        let gap: CGFloat = 8
        var y = above ? island.minY - gap : island.maxY + gap
        let row = subviews[1].sizeThatFits(.unspecified)
        if spot.isSide {
            let top = FloatingButtons.columnTop(buttons, length: row.height, from: island.minY, to: island.maxY, isUp: false)
            subviews[1].place(at: CGPoint(x: spot.edge == .left ? island.maxX + gap : island.minX - gap, y: top),
                              anchor: spot.edge == .left ? .topLeading : .topTrailing, proposal: .init(row))
        } else {
            subviews[1].place(at: CGPoint(x: island.midX, y: y), anchor: above ? .bottom : .top, proposal: .init(row))
            if row.height > 0 { y += (above ? -1 : 1) * (row.height + gap) }
        }

        let message = subviews[2].sizeThatFits(.unspecified)
        if spot.isSide && size.width < 100 {
            subviews[2].place(at: CGPoint(x: spot.edge == .left ? island.maxX + gap : island.minX - gap, y: island.midY),
                              anchor: spot.edge == .left ? .leading : .trailing, proposal: .init(message))
        } else {
            let half = message.width / 2
            subviews[2].place(at: CGPoint(x: max(bounds.minX + half, min(island.midX, bounds.maxX - half)), y: y),
                              anchor: above ? .bottom : .top, proposal: .init(message))
        }
    }
}
