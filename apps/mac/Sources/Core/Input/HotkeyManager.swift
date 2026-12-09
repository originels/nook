import AppKit
import Carbon
import Foundation

// MARK: - Shortcut actions & bindings

enum MarkShortcutAction: String, CaseIterable, Codable, Identifiable {
    case toggleIsland
    case toggleClipboard
    case toggleKeePass
    case toggleDashboard
    case togglePrompt
    case toggleNotes
    case toggleAudio
    case toggleMicMute
    case appVolumeUp
    case appVolumeDown
    case appVolumeMute
    case toggleActivity
    case toggleSplit
    case togglePin

    var id: String { rawValue }

    var title: String {
        switch self {
        case .toggleIsland:    return "Ouvrir / Fermer Nook"
        case .toggleClipboard: return "Presse-papier"
        case .toggleKeePass:   return "Mots de passe"
        case .toggleDashboard: return "Dashboard SSH & VPN"
        case .togglePrompt:    return "Nook IA"
        case .toggleNotes:     return "Bloc-notes"
        case .toggleAudio:     return "Mixeur Audio"
        case .toggleMicMute:   return "Couper / Activer Micro"
        case .appVolumeUp:     return "Volume App +"
        case .appVolumeDown:   return "Volume App -"
        case .appVolumeMute:   return "Mute App active"
        case .toggleActivity:  return "Flux d'activité"
        case .toggleSplit:     return "Mode Split (2 vues)"
        case .togglePin:       return "Épingler / Désépingler"
        }
    }

    var subtitle: String {
        switch self {
        case .toggleIsland:    return "Affiche ou replie l'encoche principale"
        case .toggleClipboard: return "Ouvre directement l'historique presse-papier"
        case .toggleKeePass:   return "Accès rapide à vos mots de passe et identifiants"
        case .toggleDashboard: return "État VPN, IP publique et serveurs SSH"
        case .togglePrompt:    return "Ouvre Nook IA avec le contexte actif"
        case .toggleNotes:     return "Ouvre le bloc-notes Markdown et checklists"
        case .toggleAudio:     return "Ouvre le mixeur audio par app, sorties et EQ"
        case .toggleMicMute:   return "Coupe ou réactive le microphone par défaut"
        case .appVolumeUp:     return "Monte le son de l'application qui joue du son"
        case .appVolumeDown:   return "Baisse le son de l'application qui joue du son"
        case .appVolumeMute:   return "Coupe le son de l'application active"
        case .toggleActivity:  return "Historique des événements SSH, terminal et GitHub"
        case .toggleSplit:     return "Affiche deux modules côte à côte dans l'encoche"
        case .togglePin:       return "Empêche la fermeture automatique de l'encoche"
        }
    }

    var icon: String {
        switch self {
        case .toggleIsland:    return "macwindow"
        case .toggleClipboard: return "doc.on.clipboard"
        case .toggleKeePass:   return "lock.fill"
        case .toggleDashboard: return "network"
        case .togglePrompt:    return "bubble.left.fill"
        case .toggleNotes:     return "note.text"
        case .toggleAudio:     return "waveform"
        case .toggleMicMute:   return "mic.slash.fill"
        case .appVolumeUp:     return "speaker.plus.fill"
        case .appVolumeDown:   return "speaker.minus.fill"
        case .appVolumeMute:   return "speaker.slash.fill"
        case .toggleActivity:  return "bell.fill"
        case .toggleSplit:     return "rectangle.split.2x1"
        case .togglePin:       return "pin.fill"
        }
    }

    var targetView: IslandView? {
        switch self {
        case .toggleIsland:    return .overview
        case .toggleClipboard: return .clipboard
        case .toggleKeePass:   return .keepass
        case .toggleDashboard: return .dashboard
        case .togglePrompt:    return .prompt
        case .toggleNotes:     return .notes
        case .toggleAudio:     return .audioMixer
        case .toggleActivity:  return .activity
        case .toggleMicMute, .appVolumeUp, .appVolumeDown, .appVolumeMute, .toggleSplit, .togglePin:
            return nil
        }
    }

    var defaultBinding: ShortcutBinding {
        let cmdShift = NSEvent.ModifierFlags([.command, .shift]).rawValue
        let cmdOpt = NSEvent.ModifierFlags([.command, .option]).rawValue
        let ctrlOpt = NSEvent.ModifierFlags([.control, .option]).rawValue
        switch self {
        case .toggleIsland:
            return ShortcutBinding(enabled: true, modifiers: cmdShift, keyCode: ShortcutBinding.keyCode(for: "n", fallback: 45))
        case .toggleClipboard:
            return ShortcutBinding(enabled: true, modifiers: cmdShift, keyCode: ShortcutBinding.keyCode(for: "v", fallback: 9))
        case .toggleKeePass:
            return ShortcutBinding(enabled: true, modifiers: cmdShift, keyCode: ShortcutBinding.keyCode(for: "k", fallback: 40))
        case .toggleDashboard:
            return ShortcutBinding(enabled: true, modifiers: cmdShift, keyCode: ShortcutBinding.keyCode(for: "d", fallback: 2))
        case .togglePrompt:
            return ShortcutBinding(enabled: true, modifiers: cmdShift, keyCode: ShortcutBinding.keyCode(for: "i", fallback: 34))
        case .toggleNotes:
            return ShortcutBinding(enabled: true, modifiers: cmdShift, keyCode: ShortcutBinding.keyCode(for: "m", fallback: 41))
        case .toggleAudio:
            return ShortcutBinding(enabled: true, modifiers: cmdShift, keyCode: ShortcutBinding.keyCode(for: "a", fallback: 12))
        case .toggleMicMute:
            return ShortcutBinding(enabled: true, modifiers: cmdOpt, keyCode: ShortcutBinding.keyCode(for: "m", fallback: 41))
        case .appVolumeUp:
            return ShortcutBinding(enabled: true, modifiers: ctrlOpt, keyCode: 126) // ⌃⌥↑
        case .appVolumeDown:
            return ShortcutBinding(enabled: true, modifiers: ctrlOpt, keyCode: 125) // ⌃⌥↓
        case .appVolumeMute:
            return ShortcutBinding(enabled: true, modifiers: ctrlOpt, keyCode: ShortcutBinding.keyCode(for: "m", fallback: 41))
        case .toggleActivity:
            return ShortcutBinding(enabled: true, modifiers: cmdShift, keyCode: ShortcutBinding.keyCode(for: "l", fallback: 37))
        case .toggleSplit:
            return ShortcutBinding(enabled: true, modifiers: cmdShift, keyCode: 42)
        case .togglePin:
            return ShortcutBinding(enabled: true, modifiers: cmdShift, keyCode: ShortcutBinding.keyCode(for: "p", fallback: 35))
        }
    }
}

struct ShortcutBinding: Codable, Equatable {
    var enabled: Bool
    var modifiers: UInt
    var keyCode: UInt16

    var modifierFlags: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: modifiers).intersection([.command, .control, .option, .shift])
    }

    var carbonModifiers: UInt32 {
        let f = modifierFlags
        var result: UInt32 = 0
        if f.contains(.command) { result |= UInt32(cmdKey) }
        if f.contains(.shift)   { result |= UInt32(shiftKey) }
        if f.contains(.option)  { result |= UInt32(optionKey) }
        if f.contains(.control) { result |= UInt32(controlKey) }
        return result
    }

    var displayLabel: String {
        let f = modifierFlags
        var s = ""
        if f.contains(.control) { s += "⌃" }
        if f.contains(.option)  { s += "⌥" }
        if f.contains(.shift)   { s += "⇧" }
        if f.contains(.command) { s += "⌘" }
        s += Self.keyName(for: keyCode)
        return s.isEmpty ? "—" : s
    }

    static func keyCode(for targetChar: String, fallback: UInt16) -> UInt16 {
        let lower = targetChar.lowercased()
        let candidates: [UInt16] = [
            0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12, 13, 14, 15, 16, 17,
            30, 31, 32, 33, 34, 35, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 50
        ]
        for code in candidates {
            if let ch = translatedChar(for: code)?.lowercased(), ch == lower {
                return code
            }
        }
        return fallback
    }

    static func keyName(for code: UInt16) -> String {
        let special: [UInt16: String] = [
            36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
            98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
            123: "←", 124: "→", 125: "↓", 126: "↑"
        ]
        if let s = special[code] { return s }
        if let ch = translatedChar(for: code), !ch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ch.uppercased()
        }
        return "#\(code)"
    }

    private static func translatedChar(for keyCode: UInt16) -> String? {
        guard let inputSource = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let rawPtr = TISGetInputSourceProperty(inputSource, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layoutData = unsafeBitCast(rawPtr, to: CFData.self)
        guard let bytes = CFDataGetBytePtr(layoutData) else { return nil }
        let layoutPtr = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)

        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var realLength: Int = 0
        let status = UCKeyTranslate(
            layoutPtr,
            keyCode,
            UInt16(kUCKeyActionDisplay),
            0,
            UInt32(LMGetKbdType()),
            OptionBits(kUCKeyTranslateNoDeadKeysBit),
            &deadKeyState,
            chars.count,
            &realLength,
            &chars
        )
        guard status == noErr, realLength > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: realLength)
    }
}

// MARK: - Carbon Global Hotkey Manager

@MainActor
final class HotkeyManager: ObservableObject {
    static let shared = HotkeyManager()

    @Published private(set) var bindings: [MarkShortcutAction: ShortcutBinding] = [:]
    var onAction: ((MarkShortcutAction) -> Void)?

    private static let storageKey = "mark.shortcuts.v1"
    private static let hotKeySignature: OSType = 0x4D524B31 // 'MRK1'

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var idToAction: [UInt32: MarkShortcutAction] = [:]
    private var isPaused = false

    private init() {
        loadBindings()
        installCarbonHandler()
        registerAllHotKeys()
    }

    func binding(for action: MarkShortcutAction) -> ShortcutBinding {
        bindings[action] ?? action.defaultBinding
    }

    func setEnabled(_ enabled: Bool, for action: MarkShortcutAction) {
        var b = binding(for: action)
        b.enabled = enabled
        bindings[action] = b
        persistAndReload()
    }

    func updateBinding(for action: MarkShortcutAction, modifiers: UInt, keyCode: UInt16) {
        var b = binding(for: action)
        b.modifiers = modifiers
        b.keyCode = keyCode
        b.enabled = true
        bindings[action] = b
        persistAndReload()
    }

    func resetDefaults() {
        var fresh: [MarkShortcutAction: ShortcutBinding] = [:]
        for action in MarkShortcutAction.allCases {
            fresh[action] = action.defaultBinding
        }
        bindings = fresh
        persistAndReload()
    }

    func pauseForRecording() {
        isPaused = true
        unregisterAllHotKeys()
    }

    func resumeAfterRecording() {
        isPaused = false
        registerAllHotKeys()
    }

    // MARK: - Persistence

    private func loadBindings() {
        let ud = UserDefaults.standard
        if let data = ud.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([String: ShortcutBinding].self, from: data) {
            var loaded: [MarkShortcutAction: ShortcutBinding] = [:]
            for action in MarkShortcutAction.allCases {
                loaded[action] = decoded[action.rawValue] ?? action.defaultBinding
            }
            bindings = loaded
            return
        }

        // Initial defaults + migration from legacy single-hotkey keys
        var initial: [MarkShortcutAction: ShortcutBinding] = [:]
        for action in MarkShortcutAction.allCases {
            initial[action] = action.defaultBinding
        }
        if ud.object(forKey: "hotkeyEnabled") != nil {
            let enabled = ud.bool(forKey: "hotkeyEnabled")
            let flags = UInt(ud.integer(forKey: "hotkeyFlags"))
            let code = UInt16(ud.integer(forKey: "hotkeyCode"))
            if flags != 0 {
                initial[.toggleIsland] = ShortcutBinding(enabled: enabled, modifiers: flags, keyCode: code)
            }
        }
        bindings = initial
        persistBindings()
    }

    private func persistBindings() {
        var rawDict: [String: ShortcutBinding] = [:]
        for (action, binding) in bindings {
            rawDict[action.rawValue] = binding
        }
        if let data = try? JSONEncoder().encode(rawDict) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    private func persistAndReload() {
        persistBindings()
        if !isPaused {
            registerAllHotKeys()
        }
    }

    // MARK: - Carbon registration

    private func installCarbonHandler() {
        guard eventHandlerRef == nil else { return }
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let callback: EventHandlerUPP = { _, event, _ -> OSStatus in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let err = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard err == noErr else { return err }
            let capturedID = hotKeyID.id
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    HotkeyManager.shared.handleHotKey(id: capturedID)
                }
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            nil,
            &eventHandlerRef
        )
    }

    private func registerAllHotKeys() {
        unregisterAllHotKeys()

        for (index, action) in MarkShortcutAction.allCases.enumerated() {
            let binding = binding(for: action)
            guard binding.enabled, binding.carbonModifiers != 0 else { continue }

            let id = UInt32(index + 1)
            let hotKeyID = EventHotKeyID(signature: Self.hotKeySignature, id: id)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                UInt32(binding.keyCode),
                binding.carbonModifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                hotKeyRefs[id] = ref
                idToAction[id] = action
            }
        }
    }

    private func unregisterAllHotKeys() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        idToAction.removeAll()
    }

    private func handleHotKey(id: UInt32) {
        guard !isPaused, let action = idToAction[id] else { return }
        onAction?(action)
    }
}
