import AppKit
import Foundation
import SwiftUI

enum MarkModule: String, CaseIterable, Codable, Identifiable {
    case audio      = "Audio (FineTune)"
    case replayClip = "Replay Clip"
    case clipboard  = "Presse-papier"
    case notes      = "Bloc-notes"
    case keepass    = "KeePassXC"
    case translate  = "Quick Translate"
    case capture    = "Capture & Pipette"
    case system     = "Système & Cleaner"
    case cloudDev   = "Cloud & Dev (Wrangler/Vercel)"
    case localAI    = "IA Locale (Ollama)"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .audio:      return "Audio Studio"
        case .replayClip: return "Clips & Replay"
        case .clipboard:  return tr("Presse-papier")
        case .notes:      return tr("Bloc-notes")
        case .keepass:    return tr("Mots de passe")
        case .translate:  return tr("Traduction Nook")
        case .capture:    return tr("Captures & Pipette")
        case .system:     return tr("Système & Cleaner")
        case .cloudDev:   return tr("Activité")
        case .localAI:    return tr("Nook IA")
        }
    }

    var icon: String {
        switch self {
        case .audio:      return "waveform"
        case .replayClip: return "film.fill"
        case .clipboard:  return "doc.on.clipboard"
        case .notes:      return "note.text"
        case .keepass:    return "lock.fill"
        case .translate:  return "character.book.closed.fill"
        case .capture:    return "camera.viewfinder"
        case .system:     return "cpu"
        case .cloudDev:   return "hammer.fill"
        case .localAI:    return "sparkles"
        }
    }

    var description: String {
        switch self {
        case .audio:      return tr("Mixeur par app, EQ 10B, Micro, Bluetooth")
        case .replayClip: return tr("Capture vidéo 1 clic & replay instantané")
        case .clipboard:  return tr("Historique texte, images, fichiers, liens")
        case .notes:      return tr("Bloc-notes Markdown & checklists")
        case .keepass:    return tr("Coffre d’identifiants, Passkeys & 2FA")
        case .translate:  return tr("Traduction hors-ligne intégrée à Nook")
        case .capture:    return tr("Capture annotée, OCR & Pipette HEX")
        case .system:     return tr("Smart Sleep, Batterie, Réseau, USB, Cleaner")
        case .cloudDev:   return tr("Journal d’activité des agents")
        case .localAI:    return tr("Assistant Nook IA hors-ligne & Cloud")
        }
    }

    var accentHex: String {
        switch self {
        case .audio:      return "#22C55E"
        case .replayClip: return "#14B8A6"
        case .clipboard:  return "#38BDF8"
        case .notes:      return "#F59E0B"
        case .keepass:    return "#A78BFA"
        case .translate:  return "#EC4899"
        case .capture:    return "#F97316"
        case .system:     return "#8B5CF6"
        case .cloudDev:   return "#3B82F6"
        case .localAI:    return "#6366F1"
        }
    }
}

@MainActor
final class FeatureConfigManager: ObservableObject {
    static let shared = FeatureConfigManager()

    static let colorChoices: [String] = [
        "#38BDF8", // Sky
        "#8B5CF6", // Violet
        "#22C55E", // Emerald
        "#F97316", // Orange
        "#EC4899", // Pink
        "#F59E0B", // Amber
    ]

    nonisolated static var currentAvatarName: String {
        let raw = UserDefaults.standard.string(forKey: "nook.avatarName")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? "Mark" : raw
    }

    var displayAvatarName: String {
        let raw = avatarName.trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "Mark" : raw
    }

    @Published var avatarName: String = "Mark" {
        didSet { UserDefaults.standard.set(avatarName, forKey: "nook.avatarName") }
    }
    @Published var avatarAccentHex: String = "#FB923C" {
        didSet { UserDefaults.standard.set(avatarAccentHex, forKey: "nook.avatarAccent") }
    }
    @Published var enabledModules: Set<MarkModule> = Set(MarkModule.allCases) {
        didSet {
            saveModules()
            let added = enabledModules.subtracting(oldValue)
            for mod in added {
                ensureModuleReady(mod)
            }
        }
    }
    @Published var hasCompletedSetup: Bool = false {
        didSet { UserDefaults.standard.set(hasCompletedSetup, forKey: "nook.setupCompleted") }
    }

    // Batch Dependency Installer State
    @Published private(set) var isInstallingDeps: Bool = false
    @Published private(set) var installProgressText: String = ""
    @Published private(set) var installProgressRatio: Double = 0

    private let modulesKey = "nook.enabledModules.v1"

    private init() {
        let ud = UserDefaults.standard
        if let name = ud.string(forKey: "nook.avatarName"),
           !name.trimmingCharacters(in: .whitespaces).isEmpty {
            avatarName = name
        }
        if let hex = ud.string(forKey: "nook.avatarAccent") {
            avatarAccentHex = hex
        }
        if let data = ud.data(forKey: modulesKey),
           let arr = try? JSONDecoder().decode([String].self, from: data) {
            // Strings first: a module removed since the last run must not lose the other choices.
            enabledModules = Set(arr.compactMap(MarkModule.init(rawValue:)))
        }
        hasCompletedSetup = ud.bool(forKey: "nook.setupCompleted")
    }

    private func saveModules() {
        if let data = try? JSONEncoder().encode(Array(enabledModules)) {
            UserDefaults.standard.set(data, forKey: modulesKey)
        }
    }

    func isEnabled(_ module: MarkModule) -> Bool {
        enabledModules.contains(module)
    }

    func toggleModule(_ module: MarkModule) {
        if enabledModules.contains(module) {
            enabledModules.remove(module)
        } else {
            enabledModules.insert(module)
        }
    }

    /// Automatically prepares offline runtimes in the background as soon as a module is enabled on this Mac.
    func ensureModuleReady(_ module: MarkModule) {
        switch module {
        case .localAI:
            LocalLLMService.shared.ensureReadyInBackground()
        case .translate:
            if !ArgosTranslateService.shared.isRuntimeInstalled || ArgosTranslateService.shared.installedPairs.isEmpty {
                ArgosTranslateService.shared.installRuntimeAndCorePacks(includeAllLanguages: false)
            }
        case .keepass:
            if !KeePassDaemonBridge.verifyRuntimeImport() {
                KeePassManager.shared.installRuntimeIfNeeded()
            } else {
                KeePassManager.shared.repairBrowserIntegration()
            }
        default:
            break
        }
    }

    /// Ensures any already-enabled offline AI / Translation / Passwords modules prepare silently after startup.
    func syncEnabledModulesOnStartup() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self else { return }
            if self.enabledModules.contains(.translate) {
                self.ensureModuleReady(.translate)
            }
            if self.enabledModules.contains(.localAI) {
                self.ensureModuleReady(.localAI)
            }
            if self.enabledModules.contains(.keepass) {
                self.ensureModuleReady(.keepass)
            }
        }
    }

    func isViewEnabled(_ view: IslandView) -> Bool {
        switch view {
        case .audioMixer, .audioDevices, .audioEQ:
            return enabledModules.contains(.audio)
        case .replayClip:
            return enabledModules.contains(.replayClip)
        case .clipboard:
            return enabledModules.contains(.clipboard) || enabledModules.contains(.replayClip) || true
        case .notes:
            return enabledModules.contains(.notes)
        case .keepass:
            return enabledModules.contains(.keepass)
        case .quickTranslate:
            return enabledModules.contains(.translate)
        case .systemOverview:
            return enabledModules.contains(.system)
        case .activity:
            return enabledModules.contains(.cloudDev)
        case .prompt:
            return enabledModules.contains(.localAI)
        default:
            return true
        }
    }

    func isPillarEnabled(_ pillar: MarkPillar) -> Bool {
        switch pillar {
        case .hub:
            return true
        case .tools:
            return enabledModules.contains(.clipboard)
                || enabledModules.contains(.keepass)
                || enabledModules.contains(.localAI)
        case .media:
            return enabledModules.contains(.audio)
        }
    }

    /// Downloads & verifies dependencies required by the user's selected modules all at once
    func installAllSelectedDependencies() {
        guard !isInstallingDeps else { return }
        isInstallingDeps = true
        installProgressRatio = 0.05
        installProgressText = tr("Vérification des modules sélectionnés…")

        let needSystem = enabledModules.contains(.system)
        let needKeepass = enabledModules.contains(.keepass)
        let needTranslate = enabledModules.contains(.translate)
        let needLocalAI = enabledModules.contains(.localAI)

        Task {
            let env = ArgosTranslateService.nonInteractiveEnv()
            let brew = ShellTools.findExecutable(["brew"])?.path

            if needSystem {
                await MainActor.run {
                    self.installProgressRatio = 0.15
                    self.installProgressText = tr("Vérification de Mac Cleaner…")
                }
                if ShellTools.findExecutable(["mo"]) == nil, let brew {
                    await Task.detached(priority: .utility) {
                        _ = Self.runSync(brew, ["install", "tw93/tap/mole"], env: env)
                    }.value
                }
            }

            if needKeepass {
                await MainActor.run {
                    self.installProgressRatio = 0.25
                    self.installProgressText = tr("Préparation du coffre d’identifiants…")
                }
                if !KeePassDaemonBridge.verifyRuntimeImport() {
                    KeePassManager.shared.installRuntimeIfNeeded()
                    while KeePassManager.shared.isInstallingRuntime {
                        try? await Task.sleep(nanoseconds: 250_000_000)
                    }
                } else {
                    KeePassManager.shared.repairBrowserIntegration()
                }
            }

            if needTranslate {
                await MainActor.run {
                    self.installProgressRatio = 0.35
                    self.installProgressText = tr("Préparation de Traduction Nook (hors-ligne)…")
                }
                if !ArgosTranslateService.shared.isRuntimeInstalled || ArgosTranslateService.shared.installedPairs.isEmpty {
                    ArgosTranslateService.shared.installRuntimeAndCorePacks(includeAllLanguages: false)
                    while ArgosTranslateService.shared.isInstalling {
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        await MainActor.run {
                            self.installProgressText = ArgosTranslateService.shared.statusText
                        }
                    }
                }
            }

            if needLocalAI {
                await MainActor.run {
                    self.installProgressRatio = 0.72
                    self.installProgressText = tr("Configuration de Nook IA (hors-ligne)…")
                }
                let ok = await Task.detached(priority: .utility) {
                    var ollama = ShellTools.findExecutable(["ollama"])?.path
                    if ollama == nil, let brew {
                        _ = Self.runSync(brew, ["install", "ollama"], env: env)
                        ollama = ShellTools.findExecutable(["ollama"])?.path
                    }
                    guard let ollama else { return false }
                    let pServe = Process()
                    pServe.executableURL = URL(fileURLWithPath: ollama)
                    pServe.arguments = ["serve"]
                    pServe.environment = env
                    try? pServe.run()
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    let list = Self.runSync(ollama, ["list"], env: env)
                    if !list.contains("llama3.2:1b") {
                        _ = Self.runSync(ollama, ["pull", "llama3.2:1b"], env: env)
                    }
                    return true
                }.value
                if ok {
                    LocalLLMService.shared.refreshStatus()
                }
            }

            await MainActor.run {
                SystemMonitorManager.shared.refreshMoleStatus()
                self.installProgressRatio = 1.0
                self.installProgressText = tr("✓ Tout est prêt pour %1$@ !", self.displayAvatarName)
                self.isInstallingDeps = false
            }
        }
    }

    nonisolated private static func runSync(_ path: String, _ args: [String], env: [String: String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do {
            try p.run()
            p.waitUntilExit()
            return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }
}
