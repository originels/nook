import AppKit
import SwiftUI

// MARK: - AgentAlerts
// An AI has finished, or waits for your answer: a short preview and a sound of its own for each.
// Set in the Hub (Réglages › Sons & Animations IA).

@MainActor
final class AgentAlerts: ObservableObject {
    static let shared = AgentAlerts()

    enum Event: CaseIterable { case finished, waiting }

    @Published var showsPreview = UserDefaults.standard.object(forKey: "nook.ai.preview") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showsPreview, forKey: "nook.ai.preview") }
    }
    /// A limit of an AI started again.
    @Published var announcesResets = UserDefaults.standard.object(forKey: "nook.ai.resets") as? Bool ?? true {
        didSet { UserDefaults.standard.set(announcesResets, forKey: "nook.ai.resets") }
    }
    @Published var waitingSound = UserDefaults.standard.string(forKey: "nook.ai.waitingSoundName") ?? "approval" {
        didSet { UserDefaults.standard.set(waitingSound, forKey: "nook.ai.waitingSoundName") }
    }

    /// The AIs that tell Nook themselves: what their files seem to say is not announced again.
    private var direct: [Event: Set<AIProviderID>] = [:]
    private var open: (() -> Void)?

    static let sounds: [(id: String, label: String)] = [
        ("finish", tr("Fin")), ("approval", tr("Demande")), ("question", tr("Question")), ("approve", tr("Validé")), ("proud", tr("Fier")),
        ("greet", tr("Bonjour")), ("blip", "Blip"), ("pop", "Pop"), ("tick", tr("Tic")), ("none", tr("Aucun"))
    ]

    /// An AI connected to Nook says so. `preview` is false when the notch opens on the request itself.
    func post(_ event: Event, pill: String, detail: String, host: String? = nil, preview: Bool = true) {
        let provider = Self.provider(pill)
        heard(event, pill: pill)
        if let provider {
            if event == .finished { AIUsageManager.shared.pulse(provider) }
        }
        let name = provider?.displayName ?? PillCatalog.definition(for: pill)?.name ?? tr("L’IA")
        announce(event, name: name, provider: provider, detail: detail, preview: preview) {
            // Through Launch Services: an app that is not in front cannot activate another one.
            if let host, !host.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: host) {
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
            } else if let provider { AIUsageManager.shared.focusApp(for: provider) }
        }
    }

    /// Said without a sound when the AI is already in front of the user.
    func heard(_ event: Event, pill: String) {
        if let provider = Self.provider(pill) { direct[event, default: []].insert(provider) }
    }

    /// The same, worked out from the AI's files.
    func post(_ event: Event, provider: AIProviderID, detail: String) {
        guard direct[event]?.contains(provider) != true else { return }
        if event == .finished { AIUsageManager.shared.pulse(provider) }
        announce(event, name: provider.displayName, provider: provider, detail: detail, preview: true) {
            AIUsageManager.shared.focusApp(for: provider)
        }
    }

    func example(_ event: Event) {
        announce(event, name: AIProviderID.claude.displayName, provider: .claude, detail: tr("Exemple"), preview: true) {}
    }

    /// `limits`: what started again, already in the app's language.
    func postReset(_ provider: AIProviderID, limits: [String]) {
        guard announcesResets else { return }
        if AppState.shared.aiCompletionSoundEnabled { SoundEngine.shared.play("greet") }
        show(icon: "arrow.counterclockwise.circle.fill", title: tr("Usage de %1$@ réinitialisé", provider.displayName),
             detail: limits.joined(separator: " · "), provider: provider) {
            AIUsageManager.shared.focusApp(for: provider)
        }
    }

    func play(_ event: Event) {
        let state = AppState.shared
        let name = event == .finished ? state.aiCompletionSoundName : waitingSound
        if state.aiCompletionSoundEnabled, name != "none" { SoundEngine.shared.play(name) }
    }

    /// The preview was clicked: the app the AI runs in comes forward.
    func openApp() { open?() }

    private func announce(_ event: Event, name: String, provider: AIProviderID?, detail: String, preview: Bool, open: @escaping () -> Void) {
        play(event)
        guard showsPreview, preview else { return }
        show(icon: event == .finished ? "checkmark.circle.fill" : "questionmark.circle.fill",
             title: event == .finished ? tr("%1$@ a fini", name) : tr("%1$@ attend ta réponse", name),
             detail: detail, provider: provider, open: open)
    }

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
