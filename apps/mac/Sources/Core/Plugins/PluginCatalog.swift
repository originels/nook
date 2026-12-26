import Foundation

/// The plugins Nook knows about. For now they are all built in; later the same
/// manifests come from Nook's GitHub, signed.
enum PluginCatalog {
    static let keepassURL = URL(string: "https://github.com/keepassxreboot/keepassxc")

    /// Computed, not stored: the names follow the language when it changes.
    static var all: [PluginManifest] { [
        make("screen", tr("Screen"), tr("Captures d’écran, annotation et texte copié."), "camera.viewfinder",
             features: [PluginFeature("capture", tr("Captures"), sizeKB: 500, required: true, needs: [.screenRecording]),
                        PluginFeature("annotate", tr("Annotation"), sizeKB: 250),
                        PluginFeature("ocr", tr("Copier le texte (OCR)"), sizeKB: 150)],
             places: [.homeCard, .hubCard, .shortcut], suggested: true),
        make("record", tr("Enregistrer"), tr("Filmer l’écran, avec ou sans ta voix."), "record.circle",
             features: [PluginFeature("video", tr("Vidéo de l’écran"), sizeKB: 700, required: true, needs: [.screenRecording]),
                        PluginFeature("voice", tr("Ta voix"), sizeKB: 100, needs: [.microphone])],
             places: [.closedNotch, .notchPage, .hubCard, .shortcut]),
        make("replay", tr("Replay"), tr("Garde les dernières secondes de l’écran, prêtes à enregistrer."), "gobackward",
             features: [PluginFeature("buffer", tr("Replay instantané"), sizeKB: 1200, required: true, needs: [.screenRecording])],
             places: [.closedNotch, .hubCard, .shortcut]),
        make("clip", tr("Presse-papier"), tr("L’historique de ce que tu copies."), "doc.on.clipboard",
             features: [PluginFeature("history", tr("Historique"), sizeKB: 600, required: true),
                        PluginFeature("images", tr("Images et fichiers"), sizeKB: 200),
                        PluginFeature("pins", tr("Éléments épinglés"), sizeKB: 100)],
             places: [.notchPage, .hubCard, .shortcut], suggested: true),
        make("ai", tr("Usage IA"), tr("Tes quotas Claude, Codex et autres, avec l’historique."), "gauge.with.needle",
             features: [PluginFeature("quota", tr("Quotas"), sizeKB: 400, required: true, needs: [.keychain]),
                        PluginFeature("history", tr("Historique"), sizeKB: 300),
                        PluginFeature("stats", tr("Statistiques"), sizeKB: 500),
                        PluginFeature("alerts", tr("Alertes de limite"), sizeKB: 50, needs: [.notifications]),
                        PluginFeature("cost", tr("Coût estimé"), sizeKB: 50, onByDefault: false)],
             places: [.closedNotch, .notchPage, .homeCard, .hubCard],
             apps: ["com.anthropic.claudefordesktop", "com.openai.chat"]),
        make("audio", tr("Audio"), tr("Le volume par app, l’égaliseur et tes sorties."), "waveform",
             features: [PluginFeature("mixer", tr("Volume par app"), sizeKB: 900, required: true, needs: [.systemAudio]),
                        PluginFeature("eq", tr("Égaliseur"), sizeKB: 300),
                        PluginFeature("outputs", tr("Sorties et Bluetooth"), sizeKB: 150, needs: [.bluetooth])],
             places: [.closedNotch, .notchPage, .hubCard], suggested: true),
        make("code", tr("Affichage du code"), tr("Ce que font Claude Code et les autres agents, et leurs demandes."), "chevron.left.forwardslash.chevron.right",
             features: [PluginFeature("live", tr("Suivi en direct"), sizeKB: 500, required: true),
                        PluginFeature("approvals", tr("Demandes à valider"), sizeKB: 200, needs: [.notifications])],
             places: [.closedNotch, .notchPage, .homeCard, .hubCard]),
        make("pass", tr("Mots de passe"), tr("Ton coffre KeePassXC, Touch ID, passkeys et codes A2F."), "lock.fill",
             basedOn: [PluginBasedOn(name: "KeePassXC", url: keepassURL)],
             features: [PluginFeature("vault", tr("Coffre KeePassXC"), sizeKB: 900, required: true, needs: [.keychain]),
                        PluginFeature("touchid", tr("Touch ID"), sizeKB: 100),
                        PluginFeature("passkeys", tr("Passkeys"), sizeKB: 600, needs: [.passwordProvider]),
                        PluginFeature("totp", tr("Codes A2F"), sizeKB: 200),
                        PluginFeature("generator", tr("Générateur"), sizeKB: 100)],
             places: [.closedNotch, .notchPage, .homeCard, .hubCard, .menuBar, .shortcut],
             apps: ["org.keepassxc.keepassxc"]),
        make("music", tr("Musique"), tr("Ce qui joue, la pochette et les commandes."), "music.note",
             features: [PluginFeature("player", tr("Lecture"), sizeKB: 400, required: true, needs: [.automationMusic]),
                        PluginFeature("spotify", tr("Spotify"), sizeKB: 100, needs: [.automationSpotify]),
                        PluginFeature("wave", tr("Onde animée"), sizeKB: 100)],
             places: [.closedNotch, .notchPage, .homeCard, .hubCard], suggested: true,
             apps: ["com.spotify.client"]),
        make("cal", tr("Calendrier"), tr("Ton prochain rendez-vous et tes rappels."), "calendar",
             features: [PluginFeature("events", tr("Agenda"), sizeKB: 400, required: true, needs: [.calendars]),
                        PluginFeature("reminders", tr("Rappels"), sizeKB: 200, needs: [.reminders])],
             places: [.closedNotch, .notchPage, .homeCard, .hubCard], suggested: true),
        make("calc", tr("Calculette"), tr("Calculs rapides, devises, unités et fuseaux."), "plusminus",
             features: [PluginFeature("calc", tr("Calculs"), sizeKB: 150, required: true),
                        PluginFeature("convert", tr("Convertisseur"), sizeKB: 150)],
             places: [.notchPage, .hubCard, .shortcut]),
        make("stocks", tr("Bourse"), tr("Tes actions du jour."), "chart.line.uptrend.xyaxis",
             features: [PluginFeature("quotes", tr("Cours"), sizeKB: 600, required: true)],
             places: [.closedNotch, .notchPage, .hubCard]),
        make("notes", tr("Bloc-notes"), tr("Notes Markdown et listes à cocher, dans l’encoche."), "note.text",
             features: [PluginFeature("notes", tr("Notes"), sizeKB: 300, required: true),
                        PluginFeature("checklists", tr("Listes à cocher"), sizeKB: 100)],
             places: [.notchPage, .hubCard, .shortcut]),
        make("menubar", tr("Barre des menus"), tr("Cache les icônes de la barre des menus que tu ne veux pas voir."), "menubar.rectangle",
             features: [PluginFeature("hide", tr("Cacher des icônes"), sizeKB: 900, required: true)],
             places: [.menuBar, .hubCard]),
    ] + (NookTouchBar.isAvailable ? [
        make("touchbar", "Touch Bar", tr("Nook et tes raccourcis sur la Touch Bar."), "rectangle.and.hand.point.up.left",
             features: [PluginFeature("bar", tr("Barre Nook"), sizeKB: 200, required: true)],
             places: [.hubCard]),
    ] : []) + [
        make("shelf", tr("Étagère"), tr("Pose des fichiers, dépose-les ailleurs."), "tray.full",
             features: [PluginFeature("dragdrop", tr("Glisser-déposer"), sizeKB: 400, required: true)],
             places: [.closedNotch, .notchPage, .hubCard]),
        make("camera", tr("Caméra miroir"), tr("Vérifie ta tête avant un appel."), "web.camera",
             features: [PluginFeature("mirror", tr("Miroir"), sizeKB: 300, required: true, needs: [.camera])],
             places: [.notchPage, .hubCard, .shortcut]),
        make("colors", tr("Couleurs"), tr("Une pipette pour tout l’écran."), "eyedropper",
             features: [PluginFeature("picker", tr("Pipette"), sizeKB: 200, required: true, needs: [.screenRecording])],
             places: [.notchPage, .hubCard, .shortcut]),
        make("net", tr("Réseau"), tr("Vitesse, Wi-Fi et VPN."), "wifi",
             features: [PluginFeature("speed", tr("Débit"), sizeKB: 150, required: true),
                        PluginFeature("wifi", tr("Nom du Wi-Fi"), sizeKB: 150, needs: [.location])],
             places: [.closedNotch, .notchPage, .hubCard], beta: true),
        make("weather", tr("Météo"), tr("Le temps et la pluie dans l’heure."), "cloud.sun",
             features: [PluginFeature("forecast", tr("Prévisions"), sizeKB: 300, required: true)],
             places: [.closedNotch, .notchPage, .homeCard, .hubCard], beta: true),
        make("profiles", tr("Profils"), tr("Nook change avec tes modes Concentration."), "moon.fill",
             features: [PluginFeature("focus", tr("Modes Concentration"), sizeKB: 250, required: true, needs: [.fullDiskAccess])],
             places: [.hubCard], beta: true),
    ] }

    static func manifest(_ id: String) -> PluginManifest? { all.first { $0.id == id } }

    static func tags(_ id: String) -> [String] {
        switch id {
        case "screen":   return [tr("capture"), tr("écran"), tr("texte")]
        case "record":   return [tr("vidéo"), tr("écran"), tr("micro")]
        case "replay":   return [tr("vidéo"), tr("écran")]
        case "clip":     return [tr("copier-coller"), tr("historique")]
        case "ai":       return [tr("ia"), tr("quotas"), tr("stats")]
        case "audio":    return [tr("audio"), tr("mixeur"), tr("égaliseur")]
        case "code":     return [tr("code"), tr("ia"), tr("terminal")]
        case "pass":     return [tr("sécurité"), tr("mots de passe"), tr("passkeys")]
        case "music":    return [tr("musique"), tr("audio"), tr("lecteur")]
        case "cal":      return [tr("agenda"), tr("rappels")]
        case "calc":     return [tr("calcul"), tr("conversion")]
        case "stocks":   return [tr("finance"), tr("bourse")]
        case "notes":    return [tr("notes"), tr("markdown")]
        case "menubar":  return [tr("barre des menus"), tr("icônes")]
        case "touchbar": return [tr("touch bar"), tr("raccourcis")]
        case "shelf":    return [tr("fichiers"), tr("glisser-déposer")]
        case "camera":   return [tr("caméra"), tr("visio")]
        case "colors":   return [tr("couleurs"), tr("design")]
        case "net":      return [tr("réseau"), tr("wi-fi"), tr("vpn")]
        case "weather":  return [tr("météo")]
        case "profiles": return [tr("concentration"), tr("profils")]
        default:         return []
        }
    }

    private static func make(_ id: String, _ name: String, _ summary: String, _ icon: String,
                             basedOn: [PluginBasedOn] = [], features: [PluginFeature],
                             places: [PluginPlace], suggested: Bool = false, beta: Bool = false,
                             apps: [String] = []) -> PluginManifest {
        PluginManifest(id: id, name: name, summary: summary, icon: icon, version: "1.0",
                       source: .builtIn, basedOn: basedOn, features: features, places: places,
                       beta: beta, suggestedAtInstall: suggested, suggestedWhenInstalled: apps)
    }
}
