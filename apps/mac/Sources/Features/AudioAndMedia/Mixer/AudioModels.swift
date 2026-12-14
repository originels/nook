import AppKit
import CoreAudio
import Foundation

// MARK: - Audio Models

struct AudioAppInfo: Identifiable, Hashable {
    var id: pid_t { pid }
    let pid: pid_t
    let name: String
    let bundleID: String?
    let objectIDs: [AudioObjectID]
    let isRunningAudio: Bool
    /// The app that a helper belongs to, for its icon.
    var ownerPath: String? = nil

    private nonisolated(unsafe) static let iconCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 128
        return cache
    }()

    var icon: NSImage {
        let cacheKey = "\(pid)-\(persistenceKey)" as NSString
        if let cached = Self.iconCache.object(forKey: cacheKey) {
            return cached
        }
        if let ownerPath {
            let img = NSWorkspace.shared.icon(forFile: ownerPath)
            Self.iconCache.setObject(img, forKey: cacheKey)
            return img
        }
        if let app = NSRunningApplication(processIdentifier: pid), let img = app.icon {
            Self.iconCache.setObject(img, forKey: cacheKey)
            return img
        }
        if let bundleID,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let img = NSWorkspace.shared.icon(forFile: url.path)
            Self.iconCache.setObject(img, forKey: cacheKey)
            return img
        }
        return NSImage(systemSymbolName: "app.fill", accessibilityDescription: name) ?? NSImage()
    }

    var persistenceKey: String {
        bundleID ?? name
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(pid)
        hasher.combine(bundleID)
        hasher.combine(isRunningAudio)
        hasher.combine(objectIDs)
    }

    static func == (lhs: AudioAppInfo, rhs: AudioAppInfo) -> Bool {
        lhs.pid == rhs.pid
            && lhs.bundleID == rhs.bundleID
            && lhs.isRunningAudio == rhs.isRunningAudio
            && lhs.objectIDs == rhs.objectIDs
    }
}

enum AudioTransportKind: String, Codable {
    case builtIn
    case bluetooth
    case usb
    case display
    case virtual
    case other

    var sfSymbol: String {
        switch self {
        case .builtIn:   return "laptopcomputer"
        case .bluetooth: return "airpodspro"
        case .usb:       return "cable.connector"
        case .display:   return "display"
        case .virtual:   return "waveform.path"
        case .other:     return "speaker.wave.2"
        }
    }
}

struct AudioDeviceInfo: Identifiable, Hashable {
    var id: AudioDeviceID { deviceID }
    let deviceID: AudioDeviceID
    let uid: String
    let name: String
    let isOutput: Bool
    let isInput: Bool
    let transport: AudioTransportKind
    var isDefaultOutput: Bool
    var isDefaultInput: Bool
    var volume: Float
    var isMuted: Bool
}

struct PairedBluetoothAudio: Identifiable, Hashable {
    var id: String { address }
    let address: String
    let name: String
    let isConnected: Bool
}

enum BoostLevel: Float, CaseIterable, Codable, Identifiable {
    case x1 = 1.0
    case x2 = 2.0
    case x3 = 3.0
    case x4 = 4.0

    var id: Float { rawValue }

    var label: String {
        switch self {
        case .x1: return "1×"
        case .x2: return "2×"
        case .x3: return "3×"
        case .x4: return "4×"
        }
    }
}

// MARK: - 10-Band EQ

enum EQBand: Int, CaseIterable {
    case hz32 = 0, hz64, hz125, hz250, hz500, hz1k, hz2k, hz4k, hz8k, hz16k

    var frequency: Double {
        switch self {
        case .hz32:  return 32
        case .hz64:  return 64
        case .hz125: return 125
        case .hz250: return 250
        case .hz500: return 500
        case .hz1k:  return 1000
        case .hz2k:  return 2000
        case .hz4k:  return 4000
        case .hz8k:  return 8000
        case .hz16k: return 16000
        }
    }

    var label: String {
        switch self {
        case .hz32:  return "32"
        case .hz64:  return "64"
        case .hz125: return "125"
        case .hz250: return "250"
        case .hz500: return "500"
        case .hz1k:  return "1k"
        case .hz2k:  return "2k"
        case .hz4k:  return "4k"
        case .hz8k:  return "8k"
        case .hz16k: return "16k"
        }
    }
}

struct EQSettings: Codable, Equatable {
    static let bandCount = 10
    static let minGainDB: Float = -12
    static let maxGainDB: Float = 12

    var isEnabled: Bool
    var presetName: String
    var gains: [Float] // 10 values in dB

    static let flat = EQSettings(
        isEnabled: false,
        presetName: "Plat",
        gains: Array(repeating: 0, count: bandCount)
    )

    var clampedGains: [Float] {
        (0..<Self.bandCount).map { idx in
            let v = gains.indices.contains(idx) ? gains[idx] : 0
            return min(Self.maxGainDB, max(Self.minGainDB, v))
        }
    }
}

struct EQPresetItem: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let gains: [Float]

    static let builtIn: [EQPresetItem] = [
        EQPresetItem(name: "Plat",          gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        EQPresetItem(name: "Bass Boost",    gains: [6, 5, 4, 2, 0, 0, 0, 0, 1, 2]),
        EQPresetItem(name: "Voix Claires",  gains: [-3, -2, -1, 1, 3, 4, 4, 3, 1, -1]),
        EQPresetItem(name: "Électro",       gains: [5, 4, 2, 0, -1, 1, 2, 4, 5, 5]),
        EQPresetItem(name: "Acoustique",    gains: [3, 2, 1, 1, 2, 1, 2, 3, 3, 2]),
        EQPresetItem(name: "Podcast",       gains: [-4, -3, 0, 2, 4, 4, 3, 2, 0, -2]),
        EQPresetItem(name: "Nuit Douce",    gains: [-4, -2, 0, 1, 1, 0, -1, -2, -3, -4]),
        EQPresetItem(name: "Gaming FPS",    gains: [-3, -2, 0, 1, 2, 3, 5, 6, 4, 2]),
    ]
}

// MARK: - Persistence State per App

struct SavedAppAudioSettings: Codable, Equatable {
    var volume: Float = 1.0      // 0...1
    var boost: BoostLevel = .x1
    var isMuted: Bool = false
    var outputDeviceUID: String? = nil // nil = follow system default
    var eq: EQSettings = .flat
}

struct AudioPersistedStore: Codable {
    var appSettings: [String: SavedAppAudioSettings] = [:]
    var pinnedKeys: [String] = []
    var ignoredKeys: [String] = []
    var globalEQ: EQSettings = .flat
    var hudEnabled: Bool = true
}

struct AudioHUDPayload: Equatable {
    let iconName: String
    let title: String
    let subtitle: String
    let level: Float // 0...1 (or >1 when boosted)
    let isMuted: Bool
    /// The level is one to show (a volume), not a message.
    var hasLevel = false
    /// An AI's preview (AgentAlerts): its logo, and a click opens its app.
    var provider: AIProviderID?
    var isAgent = false
    /// Another track: its cover goes with it.
    var isTrack = false
    let timestamp: Date
}
