import SwiftUI

/// "Hello" in one continuous line of handwriting, drawn for Nook (not a copy of any font).
/// Laid out in a 300 × 100 box; `HelloShape` scales it to its frame.
struct HelloShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        // H: the left stem, up and back down
        p.move(to: CGPoint(x: 14, y: 84))
        p.addCurve(to: CGPoint(x: 40, y: 14), control1: CGPoint(x: 26, y: 66), control2: CGPoint(x: 36, y: 34))
        p.addCurve(to: CGPoint(x: 30, y: 86), control1: CGPoint(x: 44, y: -2), control2: CGPoint(x: 32, y: 40))
        // the crossbar, then the right stem
        p.addCurve(to: CGPoint(x: 66, y: 50), control1: CGPoint(x: 34, y: 60), control2: CGPoint(x: 50, y: 50))
        p.addCurve(to: CGPoint(x: 76, y: 14), control1: CGPoint(x: 72, y: 40), control2: CGPoint(x: 74, y: 24))
        p.addCurve(to: CGPoint(x: 66, y: 86), control1: CGPoint(x: 80, y: -2), control2: CGPoint(x: 66, y: 40))
        // e
        p.addCurve(to: CGPoint(x: 84, y: 74), control1: CGPoint(x: 66, y: 92), control2: CGPoint(x: 76, y: 84))
        p.addCurve(to: CGPoint(x: 104, y: 58), control1: CGPoint(x: 92, y: 70), control2: CGPoint(x: 106, y: 66))
        p.addCurve(to: CGPoint(x: 86, y: 74), control1: CGPoint(x: 102, y: 48), control2: CGPoint(x: 86, y: 54))
        p.addCurve(to: CGPoint(x: 120, y: 80), control1: CGPoint(x: 86, y: 92), control2: CGPoint(x: 106, y: 94))
        // l
        p.addCurve(to: CGPoint(x: 146, y: 14), control1: CGPoint(x: 134, y: 66), control2: CGPoint(x: 150, y: 34))
        p.addCurve(to: CGPoint(x: 136, y: 76), control1: CGPoint(x: 144, y: -2), control2: CGPoint(x: 134, y: 40))
        p.addCurve(to: CGPoint(x: 158, y: 80), control1: CGPoint(x: 136, y: 92), control2: CGPoint(x: 150, y: 90))
        // l
        p.addCurve(to: CGPoint(x: 184, y: 14), control1: CGPoint(x: 172, y: 66), control2: CGPoint(x: 188, y: 34))
        p.addCurve(to: CGPoint(x: 174, y: 76), control1: CGPoint(x: 182, y: -2), control2: CGPoint(x: 172, y: 40))
        p.addCurve(to: CGPoint(x: 198, y: 78), control1: CGPoint(x: 174, y: 92), control2: CGPoint(x: 188, y: 90))
        // o, and its little tail
        p.addCurve(to: CGPoint(x: 226, y: 54), control1: CGPoint(x: 206, y: 66), control2: CGPoint(x: 214, y: 54))
        p.addCurve(to: CGPoint(x: 226, y: 90), control1: CGPoint(x: 248, y: 54), control2: CGPoint(x: 246, y: 90))
        p.addCurve(to: CGPoint(x: 226, y: 54), control1: CGPoint(x: 206, y: 90), control2: CGPoint(x: 206, y: 54))
        p.addCurve(to: CGPoint(x: 268, y: 54), control1: CGPoint(x: 240, y: 54), control2: CGPoint(x: 252, y: 60))
        let s = min(rect.width / 300, rect.height / 100)
        let dx = rect.midX - 150 * s, dy = rect.midY - 50 * s
        return p.applying(CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: dx, ty: dy))
    }
}

// MARK: - The greeting when Nook opens

/// When Nook opens: "Hello" is written in the open notch, line by line, then the notch closes.
/// Hovering keeps it open; moving away closes it at once.
struct HelloCanvasView: View {
    @ObservedObject var state: AppState

    /// Writing, then a short wait before the notch closes.
    private static let write: Double = 1.9
    private static let hold: Double = 1.1

    @State private var drawn: CGFloat = 0
    @State private var held = false
    @State private var finished = false
    @State private var closeWork: DispatchWorkItem?

    var body: some View {
        let size = NotchLayout.shared.currentSize
        // Mark on the left and "Hello" on the right; in the small notch Mark on top, "Hello" under him.
        let (cat, word, line, gap): (CGFloat, CGFloat, CGFloat, CGFloat) = switch size {
        case .large:  (84, 228, 4.5, 28)
        case .normal: (68, 180, 3.8, 20)
        case .small:  (62, 150, 3.4, 10)
        }
        let layout = size == .small
            ? AnyLayout(VStackLayout(spacing: gap)) : AnyLayout(HStackLayout(spacing: gap))
        layout {
            BotCanvasView(state: state, smile: true)
                .frame(width: cat / 0.6, height: cat / 0.6)
                .frame(width: cat * 1.15, height: cat * 1.15)
            HelloShape()
                .trim(from: 0, to: drawn)
                .stroke(Color(hex: "#F5F6F8"), style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
                .frame(width: word, height: word / 3)
                .accessibilityLabel("Hello")
        }
        .padding(.top, size == .small ? state.notchHeight : state.notchHeight * 0.55)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear {
                drawn = 0
                withAnimation(.timingCurve(0.45, 0.05, 0.35, 1, duration: Self.write)) { drawn = 1 }
                scheduleClose(after: Self.write + Self.hold)
            }
            .onDisappear { closeWork?.cancel(); closeWork = nil }
            .onReceive(NotificationCenter.default.publisher(for: .greetingHover)) { _ in
                // the mouse is on it: it stays until the mouse goes
                held = true
                closeWork?.cancel(); closeWork = nil
            }
            .onReceive(NotificationCenter.default.publisher(for: .greetingInterrupt)) { _ in
                finish()
            }
    }

    private func scheduleClose(after delay: Double) {
        closeWork?.cancel()
        let item = DispatchWorkItem { if !held { finish() } }
        closeWork = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        closeWork?.cancel(); closeWork = nil
        NotificationCenter.default.post(name: .greetComplete, object: nil)
    }
}
