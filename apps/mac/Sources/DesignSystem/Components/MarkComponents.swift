import AppKit
import SwiftUI

/// Live animated Mochi avatar used in Notch compact mode, Notch header, and Setup preview.
/// Pure white mascot without any colored background ring; tracks pointer, blinks, breathes, and dances.
struct MarkMochiAvatar: View {
    var size: CGFloat = 24
    var viewOverride: IslandView? = nil
    /// Smiles as soon as he shows up (the hello when Nook starts).
    var smile = false

    @ObservedObject private var state = AppState.shared
    @ObservedObject private var audio = AudioManager.shared

    @StateObject private var engine: BotEngine = {
        let e = BotEngine()
        e.isMini = true
        e.miniFollowsCursor = true
        e.bodyColor = cgColorFromHex("#FFFFFF")
        return e
    }()

    private var effectiveView: IslandView {
        viewOverride ?? state.view
    }

    private var botState: BotState {
        if let override = state.stateOverride { return override }
        switch effectiveView {
        case .approval:                  return .approval
        case .question:                  return .question
        case .error:                     return .error
        case .finished:                  return .finished
        case .searching:                 return .searching
        case .listening:                 return .thinking
        case .keepass, .passkeyPrompt:   return .approval
        case .clipboard:                 return .idle
        case .audioMixer, .audioEQ, .audioDevices:
            return audio.isMicInUse ? .working : .idle
        default:
            return state.focusTask?.state ?? .idle
        }
    }

    private var shouldDance: Bool {
        #if !APPSTORE
        let active = state.activeIntegrations
        let music = state.musicPlaying && active.contains("integration_music")
        let spotify = SpotifyController.shared.isPlaying && active.contains(SpotifyController.pillId)
        let yandex = YandexMusicController.shared.isPlaying && active.contains(YandexMusicController.pillId)
        guard music || spotify || yandex else { return false }
        let allowed: Set<BotState> = [.idle, .working, .thinking, .searching, .finished]
        guard allowed.contains(botState) else { return false }
        return true
        #else
        return false
        #endif
    }

    var body: some View {
        let paused = (viewOverride == nil && state.mode == .hidden)
        let targetFPS: Double = (viewOverride == nil && state.mode == .expanded) ? 30 : 20
        let desiredState = botState
        let dancing = shouldDance
        TimelineView(.animation(minimumInterval: MochiFrameClock.interval(fps: targetFPS),
                                paused: paused)) { timeline in
            let frame = timeline.date
            Canvas { context, canvasSize in
                _ = frame
                updatePointerLook()
                engine.bodyColor = cgColorFromHex("#FFFFFF")
                engine.moodTarget = .calm
                engine.setDancing(dancing)
                if engine.state != desiredState {
                    engine.setState(desiredState)
                }

                MochiFrameClock.advance(engine, fps: targetFPS)
                var ctx = context
                engine.applyDance(&ctx, size: canvasSize)
                engine.draw(context: ctx, size: canvasSize)
            }
        }
        .frame(width: size, height: size)
        .onAppear {
            engine.bodyColor = cgColorFromHex("#FFFFFF")
            engine.setState(botState, force: true)
            if viewOverride != nil {
                engine.tgYaw = 0.08
                engine.tgPitch = -0.05
            }
            if smile {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [engine] in
                    engine.triggerEmote(.happy, duration: 2.6, silent: true)
                }
            }
        }
        .onChange(of: botState) { _, newState in
            engine.setState(newState)
        }
        .onReceive(NotificationCenter.default.publisher(for: .triggerEmote)) { notif in
            if let emote = notif.object as? BotEmote {
                engine.triggerEmote(emote)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .triggerSlap)) { _ in
            engine.slap()
        }
        .onReceive(NotificationCenter.default.publisher(for: .botBlink)) { _ in
            engine.blink()
        }
        .onReceive(NotificationCenter.default.publisher(for: .botGreet)) { _ in
            engine.greet()
        }
    }

    private func updatePointerLook() {
        if viewOverride != nil {
            engine.lookX = 0.08
            engine.lookY = -0.05
            return
        }
        let desktopTop = IslandWindowController.desktopTop
        let mouse = DesktopSpace.topDown(NSEvent.mouseLocation, desktopTop: desktopTop)
        let (islandW, islandH) = islandSize(
            mode: state.mode,
            view: state.view,
            isSplit: state.isSplitMode,
            chatCount: state.chatHistory.count,
            progress: state.uploadProgress,
            nw: state.notchWidth,
            nh: state.notchHeight
        )
        let island = IslandWindowController.islandScreenRect(size: CGSize(width: islandW, height: islandH))
        let localX: CGFloat = (state.mode == .expanded) ? 30 : 34
        let localY: CGFloat = (state.mode == .expanded) ? 22 : (islandH / 2)
        let anchor = DesktopSpace.topDown(
            CGPoint(x: island.minX + localX, y: island.maxY - localY),
            desktopTop: desktopTop
        )
        engine.lookX = tanh((mouse.x - anchor.x) / 260)
        engine.lookY = -tanh((mouse.y - anchor.y) / 200)
    }
}
