// Draws Nook's icons (the app's, the site's, the menu bar's) from the same cat as in the notch.
// swiftc scripts/make_icons.swift apps/mac/Sources/CoucouKit/CatEars.swift -parse-as-library -o /tmp/make_icons && /tmp/make_icons .
import AppKit

@main struct MakeIcons {
    static func main() throws {
        let root = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
        let assets = root + "/apps/mac/Assets.xcassets"
        for size in [16, 32, 128, 256, 512] {
            try save(app(size), assets + "/AppIcon.appiconset/icon_\(size)x\(size).png")
            try save(app(size * 2), assets + "/AppIcon.appiconset/icon_\(size)x\(size)@2x.png")
        }
        try save(app(256), root + "/docs/assets/nook-icon.png")
        // Without a background: white on a dark page, black on a light one.
        let shape = svgPath()
        func svg(_ inside: String) -> String { "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 256 256\">\(inside)</svg>\n" }
        for (name, text) in [("mark-white", svg("<path fill=\"#fff\" fill-rule=\"evenodd\" d=\"\(shape)\"/>")),
                             ("mark-black", svg("<path fill-rule=\"evenodd\" d=\"\(shape)\"/>")),
                             ("favicon", svg("<style>@media (prefers-color-scheme: dark){path{fill:#fff}}</style><path fill-rule=\"evenodd\" d=\"\(shape)\"/>"))] {
            try text.write(toFile: root + "/docs/assets/\(name).svg", atomically: true, encoding: .utf8)
        }
        try save(tab(64), root + "/docs/assets/favicon.png")
        for (scale, name) in [(1, "menubar"), (2, "menubar@2x"), (3, "menubar@3x")] {
            try save(menuBar(scale), assets + "/MenuBarIcon.imageset/\(name).png")
        }
    }

    /// The cat centred on zero, y going down; its eyes are holes.
    static func cat(rx: CGFloat, eyes: CGFloat = 1) -> (head: CGPath, eyes: CGPath) {
        let ry = rx * 0.772, head = CGMutablePath()
        for i in 0...144 {
            let a = CGFloat(i) / 144 * .pi * 2, c = cos(a), s = sin(a), e: CGFloat = 2 / 2.7
            let p = CGPoint(x: rx * (c < 0 ? -1 : 1) * pow(abs(c), e), y: ry * (s < 0 ? -1 : 1) * pow(abs(s), e))
            i == 0 ? head.move(to: p) : head.addLine(to: p)
        }
        head.closeSubpath()
        head.addPath(CatEars.path(rx: rx, ry: ry))
        let holes = CGMutablePath(), w = rx * 0.25 * eyes, h = rx * 0.36 * eyes
        for side: CGFloat in [-1, 1] {
            holes.addRoundedRect(in: CGRect(x: side * rx * 0.36 - w / 2, y: ry * 0.08 - h / 2, width: w, height: h), cornerWidth: w / 2, cornerHeight: w / 2)
        }
        return (head, holes)
    }

    /// The icon on Apple's grid: 824 of the 1024 points, in a continuous corner.
    static func app(_ pixels: Int) -> CGContext {
        let ctx = canvas(pixels, pixels), k = CGFloat(pixels) / 1024, small = pixels <= 32
        ctx.scaleBy(x: k, y: k)
        let box = CGRect(x: 100, y: 100, width: 824, height: 824)
        let tile = CGPath(roundedRect: box, cornerWidth: 188, cornerHeight: 188, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 22 * k, color: CGColor(gray: 0, alpha: 0.35))
        ctx.addPath(tile); ctx.setFillColor(gray: 0, alpha: 1); ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(tile); ctx.clip()
        // The head alone, with room around it: it looks as large as Discord's in its own tile.
        let mark = cat(rx: small ? 275 : 250, eyes: small ? 1.1 : 1)
        ctx.translateBy(x: 512, y: small ? 558 : 554)
        ctx.addPath(mark.head); ctx.setFillColor(gray: 1, alpha: 1); ctx.fillPath()
        ctx.addPath(mark.eyes); ctx.setFillColor(gray: 0, alpha: 1); ctx.fillPath()
        ctx.restoreGState()

        // A thin edge, so the icon does not vanish on a black desktop.
        ctx.addPath(CGPath(roundedRect: box.insetBy(dx: 3, dy: 3), cornerWidth: 185, cornerHeight: 185, transform: nil))
        ctx.setStrokeColor(gray: 1, alpha: 0.14); ctx.setLineWidth(6); ctx.strokePath()
        return ctx
    }

    /// The head alone, its eyes cut out, in a 256-point square.
    static func svgPath() -> String {
        let mark = cat(rx: 124)
        var move = CGAffineTransform(translationX: 128, y: 150)
        let whole = mark.head.normalized(using: .winding).subtracting(mark.eyes).copy(using: &move)!
        var out = ""
        func p(_ q: CGPoint) -> String { String(format: "%.1f %.1f", q.x, q.y) }
        whole.applyWithBlock { e in
            let q = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: out += "M" + p(q[0])
            case .addLineToPoint: out += "L" + p(q[0])
            case .addQuadCurveToPoint: out += "Q" + p(q[0]) + " " + p(q[1])
            case .addCurveToPoint: out += "C" + p(q[0]) + " " + p(q[1]) + " " + p(q[2])
            case .closeSubpath: out += "Z"
            @unknown default: break
            }
        }
        return out
    }

    /// For the browsers that cannot show the SVG in a tab: white with a thin dark edge, seen on both themes.
    static func tab(_ pixels: Int) -> CGContext {
        let ctx = canvas(pixels, pixels), k = CGFloat(pixels) / 64
        ctx.scaleBy(x: k, y: k)
        ctx.translateBy(x: 32, y: 37.2)
        let mark = cat(rx: 28, eyes: 1.1)
        ctx.setLineJoin(.round)
        ctx.addPath(mark.head); ctx.setStrokeColor(gray: 0.1, alpha: 1); ctx.setLineWidth(5); ctx.strokePath()
        ctx.addPath(mark.head); ctx.setFillColor(gray: 1, alpha: 1); ctx.fillPath()
        ctx.addPath(mark.eyes); ctx.setFillColor(gray: 0.1, alpha: 1); ctx.fillPath()
        return ctx
    }

    /// 24 × 18 points, one colour: macOS tints it.
    static func menuBar(_ scale: Int) -> CGContext {
        let ctx = canvas(24 * scale, 18 * scale)
        ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        ctx.translateBy(x: 12, y: 10.6)
        let mark = cat(rx: 8.6, eyes: 1.1)
        ctx.addPath(mark.head); ctx.setFillColor(gray: 0, alpha: 1); ctx.fillPath()
        ctx.setBlendMode(.clear)
        ctx.addPath(mark.eyes); ctx.fillPath()
        return ctx
    }

    /// A transparent picture, y going down.
    static func canvas(_ width: Int, _ height: Int) -> CGContext {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(height)); ctx.scaleBy(x: 1, y: -1)
        return ctx
    }

    static func save(_ ctx: CGContext, _ path: String) throws {
        let data = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
        try data.write(to: URL(fileURLWithPath: path))
    }
}
