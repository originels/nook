#if !APPSTORE
import AppKit
import SwiftUI

// MARK: - The Touch Bar's pieces
// The notch's own drawings on the bar's thirty points: pure black, no grey buttons.

/// A SwiftUI view in the bar.
class TouchBarFace: NSView {
    init(_ face: AnyView) {
        super.init(frame: .zero)
        hold(face)
    }
    required init?(coder: NSCoder) { nil }
}

private extension NSView {
    @discardableResult func hold(_ face: AnyView) -> NSView {
        let host = TouchBarHost(rootView: AnyView(face.frame(height: 30).fixedSize().environment(\.colorScheme, .dark)))
        host.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host)
        NSLayoutConstraint.activate([host.leadingAnchor.constraint(equalTo: leadingAnchor), host.trailingAnchor.constraint(equalTo: trailingAnchor),
                                     host.centerYAnchor.constraint(equalTo: centerYAnchor), heightAnchor.constraint(equalToConstant: 30)])
        return host
    }

    func holdWidth(_ width: CGFloat) {
        if let old = constraints.first(where: { $0.identifier == "nook.width" }) { old.constant = width; return }
        let new = widthAnchor.constraint(equalToConstant: width)
        new.identifier = "nook.width"
        new.isActive = true
    }
}

/// It only draws: the touch is for the button under it.
private final class TouchBarHost: NSHostingView<AnyView> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A button of the bar, without macOS's grey shape.
final class TouchBarKey: NSButton {
    private var face: NSView?

    init(_ label: String, target: AnyObject, action: Selector, face: AnyView) {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        self.target = target
        self.action = action
        setAccessibilityLabel(label)
        self.face = hold(face)
    }
    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 30) }
    override var isHighlighted: Bool { didSet { face?.alphaValue = isHighlighted ? 0.5 : 1 } }
}

private enum Ink {
    static let main = Color(hex: "#F5F6F8")
    static let line = Color.white.opacity(0.14)
}

/// The closed notch's counter.
struct TouchBarUsage: View {
    @ObservedObject private var usage = AIUsageManager.shared
    var body: some View {
        CompactNotchSpeedometerView(snapshot: NookTouchBar.shared.quota ?? .placeholder(.claude), showValue: true, scale: 1.08, showsActivity: false)
            .frame(width: 42)
    }
}

/// The cover, the title and the artist, and the bars that move with the music.
struct TouchBarTrack: View {
    @ObservedObject private var media = NotchMediaCenter.shared
    var body: some View {
        let track = media.currentState
        HStack(spacing: 8) {
            Group {
                if let art = track.artwork {
                    Image(nsImage: art).resizable().scaledToFill()
                } else {
                    Image(systemName: "music.note").font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
                        .frame(width: 26, height: 26)
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Ink.line, lineWidth: 0.75))
                }
            }
            .frame(width: 26, height: 26)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            VStack(alignment: .leading, spacing: 0) {
                Text(track.hasTrack ? track.title : tr("Musique")).font(.system(size: 12, weight: .semibold)).foregroundColor(Ink.main)
                if !track.artist.isEmpty { Text(track.artist).font(.system(size: 10)).foregroundColor(Color(white: 0.62)) }
            }
            .lineLimit(1)
            .frame(maxWidth: 150, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            NookMusicBarsView(isPlaying: track.isPlaying, tint: track.isPlaying ? track.effectiveTint : .gray)
        }
        .padding(.horizontal, 4)
    }
}

struct TouchBarTransport: View {
    /// nil: play or pause.
    let symbol: String?
    let size: CGFloat
    @ObservedObject private var media = NotchMediaCenter.shared
    var body: some View {
        Image(systemName: symbol ?? (media.currentState.isPlaying ? "pause.fill" : "play.fill"))
            .font(.system(size: size, weight: .semibold))
            .foregroundColor(.white.opacity(symbol == nil ? 1 : 0.9))
            .frame(width: 40, height: 30)
    }
}

/// The open notch's round buttons.
struct TouchBarChip: View {
    let symbol: String
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundColor(Ink.main)
            .frame(width: 28, height: 28)
            .overlay(Circle().strokeBorder(Ink.line, lineWidth: 0.75))
            .padding(.horizontal, 3)
    }
}

struct TouchBarPill: View {
    let text: String
    let symbol: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold))
            Text(text).font(.system(size: 12, weight: .semibold).monospacedDigit()).lineLimit(1).frame(maxWidth: 110).fixedSize()
        }
        .foregroundColor(Ink.main)
        .padding(.horizontal, 11)
        .frame(height: 28)
        .overlay(Capsule().strokeBorder(Ink.line, lineWidth: 0.75))
    }
}

/// A page, an app, a site or a Shortcut.
struct TouchBarAction: View {
    let piece: TouchBarPiece
    var body: some View {
        switch piece.action?.kind {
        case .app:
            Image(nsImage: NSWorkspace.shared.icon(forFile: piece.action?.value ?? "")).resizable().frame(width: 26, height: 26).frame(width: 34)
        case .link, .shortcut:
            TouchBarPill(text: String(piece.title.prefix(18)), symbol: piece.symbol)
        default:
            TouchBarChip(symbol: piece.symbol)
        }
    }
}

struct TouchBarTimer: View {
    @ObservedObject private var clock = NotchClock.shared
    var body: some View {
        if clock.ringing != nil {
            TouchBarPill(text: tr("Arrêter"), symbol: "bell.fill")
        } else if clock.timerEnd != nil {
            TimelineView(.periodic(from: .now, by: 1)) { now in
                TouchBarPill(text: NotchClock.show(clock.timerLeft(at: now.date)), symbol: "pause.fill")
            }
        } else {
            TouchBarPill(text: NotchClock.show(clock.timerIsSet ? clock.timerLeft(at: .now) : clock.timerLength), symbol: clock.timerIsSet ? "play.fill" : "timer")
        }
    }
}

struct TouchBarBattery: View {
    @ObservedObject private var battery = NotchBatteryMonitor.shared
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: battery.isCharging ? "battery.100percent.bolt" : battery.level > 87 ? "battery.100percent" : battery.level > 62 ? "battery.75percent"
                  : battery.level > 37 ? "battery.50percent" : "battery.25percent")
                .font(.system(size: 14, weight: .medium))
            Text("\(battery.level)%").font(.system(size: 12, weight: .semibold).monospacedDigit())
        }
        .foregroundColor(battery.isLowBattery ? Color(hex: "#FF453A") : Ink.main)
        .padding(.horizontal, 4)
    }
}

struct TouchBarTime: View {
    var body: some View {
        TimelineView(.everyMinute) { now in
            Text(now.date.formatted(date: .omitted, time: .shortened)).font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundColor(Ink.main)
        }
        .padding(.horizontal, 4)
    }
}

/// What the AI asks for, as in the notch.
struct TouchBarAsk: View {
    let asking: ApprovalInfo
    var body: some View {
        let isPlan = asking.tool == "ExitPlanMode"
        HStack(spacing: 9) {
            if let provider = LiveCodeFeed.provider(for: asking.pillId) {
                AIProviderLogoView(provider: provider, size: 18)
            } else {
                Image(systemName: "hand.raised.fill").font(.system(size: 13))
            }
            Text(isPlan ? tr("Plan prêt") : asking.tool).font(.system(size: 12.5, weight: .semibold))
            if !isPlan, let line = asking.command.split(whereSeparator: \.isNewline).first {
                Text(line.count > 46 ? line.prefix(45) + "…" : line).font(.system(size: 11.5, design: .monospaced)).foregroundColor(Color(hex: "#D6DAE3"))
            }
        }
        .lineLimit(1)
        .foregroundColor(Ink.main)
        .padding(.horizontal, 6)
    }
}

struct TouchBarAnswer: View {
    let title: String
    let primary: Bool
    var body: some View {
        Text(title)
            .font(.system(size: 12.5, weight: .semibold))
            .padding(.horizontal, 18)
            .frame(height: 28)
            .foregroundColor(primary ? .black : .white)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(primary ? Ink.main : Color.white.opacity(0.1)))
    }
}

// MARK: - Level

/// The volume or the brightness: the side notch's bar, under the finger.
final class TouchBarLevel: NSStackView {
    enum Kind { case volume, brightness }
    private let kind: Kind, icon = NSImageView(), slider: HeldSlider

    init(_ kind: Kind, target: AnyObject, action: Selector) {
        self.kind = kind
        slider = HeldSlider(frame: .zero)
        super.init(frame: .zero)
        slider.cell = CapsuleCell()
        slider.minValue = 0
        slider.maxValue = 1
        slider.isContinuous = true
        slider.target = target
        slider.action = action
        slider.setAccessibilityLabel(kind == .volume ? "Volume" : tr("Luminosité"))
        icon.contentTintColor = .white
        icon.symbolConfiguration = .init(pointSize: 13, weight: .semibold)
        icon.holdWidth(22)
        slider.holdWidth(110)
        slider.heightAnchor.constraint(equalToConstant: 30).isActive = true
        spacing = 6
        [icon, slider].forEach(addArrangedSubview)
    }
    required init?(coder: NSCoder) { nil }

    func reload() {
        let out = AudioManager.shared.defaultOutputDevice
        let value = kind == .volume ? (out?.volume ?? 0.5) : (ScreenBrightness.level ?? 0.5)
        let symbol = kind == .brightness ? "sun.max.fill" : out?.isMuted == true ? "speaker.slash.fill" : "speaker.wave.2.fill"
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        // Under the finger, what the Mac says is already late: the bar would jump back.
        if Date().timeIntervalSince(slider.lastMove) > 1, abs(slider.floatValue - value) > 0.005 { slider.floatValue = value }
    }
}

private final class HeldSlider: NSSlider {
    private(set) var lastMove = Date.distantPast
    override func sendAction(_ action: Selector?, to target: Any?) -> Bool {
        lastMove = .now
        needsDisplay = true
        return super.sendAction(action, to: target)
    }
}

private final class CapsuleCell: NSSliderCell {
    override func drawBar(inside rect: NSRect, flipped: Bool) {
        let bar = NSRect(x: rect.minX, y: rect.midY - 4, width: rect.width, height: 8)
        let shape = NSBezierPath(roundedRect: bar, xRadius: 4, yRadius: 4)
        NSColor(white: 1, alpha: 0.18).setFill()
        shape.fill()
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        NSColor.white.setFill()
        NSRect(x: bar.minX, y: bar.minY, width: bar.width * CGFloat((doubleValue - minValue) / (maxValue - minValue)), height: 8).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
    override func drawKnob(_ rect: NSRect) {}
}

// MARK: - Apps

/// The open apps, scrolling: a touch brings one to the front.
final class TouchBarApps: NSScrollView {
    private let row = NSStackView()
    private var shown: [pid_t] = []

    init() {
        super.init(frame: .zero)
        drawsBackground = false
        hasHorizontalScroller = false
        row.spacing = 0
        documentView = row
    }
    required init?(coder: NSCoder) { nil }

    func reload() {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if apps.map(\.processIdentifier) != shown {
            shown = apps.map(\.processIdentifier)
            row.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for app in apps {
                let key = TouchBarKey(app.localizedName ?? "App", target: self, action: #selector(press),
                                      face: AnyView(Image(nsImage: app.icon ?? NSImage()).resizable().frame(width: 26, height: 26).frame(width: 34)))
                key.tag = Int(app.processIdentifier)
                row.addArrangedSubview(key)
            }
            let width = CGFloat(apps.count) * 34
            row.setFrameSize(NSSize(width: width, height: 30))
            holdWidth(min(238, width))
        }
        for key in row.arrangedSubviews { key.alphaValue = key.tag == Int(front ?? 0) ? 1 : 0.5 }
    }

    @objc private func press(_ sender: NSButton) {
        guard let app = NSRunningApplication(processIdentifier: pid_t(sender.tag)), let url = app.bundleURL else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
}
#endif
