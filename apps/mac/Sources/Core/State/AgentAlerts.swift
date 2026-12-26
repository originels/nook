import AppKit
import SwiftUI

// MARK: - AgentAlerts
// What an AI tells you: it has finished, asks for a permission, asks a question, stopped on an
// error or reached its rate limit. Each one shows as you like (a preview on the side, the notch
// opened on it, or nothing) with a sound of its own or none. Set in the Hub (Réglages › Sons &
// Animations IA).

@MainActor
final class AgentAlerts: ObservableObject {
    static let shared = AgentAlerts()

    enum Alert: String, CaseIterable, Identifiable {
        case finished, approval, question, error, rateLimit, reset
        var id: String { rawValue }

        var title: String {
            switch self {
            case .finished:  return tr("Quand elle a fini")
            case .approval:  return tr("Quand elle demande une autorisation")
            case .question:  return tr("Quand elle te pose une question")
            case .error:     return tr("Quand elle s’arrête sur une erreur")
            case .rateLimit: return tr("Quand elle atteint sa limite de débit")
            case .reset:     return tr("Quand son usage est réinitialisé")
            }
        }

        func headline(_ name: String) -> String {
            switch self {
            case .finished:  return tr("%1$@ a fini", name)
            case .approval:  return tr("%1$@ demande une autorisation", name)
            case .question:  return tr("%1$@ te pose une question", name)
            case .error:     return tr("%1$@ : arrêt sur une erreur", name)
            case .rateLimit: return tr("%1$@ a atteint sa limite de débit", name)
            case .reset:     return tr("Usage de %1$@ réinitialisé", name)
            }
        }

        var icon: String {
            switch self {
            case .finished:  return "checkmark.circle.fill"
            case .approval:  return "lock.circle.fill"
            case .question:  return "questionmark.circle.fill"
            case .error:     return "exclamationmark.triangle.fill"
            case .rateLimit: return "hourglass.circle.fill"
            case .reset:     return "arrow.counterclockwise.circle.fill"
            }
        }

        /// The page of the notch it opens on.
        var view: IslandView {
            switch self {
            case .finished:  return .finished
            case .approval:  return .approval
            case .question:  return .question
            case .error:     return .error
            case .rateLimit: return .liveCode
            case .reset:     return .announce
            }
        }

        /// What it can show as. A permission or a question needs its card, to answer it.
        var choices: [Display] {
            switch self {
            case .approval, .question: return [.side, .notch, .none]
            case .reset:               return [.side, .animation, .none]
            default:                   return Display.allCases
            }
        }
    }

    /// What the notch shows while it is open on an announcement.
    struct Announcement: Equatable {
        let icon: String
        let title: String
        let detail: String
        let provider: AIProviderID?
        let id = UUID()
    }

    enum Display: String, CaseIterable, Identifiable {
        case side, animation, notch, none
        var id: String { rawValue }
        var title: String {
            switch self {
            case .side:  return tr("Sur le côté")
            case .animation: return tr("Animation dans l’encoche")
            case .notch: return tr("Ouvrir l’encoche")
            case .none:  return tr("Rien")
            }
        }
    }

    /// A limit of an AI started again.
    @Published var announcesResets = UserDefaults.standard.object(forKey: "nook.ai.resets") as? Bool ?? true {
        didSet { UserDefaults.standard.set(announcesResets, forKey: "nook.ai.resets") }
    }
    @Published private var displays = UserDefaults.standard.dictionary(forKey: "nook.alert.display") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(displays, forKey: "nook.alert.display") }
    }
    @Published private var sounds = UserDefaults.standard.dictionary(forKey: "nook.alert.sound") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(sounds, forKey: "nook.alert.sound") }
    }

    /// The announcement the notch is open on (`.announce`).
    @Published private(set) var announcement: Announcement?
    private var announceClose: DispatchWorkItem?
    /// How long the notch stays open on an announcement.
    static let announceSeconds: Double = 4.5

    /// The AIs that tell Nook themselves: what their files seem to say is not announced again.
    private var direct: [Alert: Set<AIProviderID>] = [:]
    private var open: (() -> Void)?

    static let sounds: [(id: String, label: String)] = [
        ("finish", tr("Fin")), ("approval", tr("Demande")), ("question", tr("Question")), ("approve", tr("Validé")), ("proud", tr("Fier")),
        ("greet", tr("Bonjour")), ("error", tr("Erreur")), ("rate", tr("Limite")), ("blip", "Blip"), ("pop", "Pop"), ("tick", tr("Tic")),
        ("none", tr("Aucun"))
    ]

    // MARK: Choices

    func display(_ alert: Alert) -> Display {
        if let raw = displays[alert.rawValue], let display = Display(rawValue: raw) { return display }
        switch alert {
        // Before: one switch for the preview of the end, else the notch opened on it.
        case .finished: return UserDefaults.standard.object(forKey: "nook.ai.preview") as? Bool ?? true ? .side : .notch
        case .approval, .question, .error: return .notch
        case .rateLimit: return .animation
        case .reset: return announcesResets ? .animation : .none
        }
    }

    func setDisplay(_ display: Display, for alert: Alert) {
        displays[alert.rawValue] = display.rawValue
        if alert == .reset { announcesResets = display != .none }
    }

    private init() {
        // Asked once: the end of an AI, its limit and its reset open the notch on an animation.
        if !UserDefaults.standard.bool(forKey: "nook.alert.animation.v1") {
            UserDefaults.standard.set(true, forKey: "nook.alert.animation.v1")
            for alert in [Alert.finished, .rateLimit, .reset] { displays[alert.rawValue] = Display.animation.rawValue }
            announcesResets = true
        }
    }

    func sound(_ alert: Alert) -> String {
        // The end's sound has always been kept with the app's settings.
        if alert == .finished { return AppState.shared.aiCompletionSoundName }
        if let name = sounds[alert.rawValue] { return name }
        switch alert {
        case .finished: return AppState.shared.aiCompletionSoundName
        case .approval, .question: return UserDefaults.standard.string(forKey: "nook.ai.waitingSoundName") ?? "approval"
        case .error: return "error"
        case .rateLimit: return "rate"
        case .reset: return "greet"
        }
    }

    func setSound(_ name: String, for alert: Alert) {
        if alert == .finished { AppState.shared.aiCompletionSoundName = name } else { sounds[alert.rawValue] = name }
    }

    /// True when the notch opens on it.
    func opensNotch(_ alert: Alert) -> Bool { display(alert) == .notch && !ProfileStore.shared.silencesAgents }

    // MARK: Saying it

    /// An AI connected to Nook says so: its sound, and its preview when it shows on the side.
    /// Opening the notch is left to the caller (`opensNotch`).
    func post(_ alert: Alert, pill: String, detail: String, host: String? = nil) {
        let provider = Self.provider(pill)
        heard(alert, pill: pill)
        if let provider, alert == .finished { AIUsageManager.shared.pulse(provider) }
        let name = provider?.displayName ?? PillCatalog.definition(for: pill)?.name ?? tr("L’IA")
        say(alert, name: name, provider: provider, detail: detail) {
            if alert == .approval || alert == .question {
                // The answer is given on the card.
                NotificationCenter.default.post(name: .hookExpand, object: alert.view)
            } else if let host, !host.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: host) {
                // Through Launch Services: an app that is not in front cannot activate another one.
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
            } else if let provider { AIUsageManager.shared.focusApp(for: provider) }
        }
    }

    func heard(_ alert: Alert, pill: String) {
        if let provider = Self.provider(pill) { direct[alert, default: []].insert(provider) }
    }

    /// The same, worked out from the AI's files: there is no card to open, so the side at most.
    func post(_ alert: Alert, provider: AIProviderID, detail: String) {
        guard direct[alert]?.contains(provider) != true else { return }
        if alert == .finished { AIUsageManager.shared.pulse(provider) }
        say(alert, name: provider.displayName, provider: provider, detail: detail, notchToSide: true) {
            AIUsageManager.shared.focusApp(for: provider)
        }
    }

    /// The Hub's "Essayer": the sound, and the preview.
    func example(_ alert: Alert) {
        play(alert)
        if display(alert) == .animation {
            announce(icon: alert.icon, title: alert.headline(AIProviderID.claude.displayName), detail: tr("Exemple"), provider: .claude) {}
            return
        }
        show(icon: alert.icon, title: alert.headline(AIProviderID.claude.displayName), detail: tr("Exemple"), provider: .claude) {}
    }

    private func say(_ alert: Alert, name: String, provider: AIProviderID?, detail: String, notchToSide: Bool = false,
                     open: @escaping () -> Void) {
        // A profile (mode Concentration) keeps the AIs quiet: their requests wait in the code page.
        guard !ProfileStore.shared.silencesAgents else { return }
        play(alert)
        let display = display(alert)
        if display == .animation || (alert == .reset && display == .notch) {
            announce(icon: alert.icon, title: alert.headline(name), detail: detail, provider: provider, open: open)
            return
        }
        guard display == .side || (notchToSide && display == .notch) else { return }
        show(icon: alert.icon, title: alert.headline(name), detail: detail, provider: provider, open: open)
    }

    /// The notch opens on the announcement, with its animation, and folds by itself a few seconds later.
    /// Not while the notch is already open on something else: then it shows on the side, or under the notch.
    func announce(icon: String, title: String, detail: String, provider: AIProviderID?, open: @escaping () -> Void) {
        let state = AppState.shared
        guard state.mode != .expanded || state.view == .announce else {
            show(icon: icon, title: title, detail: detail, provider: provider, open: open)
            return
        }
        self.open = open
        announcement = Announcement(icon: icon, title: title, detail: detail, provider: provider)
        NotificationCenter.default.post(name: .hookExpand, object: IslandView.announce)
        announceClose?.cancel()
        let close = DispatchWorkItem {
            guard AppState.shared.view == .announce, AppState.shared.mode == .expanded, !AppState.shared.isPinned else { return }
            NotificationCenter.default.post(name: .islandCollapse, object: nil)
        }
        announceClose = close
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.announceSeconds, execute: close)
    }

    /// The announcement was clicked: its app comes forward and the notch folds.
    func openAnnouncement() {
        announceClose?.cancel()
        open?()
        NotificationCenter.default.post(name: .islandCollapse, object: nil)
    }

    func play(_ alert: Alert) {
        guard !ProfileStore.shared.silencesAgents else { return }
        let name = sound(alert)
        if AppState.shared.aiCompletionSoundEnabled, name != "none" { SoundEngine.shared.play(name) }
    }

    /// `limits`: what started again, already in the app's language.
    func postReset(_ provider: AIProviderID, limits: [String]) {
        guard announcesResets, display(.reset) != .none else { return }
        say(.reset, name: provider.displayName, provider: provider, detail: limits.joined(separator: " · ")) {
            AIUsageManager.shared.focusApp(for: provider)
        }
    }

    /// The preview was clicked: the app the AI runs in comes forward.
    func openApp() { open?() }

    private func show(icon: String, title: String, detail: String, provider: AIProviderID?, open: @escaping () -> Void) {
        self.open = open
        let message = AudioHUDPayload(iconName: icon, title: title, subtitle: detail, level: 0, isMuted: false, provider: provider, isAgent: true, timestamp: .now)
        if SideNotch.shared.isOn {
            SideNotch.shared.show(message, for: 5)
        } else {
            AudioManager.shared.present(message, for: 5)
        }
    }

    private static func provider(_ pill: String) -> AIProviderID? {
        let id = pill.lowercased()
        if id.contains("codex") { return .codex }
        if id.contains("cursor") { return .cursor }
        if id.contains("gemini") { return .geminiCLI }
        if id.contains("antigravity") { return .antigravity }
        if id.contains("copilot") { return .copilot }
        return id.contains("claude") ? .claude : nil
    }
}
