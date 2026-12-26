import AppKit
import QuartzCore
import SwiftUI

// MARK: - NotchTravel
// While the notch is moved, a drawing stands in for it: it runs along the screen's border after the
// hand on a spring, stretches a little with its speed and bends round the corners. Put down, it
// settles and the real notch takes its place again.

/// The screen's border as one line, clockwise from the top left corner (y down).
struct NotchTrack: Equatable {
    var size: CGSize
    var length: CGFloat { 2 * (size.width + size.height) }

    func wrapped(_ place: CGFloat) -> CGFloat {
        let rest = place.truncatingRemainder(dividingBy: length)
        return rest < 0 ? rest + length : rest
    }

    /// The shortest way from one place to another.
    func gap(from: CGFloat, to: CGFloat) -> CGFloat {
        let gap = wrapped(to - from)
        return gap > length / 2 ? gap - length : gap
    }

    func place(of spot: NotchSpot) -> CGFloat {
        switch spot.edge {
        case .top:    spot.along * size.width
        case .right:  size.width + (1 - spot.along) * size.height
        case .bottom: size.width + size.height + (1 - spot.along) * size.width
        case .left:   2 * size.width + size.height + spot.along * size.height
        }
    }

    /// The edge it is on, the point of the border and the way along the edge.
    private func border(_ place: CGFloat) -> (edge: NotchSpot.Edge, point: CGPoint) {
        let t = wrapped(place), w = size.width, h = size.height
        if t < w { return (.top, CGPoint(x: t, y: 0)) }
        if t < w + h { return (.right, CGPoint(x: w, y: t - w)) }
        if t < 2 * w + h { return (.bottom, CGPoint(x: 2 * w + h - t, y: h)) }
        return (.left, CGPoint(x: 0, y: length - t))
    }
    func edge(at place: CGFloat) -> NotchSpot.Edge { border(place).edge }

    /// Clockwise: top right, bottom right, bottom left, top left.
    private var corners: [CGFloat] { [size.width, size.width + size.height, 2 * size.width + size.height, 0] }

    /// How far the nearest corner is.
    func toCorner(_ place: CGFloat) -> CGFloat {
        corners.map { abs(gap(from: place, to: $0)) }.min()!
    }

    /// The point `depth` into the screen from `place`.
    func point(_ place: CGFloat, depth: CGFloat) -> CGPoint {
        let (edge, p) = border(place)
        return switch edge {
        case .top:    CGPoint(x: p.x, y: depth)
        case .bottom: CGPoint(x: p.x, y: size.height - depth)
        case .left:   CGPoint(x: depth, y: p.y)
        case .right:  CGPoint(x: size.width - depth, y: p.y)
        }
    }

    /// At rest it stays this far from the corners.
    static let cornerRoom: CGFloat = 14

    /// The notch's own shape on the border, its middle at `place`; in a corner, a part of it on each edge.
    func outline(at place: CGFloat, length: CGFloat, depth: CGFloat) -> CGPath {
        let corner = IslandConst.roundedCorner + (IslandConst.expandedCorner - IslandConst.roundedCorner) * min(1, max(0, (depth - 42) / 120))
        for (index, at) in corners.enumerated() {
            let way = gap(from: place, to: at)
            // What is on the edge before the corner, and on the one after it.
            let before = length / 2 + way, after = length / 2 - way
            if min(before, after) > 0 {
                return turning(index, before: before, after: after, depth: depth, corner: corner)
            }
        }
        let side = edge(at: place) == .left || edge(at: place) == .right
        let middle = point(place, depth: depth / 2), box = side ? CGSize(width: depth, height: length) : CGSize(width: length, height: depth)
        return EdgeNotchShape(edge: edge(at: place), flare: IslandConst.closedTopCorner, corner: corner, floating: false)
            .path(in: CGRect(x: middle.x - box.width / 2, y: middle.y - box.height / 2, width: box.width, height: box.height)).cgPath
    }

    /// Round a corner: the two parts run into each other like a liquid. Drawn for the top right one
    /// (the corner at zero, x to the right, y down), then turned.
    private func turning(_ index: Int, before: CGFloat, after: CGFloat, depth: CGFloat, corner: CGFloat) -> CGPath {
        let flare = IslandConst.closedTopCorner, out: CGFloat = 60
        let a = max(before - flare, depth), b = max(after - flare, depth), far = max(a, b) + out
        // The hollows against the screen's edges are wider while it turns.
        let t = min(1, min(before, after) / 30), hollow = flare + 10 * t * t * (3 - 2 * t)
        let shape = Self.rounded([(CGPoint(x: -far, y: -out), 0), (CGPoint(x: -far, y: 0), 0), (CGPoint(x: -a, y: 0), hollow),
                                  (CGPoint(x: -a, y: depth), corner), (CGPoint(x: -depth, y: b), corner),
                                  (CGPoint(x: 0, y: b), hollow), (CGPoint(x: 0, y: far), 0), (CGPoint(x: out, y: far), 0),
                                  (CGPoint(x: out, y: -out), 0)])
        let w = size.width, h = size.height
        var turn = switch index {
        case 0:  CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: w, ty: 0)
        case 1:  CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: w, ty: h)
        case 2:  CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 0, ty: h)
        default: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0)
        }
        return shape.copy(using: &turn) ?? shape
    }

    /// Lying on the border at `place`: x along it (the way the track goes), y into the screen.
    func frame(at place: CGFloat) -> CGAffineTransform {
        let p = point(place, depth: 0)
        return switch edge(at: place) {
        case .top:    CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: p.x, ty: p.y)
        case .right:  CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: p.x, ty: p.y)
        case .bottom: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: p.x, ty: p.y)
        case .left:   CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: p.x, ty: p.y)
        }
    }

    /// A drop of `length` and `depth`, `lift` away from the edge, its middle at `x` (border frame).
    /// `round` goes from the notch (0: square top, little curves joining it to the edge) to a pill (1).
    static func drop(x: CGFloat = 0, length: CGFloat, depth: CGFloat, lift: CGFloat, round: CGFloat, bottom: CGFloat) -> CGPath {
        let x0 = x - length / 2, x1 = x + length / 2, y0 = lift, y1 = lift + depth
        let pill = min(depth / 2, length / 2, max(IslandConst.expandedCorner, 22))
        let ear = IslandConst.closedTopCorner * max(0, 1 - 2 * round)
        let top = min(pill * max(0, 2 * round - 1), depth / 2)
        let low = min(bottom + (pill - bottom) * round, depth / 2, length / 2)
        let p = CGMutablePath()
        if ear > 0.01 {
            p.move(to: CGPoint(x: x0 - ear, y: y0))
            p.addLine(to: CGPoint(x: x1 + ear, y: y0))
            p.addQuadCurve(to: CGPoint(x: x1, y: y0 + ear), control: CGPoint(x: x1, y: y0))
        } else {
            p.move(to: CGPoint(x: x0 + top, y: y0))
            p.addArc(tangent1End: CGPoint(x: x1, y: y0), tangent2End: CGPoint(x: x1, y: y1), radius: top)
        }
        p.addArc(tangent1End: CGPoint(x: x1, y: y1), tangent2End: CGPoint(x: x0, y: y1), radius: low)
        p.addArc(tangent1End: CGPoint(x: x0, y: y1), tangent2End: CGPoint(x: x0, y: y0), radius: low)
        if ear > 0.01 {
            p.addLine(to: CGPoint(x: x0, y: y0 + ear))
            p.addQuadCurve(to: CGPoint(x: x0 - ear, y: y0), control: CGPoint(x: x0, y: y0))
        } else {
            p.addArc(tangent1End: CGPoint(x: x0, y: y0), tangent2End: CGPoint(x: x1, y: y0), radius: top)
        }
        p.closeSubpath()
        return p
    }

    /// How far inside (negative) or outside a rounded rectangle a point is.
    static func distance(_ x: CGFloat, _ y: CGFloat, to box: CGRect, radius: CGFloat) -> CGFloat {
        let r = min(radius, box.width / 2, box.height / 2)
        let qx = abs(x - box.midX) - (box.width / 2 - r), qy = abs(y - box.midY) - (box.height / 2 - r)
        return hypot(max(qx, 0), max(qy, 0)) + min(max(qx, qy), 0) - r
    }

    /// A polygon with each of its corners rounded, as much as its sides allow.
    private static func rounded(_ all: [(at: CGPoint, radius: CGFloat)]) -> CGPath {
        var points: [(at: CGPoint, radius: CGFloat)] = []
        for p in all where points.last.map({ hypot($0.at.x - p.at.x, $0.at.y - p.at.y) > 0.5 }) ?? true { points.append(p) }
        let path = CGMutablePath()
        path.move(to: points[0].at)
        for i in 1..<points.count {
            let p = points[i].at, last = points[i - 1].at, next = points[(i + 1) % points.count].at
            let v = CGVector(dx: p.x - last.x, dy: p.y - last.y), w = CGVector(dx: next.x - p.x, dy: next.y - p.y)
            let bend = abs(atan2(v.dx * w.dy - v.dy * w.dx, v.dx * w.dx + v.dy * w.dy))
            let room = min(hypot(v.dx, v.dy), hypot(w.dx, w.dy)) / 2
            let radius = bend < 0.02 ? 0 : min(points[i].radius, room / tan(bend / 2))
            if radius < 0.1 { path.addLine(to: p) } else { path.addArc(tangent1End: p, tangent2End: next, radius: radius) }
        }
        path.closeSubpath()
        return path
    }
}

/// A value pulled by a spring.
struct NotchSpring {
    var value: CGFloat
    var speed: CGFloat = 0

    mutating func move(by gap: CGFloat, in time: CGFloat, response: CGFloat, damping: CGFloat) {
        let pull = 2 * .pi / response, steps = 4, dt = time / CGFloat(steps)
        var left = gap
        for _ in 0..<steps {
            speed += (pull * pull * left - 2 * damping * pull * speed) * dt
            value += speed * dt
            left -= speed * dt
        }
    }
}

@MainActor
final class NotchTravel: NSObject {
    /// Where it goes: the middle's place on the border, and the size it has there.
    struct Goal: Equatable {
        var place: CGFloat
        var length: CGFloat
        var depth: CGFloat
        /// At the Mac's own notch, whose width is left free in the middle.
        var home: CGFloat?
    }

    /// The Mac's own notch (or, without one, the island's place): the drop it leaves and joins again.
    struct Home {
        var size: CGSize
        /// Below the top: 0 under a notch, a few points for a Dynamic Island.
        var lift: CGFloat
        var notch: Bool
    }

    var goal: Goal
    private let track: NotchTrack
    private let home: Home
    private var place: NotchSpring
    private var length: NotchSpring
    private var depth: NotchSpring
    /// Away from the edge, and how much of a pill it is (0 the notch, 1 a pill).
    private var lift: NotchSpring
    private var round: NotchSpring
    private let panel: NSPanel
    private let shape = CAShapeLayer()
    /// Near its own notch: the two drops drawn as one liquid.
    private let melt = CALayer()
    private var content: NSView?
    private var contentGoal: (vertical: Bool, home: CGFloat?)?
    private var link: CADisplayLink?
    private var last: CFTimeInterval?
    private var landed: (() -> Void)?

    /// `lift` and `round`: how it is at the start (away from the edge, and how much of a pill).
    init(from start: Goal, lift startLift: CGFloat, round startRound: CGFloat, home: Home, on screen: NSScreen, like island: NSPanel) {
        goal = start
        self.home = home
        track = NotchTrack(size: screen.frame.size)
        (place, length, depth) = (.init(value: start.place), .init(value: start.length), .init(value: start.depth))
        (lift, round) = (.init(value: startLift), .init(value: startRound))
        panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = island.level
        panel.sharingType = island.sharingType
        panel.collectionBehavior = island.collectionBehavior
        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        shape.fillColor = .black
        shape.contentsScale = screen.backingScaleFactor
        view.layer?.addSublayer(shape)
        melt.contentsScale = 1
        melt.isHidden = true
        view.layer?.addSublayer(melt)
        panel.contentView = view
        panel.setFrame(screen.frame, display: false)
        draw()
        panel.orderFrontRegardless()
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Put down: it settles where it goes, then `done`.
    func land(_ done: @escaping () -> Void) { landed = done }

    func close() {
        link?.invalidate()
        link = nil
        panel.orderOut(nil)
    }

    @objc private func tick(_ link: CADisplayLink) {
        let time = CGFloat(min(max(link.timestamp - (last ?? link.timestamp - link.duration), 0), 1.0 / 30))
        last = link.timestamp
        let gap = track.gap(from: place.value, to: goal.place)
        // Along the bottom it floats; it hugs the corners and the other edges.
        let corner = track.toCorner(place.value) < max(20, length.value) / 2 + 4
        let (liftGoal, roundGoal): (CGFloat, CGFloat) = goal.home != nil
            ? (home.notch ? (0, 0) : (home.lift, 1))
            : corner || track.edge(at: place.value) != .bottom ? (0, 0) : (IslandPlacement.bottomGap, 1)
        let still = abs(gap) < 0.3 && abs(place.speed) < 6 && abs(goal.length - length.value) < 0.3 && abs(goal.depth - depth.value) < 0.3
            && abs(liftGoal - lift.value) < 0.2 && abs(roundGoal - round.value) < 0.01
        if still {
            (place, length, depth) = (.init(value: goal.place), .init(value: goal.length), .init(value: goal.depth))
            (lift, round) = (.init(value: liftGoal), .init(value: roundGoal))
        } else {
            lift.move(by: liftGoal - lift.value, in: time, response: 0.34, damping: 0.7)
            round.move(by: roundGoal - round.value, in: time, response: 0.3, damping: 0.9)
            // Brisk in the hand, gentler once let go.
            let (response, damping): (CGFloat, CGFloat) = landed == nil ? (0.2, 0.84) : (0.3, 0.76)
            place.move(by: gap, in: time, response: response, damping: damping)
            length.move(by: goal.length - length.value, in: time, response: 0.3, damping: 0.86)
            depth.move(by: goal.depth - depth.value, in: time, response: 0.3, damping: 0.86)
        }
        draw()
        if still, let done = landed {
            landed = nil
            link.invalidate()
            self.link = nil
            done()
        }
    }

    private func draw() {
        let stretch = 0.14 * min(1, abs(place.speed) / 2600)
        let long = max(20, length.value) * (1 + stretch), deep = max(8, depth.value) * (1 - stretch * 0.6)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // The layer's y goes up.
        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: track.size.height)
        if let liquid = liquid(long: long, deep: deep) {
            shape.path = nil
            melt.contents = liquid.image
            melt.frame = CGRect(x: liquid.frame.minX, y: track.size.height - liquid.frame.maxY,
                                width: liquid.frame.width, height: liquid.frame.height)
            melt.isHidden = false
        } else {
            melt.isHidden = true
            melt.contents = nil
            shape.path = outline(long: long, deep: deep).copy(using: &flip)
        }
        drawContent(long: long, deep: deep)
        CATransaction.commit()
    }

    /// What is drawn (y down): the notch on the border, or a drop floating a little away from it.
    private func outline(long: CGFloat, deep: CGFloat) -> CGPath {
        let up = max(0, lift.value), r = min(1, max(0, round.value))
        if up < 0.05 && r < 0.01 { return track.outline(at: place.value, length: long, depth: deep) }
        let drop = NotchTrack.drop(length: long, depth: deep, lift: up, round: r, bottom: IslandConst.roundedCorner)
        var at = track.frame(at: place.value)
        return drop.copy(using: &at) ?? drop
    }

    /// Near its own notch, the two drops as one liquid: a neck grows between them, they run into one,
    /// and going away the neck stretches thin and breaks. A smooth union of their two outlines, drawn
    /// in the small part of the screen around them (y down).
    private func liquid(long: CGFloat, deep: CGFloat) -> (image: CGImage, frame: CGRect)? {
        let up = max(0, lift.value), r = min(1, max(0, round.value))
        guard track.edge(at: place.value) == .top else { return nil }
        let pull: CGFloat = 46
        let me = track.point(place.value, depth: 0).x, homeX = track.size.width / 2
        let apart = abs(me - homeX) - long / 2 - home.size.width / 2
        // Once well inside its own notch, the notch's outline takes over.
        guard apart < pull * 1.5, apart > -min(long, home.size.width) / 2 || up > 0.05 || r > 0.01 else { return nil }
        // Without a notch the home is a little drop that grows as the other comes near.
        let grow = home.notch ? 1 : min(1, max(0, 1 - apart / (pull * 3)))
        let homeWidth = home.size.width * grow, homeHeight = home.size.height * grow
        // Up to the edge, the notches are taller than the screen: their top is out of it.
        let homeBox = home.notch
            ? CGRect(x: homeX - homeWidth / 2, y: -40, width: homeWidth, height: homeHeight + 40)
            : CGRect(x: homeX - homeWidth / 2, y: home.lift + (home.size.height - homeHeight) / 2, width: homeWidth, height: homeHeight)
        let homeRadius = home.notch ? IslandConst.roundedCorner : homeHeight / 2
        let rise = (1 - r) * 40
        let meBox = CGRect(x: me - long / 2, y: up - rise, width: long, height: deep + rise)
        let meRadius = IslandConst.roundedCorner + (min(deep / 2, long / 2, 24) - IslandConst.roundedCorner) * r

        let left = max(0, min(homeBox.minX, meBox.minX) - pull), right = min(track.size.width, max(homeBox.maxX, meBox.maxX) + pull)
        let bottom = max(homeBox.maxY, meBox.maxY) + pull / 2
        let scale: CGFloat = 1  // quick enough to follow the mouse; the layer smooths it
        let w = Int((right - left) * scale), h = Int(bottom * scale)
        guard w > 0, h > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        for j in 0..<h {
            let y = (CGFloat(j) + 0.5) / scale
            for i in 0..<w {
                let x = left + (CGFloat(i) + 0.5) / scale
                let a = NotchTrack.distance(x, y, to: homeBox, radius: homeRadius)
                let b = NotchTrack.distance(x, y, to: meBox, radius: meRadius)
                let k = min(1, max(0, 0.5 + 0.5 * (b - a) / pull))
                let d = b + (a - b) * k - pull * k * (1 - k)
                let alpha = min(1, max(0, 0.5 - d * scale))
                if alpha > 0 { pixels[(j * w + i) * 4 + 3] = UInt8(alpha * 255) }
            }
        }
        guard let data = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return (image, CGRect(x: left, y: 0, width: CGFloat(w) / scale, height: CGFloat(h) / scale))
    }

    /// The logo, the music…: straight, gone while it turns round a corner or changes size.
    private func drawContent(long: CGFloat, deep: CGFloat) {
        let edge = track.edge(at: place.value), vertical = edge == .left || edge == .right
        let here = (vertical: vertical, home: vertical ? nil : goal.home)
        if contentGoal == nil || contentGoal! != here {
            contentGoal = here
            content?.removeFromSuperview()
            let size = vertical ? CGSize(width: goal.depth, height: goal.length) : CGSize(width: goal.length, height: goal.depth)
            let view = NSHostingView(rootView: NookClosedNotchView(state: .shared, width: size.width, height: size.height,
                                                                   physicalNotchWidth: here.home ?? IslandScreenGeometry.onEdge.width,
                                                                   vertical: vertical).preferredColorScheme(.dark))
            view.wantsLayer = true
            view.frame.size = size
            panel.contentView?.addSubview(view)
            content = view
        }
        guard let content else { return }
        let corner = (track.toCorner(place.value) - long / 2 - NotchTrack.cornerRoom) / 30
        let size = abs(goal.length - length.value) + abs(goal.depth - depth.value)
        content.alphaValue = min(1, max(0, 1 + corner)) * max(0, 1 - size / 40)
        content.isHidden = goal.home.map { goal.length <= $0 } ?? false
        let middle = track.point(place.value, depth: max(0, lift.value) + deep / 2)
        content.setFrameOrigin(CGPoint(x: middle.x - content.frame.width / 2, y: track.size.height - middle.y - content.frame.height / 2))
    }
}
