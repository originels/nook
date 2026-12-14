import SwiftUI

// MARK: - AudioLevels
// The level of each app, 30 times a second. Apart from AudioManager on purpose: only the meters
// follow it, so a moving level never redraws the notch, the Hub or the Touch Bar.

@MainActor
final class AudioLevels: ObservableObject {
    static let shared = AudioLevels()

    @Published private(set) var levels: [pid_t: Float] = [:]

    /// From 0 to 1, in decibels like the ear hears it.
    nonisolated static func share(_ level: Float) -> Double {
        guard level.isFinite, level > 0 else { return 0 }
        return Double(min(1, max(0, 1 - 20 * log10(level) / -42)))
    }

    func show(_ new: [pid_t: Float]) {
        if levels != new { levels = new }
    }
}

/// Whether an app plays, under its name.
struct AppSoundState: View {
    let app: AudioAppInfo
    var size: CGFloat = 9.5

    var body: some View {
        HStack(spacing: 5) {
            if app.isRunningAudio {
                NookMusicBarsView(isPlaying: true, tint: .white, width: 14, height: size, barWidth: 2, barSpacing: 1.6)
            }
            Text(app.isRunningAudio ? tr("Audio actif") : tr("En veille"))
                .font(.system(size: size))
                .foregroundColor(.white.opacity(app.isRunningAudio ? 0.85 : 0.4))
                .lineLimit(1)
        }
        .frame(height: size + 3)
    }
}

/// A volume bar with the sound moving in it, in green, up to the knob.
struct SoundSlider: View {
    enum Sound: Equatable { case app(pid_t), output, none }

    @Binding var value: Double
    let sound: Sound
    var muted = false
    var label = ""
    @Environment(\.isEnabled) private var isEnabled

    private static let knob: CGFloat = 13

    var body: some View {
        GeometryReader { room in
            let travel = max(1, room.size.width - Self.knob)
            let x = travel * min(1, max(0, value))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12)).frame(height: 5)
                Capsule().fill(Color.white.opacity(muted ? 0.18 : sound == .none ? 0.8 : 0.34)).frame(width: x + Self.knob / 2, height: 5)
                if !muted, sound != .none {
                    SoundFill(sound: sound, width: x + Self.knob / 2)
                }
                Circle().fill(Color(hex: muted ? "#9CA3AF" : "#F5F6F8"))
                    .frame(width: Self.knob, height: Self.knob)
                    .shadow(color: .black.opacity(0.5), radius: 1.5)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                value = min(1, max(0, (drag.location.x - Self.knob / 2) / travel))
            })
        }
        .frame(height: 18)
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(Int((value * 100).rounded())) %")
        .accessibilityAdjustableAction { value = min(1, max(0, value + ($0 == .increment ? 0.05 : -0.05))) }
    }
}

/// The only part that is drawn again when the level moves.
private struct SoundFill: View {
    let sound: SoundSlider.Sound
    let width: CGFloat
    @ObservedObject private var audio = AudioLevels.shared

    private var share: Double {
        switch sound {
        case .app(let pid): return AudioLevels.share(audio.levels[pid] ?? 0)
        case .output:       return AudioManager.shared.outputLevel(audio.levels)
        case .none:         return 0
        }
    }

    var body: some View {
        Capsule().fill(Color(hex: "#22C55E"))
            .frame(width: max(0, width * share), height: 5)
            .animation(.linear(duration: 0.05), value: share)
    }
}
