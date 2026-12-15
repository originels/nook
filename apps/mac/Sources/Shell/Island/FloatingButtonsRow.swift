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

    var body: some View {
        Group {
            if button.kind == .button, let item = HomeButton(rawValue: button.value) {
                NotchButton(item: item, size: FloatingButtons.size, framed: true, state: state)
            } else {
                Button { FloatingButtons.shared.press(button, state: state) } label: {
                    Group {
                        if button.kind == .app {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: button.value)).resizable().frame(width: 20, height: 20)
                        } else {
                            Image(systemName: button.symbol)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(button.kind == .page && state.view.rawValue == button.value ? Color(hex: "#F5F6F8") : MarkTheme.textSecondary)
                        }
                    }
                    .frame(width: FloatingButtons.size, height: FloatingButtons.size)
                    .background(Color.black)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75))
                    .clipShape(Circle())
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(button.title)
            }
        }
        .frame(minWidth: FloatingButtons.size, minHeight: FloatingButtons.size)
        .shadow(color: .black.opacity(0.45), radius: 5, y: 2)
    }
}
