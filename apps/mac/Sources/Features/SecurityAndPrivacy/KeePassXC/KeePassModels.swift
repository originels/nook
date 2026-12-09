import AppKit
import Foundation

// MARK: - KeePassXC Models

struct KeePassGroup: Identifiable, Hashable, Codable, Sendable {
    var id: String { uuid }
    let uuid: String
    let name: String
    let notes: String
    let parentUuid: String?
    let path: String
    let isRoot: Bool
    let isRecycleBin: Bool
    let iconId: Int
    let entryCount: Int
}

struct KeePassCustomField: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var key: String
    var value: String
    var isProtected: Bool

    enum CodingKeys: String, CodingKey {
        case key, value, isProtected
    }

    init(id: UUID = UUID(), key: String, value: String, isProtected: Bool) {
        self.id = id
        self.key = key
        self.value = value
        self.isProtected = isProtected
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = UUID()
        self.key = try c.decode(String.self, forKey: .key)
        self.value = try c.decode(String.self, forKey: .value)
        self.isProtected = try c.decodeIfPresent(Bool.self, forKey: .isProtected) ?? false
    }
}

struct KeePassAttachment: Identifiable, Hashable, Codable, Sendable {
    let id: Int
    let filename: String
    let size: Int

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}

struct KeePassHistoryItem: Identifiable, Hashable, Codable, Sendable {
    var id: Int { index }
    let index: Int
    let title: String
    let username: String
    let password: String
    let url: String
    let notes: String
    let mtime: String
}

struct KeePassEntry: Identifiable, Hashable, Codable, Sendable {
    var id: String { uuid }
    let uuid: String
    let groupUuid: String
    let groupPath: String
    let isTrashed: Bool
    let title: String
    let username: String
    let password: String
    let url: String
    let notes: String
    let tags: [String]
    let iconId: Int
    let customIconBase64: String?
    let expires: Bool
    let expiryTime: String?
    let isExpired: Bool
    let ctime: String?
    let mtime: String?
    let otpUri: String?
    let totpCode: String?
    let totpRemaining: Int?
    let autotypeEnabled: Bool
    let autotypeSequence: String?
    let customProperties: [KeePassCustomField]
    let attachments: [KeePassAttachment]
    let history: [KeePassHistoryItem]
    let passkeyRpId: String?
    let passkeyUsername: String?

    var isPasskey: Bool {
        !(passkeyRpId ?? "").isEmpty
    }

    var name: String { title.isEmpty ? "(Sans titre)" : title }
    var path: String { groupPath.isEmpty ? name : "\(groupPath)/\(name)" }

    var hostDisplay: String {
        guard !url.isEmpty else { return "" }
        let normalized = url.contains("://") ? url : "https://\(url)"
        return URL(string: normalized)?.host ?? url
    }

    var entropyBits: Double {
        KeePassStrength.entropyBits(for: password)
    }

    var strength: KeePassStrength {
        KeePassStrength.evaluate(password)
    }

    var iconImage: NSImage? {
        guard let b64 = customIconBase64,
              let data = Data(base64Encoded: b64) else {
            return nil
        }
        return NSImage(data: data)
    }
}

enum KeePassStrength: Int, Sendable {
    case empty = 0
    case weak = 1
    case fair = 2
    case good = 3
    case strong = 4

    var label: String {
        switch self {
        case .empty:  return "Vide"
        case .weak:   return "Faible"
        case .fair:   return "Moyen"
        case .good:   return "Bon"
        case .strong: return "Excellent"
        }
    }

    var hexColor: String {
        switch self {
        case .empty:  return "#6B7280"
        case .weak:   return "#EF4444"
        case .fair:   return "#F59E0B"
        case .good:   return "#38BDF8"
        case .strong: return "#22C55E"
        }
    }

    static func entropyBits(for password: String) -> Double {
        guard !password.isEmpty else { return 0 }
        var hasLower = false
        var hasUpper = false
        var hasDigit = false
        var hasSpecial = false
        for scalar in password.unicodeScalars {
            if CharacterSet.lowercaseLetters.contains(scalar) { hasLower = true }
            else if CharacterSet.uppercaseLetters.contains(scalar) { hasUpper = true }
            else if CharacterSet.decimalDigits.contains(scalar) { hasDigit = true }
            else { hasSpecial = true }
        }
        var pool = 0.0
        if hasLower { pool += 26 }
        if hasUpper { pool += 26 }
        if hasDigit { pool += 10 }
        if hasSpecial { pool += 32 }
        if pool <= 1 { pool = 26 }
        // Penalize repeated characters gently using unique ratio
        let uniqueRatio = max(0.35, Double(Set(password).count) / Double(password.count))
        return Double(password.count) * log2(pool) * uniqueRatio
    }

    static func evaluate(_ password: String) -> KeePassStrength {
        if password.isEmpty { return .empty }
        let bits = entropyBits(for: password)
        if bits < 40 { return .weak }
        if bits < 60 { return .fair }
        if bits < 80 { return .good }
        return .strong
    }
}

struct KeePassDatabaseInfo: Equatable, Codable, Sendable {
    let path: String
    let name: String
    let description: String
    let defaultUsername: String
    let version: String
    let kdf: String
    let cipher: String
    let databaseHash: String
    let rootGroupUuid: String
    let recycleBinUuid: String?
}

struct KeePassBrowserKey: Identifiable, Hashable, Codable, Sendable {
    var id: String
    let created: String
    let publicKey: String
}

struct KeePassPendingAssociation: Identifiable, Equatable, Sendable {
    var id: String { requestId }
    let requestId: String
    let clientId: String
    let idKey: String
    let suggestedId: String
}

struct KeePassPasskeyCandidate: Identifiable, Equatable, Codable, Sendable {
    var id: String { uuid }
    let uuid: String
    let username: String
    let title: String
    let credentialId: String

    var displayName: String {
        username.isEmpty ? title : username
    }

    var secondaryLabel: String? {
        if !username.isEmpty && !title.isEmpty && title != username {
            return title
        }
        guard !credentialId.isEmpty else { return nil }
        return String(credentialId.prefix(12)) + "…"
    }
}

struct KeePassPendingPasskeyRequest: Identifiable, Equatable, Sendable {
    var id: String { requestId }
    let requestId: String
    let rpId: String
    let rpName: String
    let username: String
    let origin: String
    let isRegistration: Bool
    let candidates: [KeePassPasskeyCandidate]

    func resolvedUuid(preferred: String) -> String {
        if candidates.contains(where: { $0.uuid == preferred }) {
            return preferred
        }
        return candidates.first?.uuid ?? ""
    }
}

enum KeePassUnlockMode: String, CaseIterable, Codable, Sendable {
    case touchID = "Touch ID"
    case fullPassword = "Mot de passe complet"
}

struct KeePassBrowserStatus: Identifiable, Equatable, Sendable {
    var id: String { name }
    let name: String
    let appInstalled: Bool
    let manifestPath: String
    let isConfigured: Bool
}

struct KeePassGeneratorConfig: Codable, Equatable, Sendable {
    var isPassphrase: Bool = false
    var length: Int = 20
    var useUpper: Bool = true
    var useLower: Bool = true
    var useDigits: Bool = true
    var useSpecial: Bool = true
    var excludeLookAlike: Bool = false
    var excludedChars: String = ""
    var wordCount: Int = 6
    var separator: String = "-"
    var capitalize: Bool = true
}

struct KeePassHealthReport: Equatable, Sendable {
    let totalCount: Int
    let weakEntries: [KeePassEntry]
    let reusedGroups: [[KeePassEntry]]
    let expiredEntries: [KeePassEntry]
    let noTotpCount: Int
    let pwnedCounts: [String: Int] // entry.uuid -> breach count
}

enum KeePassSidebarFilter: Hashable, Sendable {
    case all
    case group(String)
    case withTotp
    case passkeys
    case expired
    case weak
    case recycleBin
}

enum KeePassWorkspaceTab: String, CaseIterable, Identifiable, Sendable {
    case vault = "Coffre"
    case generator = "Générateur"
    case health = "Audit"
    case extensions = "Extensions & Outils"

    var id: String { rawValue }
}

struct KeePassEntryDraft: Equatable, Sendable {
    var uuid: String? = nil // nil when creating new entry
    var groupUuid: String
    var title: String = ""
    var username: String = ""
    var password: String = ""
    var url: String = ""
    var notes: String = ""
    var tagsText: String = ""
    var otpUri: String = ""
    var expires: Bool = false
    var expiryDate: Date = Calendar.current.date(byAdding: .year, value: 1, to: Date()) ?? Date()
    var autotypeEnabled: Bool = true
    var autotypeSequence: String = ""
    var customProperties: [KeePassCustomField] = []
    var attachments: [KeePassAttachment] = []
    var history: [KeePassHistoryItem] = []

    init(groupUuid: String, defaultUsername: String = "") {
        self.groupUuid = groupUuid
        self.username = defaultUsername
    }

    init(from entry: KeePassEntry) {
        self.uuid = entry.uuid
        self.groupUuid = entry.groupUuid
        self.title = entry.title
        self.username = entry.username
        self.password = entry.password
        self.url = entry.url
        self.notes = entry.notes
        self.tagsText = entry.tags.joined(separator: ", ")
        self.otpUri = entry.otpUri ?? ""
        self.expires = entry.expires
        if let expStr = entry.expiryTime,
           let parsed = ISO8601DateFormatter().date(from: expStr) {
            self.expiryDate = parsed
        } else {
            self.expiryDate = Calendar.current.date(byAdding: .year, value: 1, to: Date()) ?? Date()
        }
        self.autotypeEnabled = entry.autotypeEnabled
        self.autotypeSequence = entry.autotypeSequence ?? ""
        self.customProperties = entry.customProperties
        self.attachments = entry.attachments
        self.history = entry.history
    }
}
