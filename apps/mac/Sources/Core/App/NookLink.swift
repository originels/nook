#if !APPSTORE
import Foundation

/// Deep links that open a page of Nook Hub:
/// `nook://audio`, `nook://keepass`, `nook://clipboard`, `nook://usage`, etc.
enum NookLink {
    static let scheme = "nook"

    /// The page a link opens, or nil when it isn't one of Nook's links.
    static func page(for url: URL) -> HubPage? {
        guard let s = url.scheme?.lowercased(), s == scheme || s == "mark" else { return nil }
        let name = (url.host ?? url.path).trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        switch name {
        case "setup", "permissions":       return .setupPermissions
        case "keepass", "vault":           return .vaultKeePass
        case "audio", "mixer":             return .markAudioMixer
        case "translate":                  return .markTranslate
        case "clipboard":                  return .markClipboard
        case "notes":                      return .markNotes
        case "captures", "clips":          return .captures
        case "replay", "clip":             return .markReplayClip
        case "system", "cleaner":          return .markSystem
        case "menubar":                    return .menuBar
        case "stocks", "bourse":           return .stocks
        case "shelf", "etagere":           return .shelf
        case "weather", "meteo":           return .weather
        case "profiles", "profils":        return .profiles
        case "touchbar":                   return NookTouchBar.isAvailable ? .touchBar : nil
        case "chat", "ai":                 return .markChatAI
        case "usage", "quotas":            return .markAIUsage
        case "stats":                      return .aiStats
        case "modules":                    return .modules
        default:                           return nil
        }
    }
}
#endif
