import CoreGraphics

/// Mark is a cat: the round body every animation was made for, with two ears. They belong to the same
/// outline, so whatever moves, squashes, tilts or tints the body does it to them too.
enum CatEars {
    /// The two ears for a body of half-size `rx` × `ry` centred on zero, y going down. `look` is how far the
    /// head is turned (-1…1), `up` how much they stand out (0: hidden in the body).
    static func path(rx: CGFloat, ry: CGFloat, look: CGFloat = 0, up: CGFloat = 1) -> CGPath {
        let path = CGMutablePath()
        guard up > 0.01 else { return path }
        for side: CGFloat in [-1, 1] {
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: (side * x + look * 0.09 * max(0, -y - 0.3)) * rx, y: y * ry) }
            let outer = at(0.985, -0.30), inner = at(0.18, -0.90), low = at(0.5, -0.2)
            let tip = at(0.88, -0.60 - 0.98 * up)
            // Both turn the same way as the body, so that the shapes add up.
            let (from, to) = side < 0 ? (outer, inner) : (inner, outer)
            path.move(to: from)
            path.addArc(tangent1End: tip, tangent2End: to, radius: 0.17 * ry)
            path.addLine(to: to)
            path.addLine(to: low)
            path.closeSubpath()
        }
        return path
    }
}
