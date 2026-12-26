import SwiftUI

/// The round buttons under the open notch, or beside it on a side edge.
struct FloatingButtonsRow: View {
    @ObservedObject var state: AppState
    @ObservedObject private var floating = FloatingButtons.shared
    @ObservedObject private var layout = NotchLayout.shared

    var body: some View {
        // nothing under the notch while it says hello
        let shown = floating.isShown && !(state.mode == .expanded && state.view == .greeting)
        ZStack {
            if shown && IslandPlacement.isOnSide {
                // Beside the notch, one above the other: EdgeLayout places them.
                VStack(spacing: FloatingButtons.gap) {
                    ForEach(floating.buttons) { FloatingButtonView(button: $0, state: state) }
                }
                .transition(.scale(scale: 0.6, anchor: IslandPlacement.spot.edge == .left ? .leading : .trailing).combined(with: .opacity))
            } else if shown {
                let width = islandSize(mode: state.mode, view: state.view, isSplit: state.isSplitMode,
                                       chatCount: state.chatHistory.count, progress: state.uploadProgress,
                                       nw: state.notchWidth, nh: state.notchHeight).0
                HStack(spacing: FloatingButtons.gap) {
                    ForEach(floating.buttons) { FloatingButtonView(button: $0, state: state) }
                }
                .padding(.horizontal, floating.place == .center ? 0 : FloatingButtons.edge)
                .frame(width: width, alignment: floating.place == .left ? .leading : floating.place == .right ? .trailing : .center)
                .transition(.scale(scale: 0.6, anchor: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.78), value: shown)
        .animation(.spring(response: 0.42, dampingFraction: 0.8), value: state.view)
    }
}

struct FloatingButtonView: View {
    let button: FloatingButton
    @ObservedObject var state: AppState
    var size: CGFloat = FloatingButtons.size
    /// False beside the closed notch: a plain black circle, like the notch itself.
    var framed = true

    var body: some View {
        Group {
            if button.kind == .button, let item = HomeButton(rawValue: button.value) {
                NotchButton(item: item, size: size, framed: framed, state: state)
            } else {
                Button { FloatingButtons.shared.press(button, state: state) } label: {
                    Group {
                        if button.kind == .app {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: button.value)).resizable().frame(width: size * 0.62, height: size * 0.62)
                        } else {
                            Image(systemName: button.symbol)
                                .font(.system(size: size * 0.44, weight: .semibold))
                                .foregroundColor(button.kind == .page && state.view.rawValue == button.value ? Color(hex: "#F5F6F8") : MarkTheme.textSecondary)
                        }
                    }
                    .frame(width: size, height: size)
                    .background(Color.black)
                    .overlay(Circle().strokeBorder(Color.white.opacity(framed ? 0.09 : 0), lineWidth: 0.75))
                    .clipShape(Circle())
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(button.title)
            }
        }
        .frame(minWidth: size, minHeight: size)
        .shadow(color: .black.opacity(framed ? 0.45 : 0), radius: 5, y: 2)
    }
}


/// One button on each side of the closed notch, floating beside it (Hub › Organiser l’encoche).
struct BesideNotchButtons: ViewModifier {
    @ObservedObject var state: AppState
    @ObservedObject private var floating = FloatingButtons.shared

    func body(content: Content) -> some View {
        let shown = floating.besideShown
        // As tall as the closed notch, a round black button on each side of it.
        let size = FloatingButtons.besideSize(notch: state.notchHeight)
        let offset = size + FloatingButtons.besideGap
        content
            .overlay(alignment: .leading) {
                if shown, let button = floating.leftButton {
                    FloatingButtonView(button: button, state: state, size: size, framed: false)
                        .offset(x: -offset)
                        .transition(.scale(scale: 0.5, anchor: .trailing).combined(with: .opacity))
                }
            }
            .overlay(alignment: .trailing) {
                if shown, let button = floating.rightButton {
                    FloatingButtonView(button: button, state: state, size: size, framed: false)
                        .offset(x: offset)
                        .transition(.scale(scale: 0.5, anchor: .leading).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.36, dampingFraction: 0.8), value: shown)
    }
}
