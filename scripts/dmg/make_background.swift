// swiftc scripts/dmg/make_background.swift -o /tmp/dmgbg && /tmp/dmgbg bg.png 1 docs/assets/mark-white.svg && /tmp/dmgbg bg@2x.png 2 docs/assets/mark-white.svg
// && tiffutil -cathidpicheck bg.png bg@2x.png -out scripts/dmg/background.tiff   (the window of Nook.dmg, 640 × 400 points)
import AppKit
let args = CommandLine.arguments
let out = args[1], k = CGFloat(Double(args[2])!)
let cat = NSImage(contentsOf: URL(fileURLWithPath: args[3]))!
let W: CGFloat = 640, H: CGFloat = 400
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * k), pixelsHigh: Int(H * k), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSColor.black.setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
let white = NSColor(white: 0.96, alpha: 1), grey = NSColor(white: 0.55, alpha: 1)
let p = NSMutableParagraphStyle(); p.alignment = .center

// A Mac's notch at the top, the way Nook draws it: the cat on the left wing, "Nook" on the right.
let nw: CGFloat = 250, nh: CGFloat = 34, ear: CGFloat = 8, r: CGFloat = 14
let x0 = (W - nw) / 2, top = H
let notch = NSBezierPath()
notch.move(to: NSPoint(x: x0 - ear, y: top))
notch.curve(to: NSPoint(x: x0, y: top - ear), controlPoint1: NSPoint(x: x0 - ear / 2, y: top), controlPoint2: NSPoint(x: x0, y: top - ear / 2))
notch.line(to: NSPoint(x: x0, y: top - nh + r))
notch.appendArc(withCenter: NSPoint(x: x0 + r, y: top - nh + r), radius: r, startAngle: 180, endAngle: 270)
notch.line(to: NSPoint(x: x0 + nw - r, y: top - nh))
notch.appendArc(withCenter: NSPoint(x: x0 + nw - r, y: top - nh + r), radius: r, startAngle: 270, endAngle: 360)
notch.line(to: NSPoint(x: x0 + nw, y: top - ear))
notch.curve(to: NSPoint(x: x0 + nw + ear, y: top), controlPoint1: NSPoint(x: x0 + nw, y: top - ear / 2), controlPoint2: NSPoint(x: x0 + nw + ear / 2, y: top))
NSColor(white: 0.07, alpha: 1).setFill(); notch.fill()
NSColor(white: 1, alpha: 0.14).setStroke(); notch.lineWidth = 1; notch.stroke()
cat.draw(in: NSRect(x: x0 + 18, y: top - nh + 8, width: 20, height: 18))
let word: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: white]
("Nook" as NSString).draw(at: NSPoint(x: x0 + nw - 52, y: top - nh + 9), withAttributes: word)

// title
let title: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 24, weight: .bold), .foregroundColor: white, .paragraphStyle: p, .kern: -0.3]
("Drag Nook to Applications" as NSString).draw(in: NSRect(x: 0, y: H - 98, width: W, height: 34), withAttributes: title)

// a curved, dashed arrow between the two icons (centred at x 170 and 470, y 215 from the top)
let y = H - 215
let a = NSBezierPath()
a.move(to: NSPoint(x: 258, y: y + 4))
a.curve(to: NSPoint(x: 378, y: y + 4), controlPoint1: NSPoint(x: 290, y: y + 40), controlPoint2: NSPoint(x: 346, y: y + 40))
a.lineWidth = 2.5; a.lineCapStyle = .round
a.setLineDash([1, 9], count: 2, phase: 0)
white.setStroke(); a.stroke()
let head = NSBezierPath()
head.move(to: NSPoint(x: 378, y: y + 19)); head.line(to: NSPoint(x: 380, y: y + 3)); head.line(to: NSPoint(x: 364, y: y + 6))
head.lineWidth = 2.5; head.lineCapStyle = .round; head.lineJoinStyle = .round; head.stroke()

// footer
let sub: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12.5, weight: .regular), .foregroundColor: grey, .paragraphStyle: p]
("Then open Nook from Applications. It lives in your notch." as NSString).draw(in: NSRect(x: 0, y: 66, width: W, height: 18), withAttributes: sub)
let site: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor(white: 0.38, alpha: 1), .paragraphStyle: p]
("originels.github.io/nook" as NSString).draw(in: NSRect(x: 0, y: 26, width: W, height: 16), withAttributes: site)
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
