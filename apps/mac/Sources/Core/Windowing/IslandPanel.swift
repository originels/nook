import AppKit
import SwiftUI

// MARK: - IslandPanel

final class IslandPanel: NSPanel {
    var notchWidth:  CGFloat = IslandConst.notchWidth
    var notchHeight: CGFloat = IslandConst.notchHeight

    override var canBecomeKey:  Bool { true }
    override var canBecomeMain: Bool { false }

    /// Allow panel to sit in the menu bar / notch area — don't let macOS push it down.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return frameRect
    }

    func currentIslandFrame(nw: CGFloat, nh: CGFloat) -> CGRect {
        let s = AppState.shared
        let (w, h) = islandSize(mode: s.mode, view: s.view,
                                isSplit: s.isSplitMode,
                                chatCount: s.chatHistory.count,
                                progress: s.uploadProgress, nw: nw, nh: nh)
        return s.islandPlacement.islandRect(panelSize: frame.size, size: CGSize(width: w, height: h))
    }
}

// MARK: - Notification names

extension Notification.Name {
    static let triggerEmote     = Notification.Name("nook.triggerEmote")
    static let triggerSlap      = Notification.Name("nook.triggerSlap")
    static let botDizzy         = Notification.Name("nook.botDizzy")
    static let botGreet         = Notification.Name("nook.botGreet")
    static let botBlink         = Notification.Name("nook.botBlink")
    static let botSetTgEs       = Notification.Name("nook.botSetTgEs")
    static let botGulp          = Notification.Name("nook.botGulp")
    static let botMorphTo       = Notification.Name("nook.botMorphTo")
    static let islandAction     = Notification.Name("nook.islandAction")
    static let islandCollapse      = Notification.Name("nook.islandCollapse")
    static let voiceShowMailCard   = Notification.Name("nook.voiceShowMailCard")
    static let islandSendMessage   = Notification.Name("nook.islandSendMessage")
    static let islandNewConversation = Notification.Name("nook.islandNewConversation")
    static let islandToggleDiff           = Notification.Name("nook.islandToggleDiff")
    static let islandActivateCardSelection = Notification.Name("nook.islandActivateCardSelection")
    static let openFullSettings         = Notification.Name("nook.openFullSettings")
    static let openSetupConfigurator    = Notification.Name("nook.openSetupConfigurator")
    static let notchBrowserPrompt       = Notification.Name("nook.notchBrowserPrompt")
    static let notchBrowserPromptEnd    = Notification.Name("nook.notchBrowserPromptEnd")
    static let notchScreenSharePrompt   = Notification.Name("nook.notchScreenSharePrompt")
    static let notchScreenSharePromptEnd = Notification.Name("nook.notchScreenSharePromptEnd")
    static let hookReveal       = Notification.Name("nook.hookReveal")
    static let musicReveal      = Notification.Name("nook.musicReveal")
    // Greeting ↔ IslandWindowController
    static let greetComplete    = Notification.Name("nook.greetComplete")
    static let checkMondayRecap = Notification.Name("nook.checkMondayRecap")
    static let greetingHover    = Notification.Name("nook.greetingHover")
    static let greetingInterrupt = Notification.Name("nook.greetingInterrupt")
    // Island moved to another screen (resting size may differ: notch vs bar)
    static let islandScreenChanged = Notification.Name("nook.islandScreenChanged")
    // A card asked for another height (MailLayout): resize the open island
    static let islandResize = Notification.Name("nook.islandResize")
}

/// Island height of the active Passkey / browser prompt, readable from nonisolated `islandSize`. Written on the main actor only.
enum PasskeyLayout {
    nonisolated(unsafe) static var height: CGFloat?
}

// MARK: - islandSize (takes real notch dimensions)

@MainActor
func islandSize(mode: IslandMode, view: IslandView,
                isSplit: Bool = false,
                chatCount: Int = 0,
                progress: Double = 0,
                nw: CGFloat = IslandConst.notchWidth,
                nh: CGFloat = IslandConst.notchHeight) -> (CGFloat, CGFloat) {
    let size = straightIslandSize(mode: mode, view: view, isSplit: isSplit, chatCount: chatCount, nw: nw, nh: nh)
    guard IslandPlacement.current == .edge else { return size }
    if mode == .expanded {
        let insets = IslandPlacement.edgeInsets(openWidth: size.0)
        let rails = IslandPlacement.hasRails(view, isSplit: isSplit)
        return (size.0 + (rails ? 2 * IslandPlacement.rail : 0),
                size.1 + insets.top + insets.bottom - (rails ? IslandPlacement.strip : 0))
    }
    if IslandPlacement.spot.isSide { return (IslandPlacement.sideSize.width, IslandPlacement.sideSize.height) }
    if IslandPlacement.spot.edge == .bottom, let dock = IslandPlacement.dockBar {
        return (ClosedNotchDisplayMode.closedWidth(physicalNotchWidth: nw, height: dock.height), dock.height)
    }
    return (ClosedNotchDisplayMode.closedWidth(physicalNotchWidth: nw, height: nh), nh)
}

/// The size at the notch or in a corner.
@MainActor
private func straightIslandSize(mode: IslandMode, view: IslandView, isSplit: Bool, chatCount: Int,
                                nw: CGFloat, nh: CGFloat) -> (CGFloat, CGFloat) {
    let corner = IslandPlacement.current.isCorner
    switch mode {
    case .hidden:
        if corner { return (IslandPlacement.tile, IslandPlacement.tile) }
        let media = NotchMediaCenter.shared.closedState
        let ai = AIUsageManager.shared.isAIPageActive
        if media.hasTrack || ai || NotchBatteryMonitor.shared.lowBatteryAlertVisible {
            return (ClosedNotchDisplayMode.closedWidth(physicalNotchWidth: nw, height: nh), nh)
        }
        return (nw, nh)
    case .compact:
        if corner { return (IslandPlacement.tile, IslandPlacement.tile) }
        return (ClosedNotchDisplayMode.closedWidth(physicalNotchWidth: nw, height: nh), nh)
    case .expanded:
        if !corner && isSplit && AppState.splitEligibleViews.contains(view) && view != .confused && view != .greeting {
            return (IslandConst.splitWidth, IslandConst.splitHeight)
        }
        if view == .greeting {
            // Mark and "Hello" side by side, or one above the other in the small notch
            let size = NotchLayout.shared.currentSize
            return (size.width, size == .small ? 214 : MarkTheme.NotchTemplate.compactHeight)
        }
        if view == .prompt {
            return (IslandConst.expandedWidth, min(MarkTheme.NotchTemplate.atelierHeight, MarkTheme.NotchTemplate.standardHeight + CGFloat(chatCount) * 24))
        }
        let size = NotchLayout.shared.currentSize
        if size != .large, NotchLayout.narrowViews.contains(view) {
            return (size.width, IslandConst.viewLayouts[view]?.height ?? 232)
        }
        if view == .passkeyPrompt {
            return (IslandConst.expandedWidth, PasskeyLayout.height ?? 192)
        }
        let layout = IslandConst.viewLayouts[view] ?? ViewLayout(height: MarkTheme.NotchTemplate.compactHeight, botX: 54, botY: nil, botDiameter: 0, agentMode: .none, isFlexibleHeight: true, showBot: false)
        if view == .question, let h = QuestionLayout.height {
            return (IslandConst.expandedWidth, max(180, h))
        }
        return (IslandConst.expandedWidth, layout.height)
    }
}
