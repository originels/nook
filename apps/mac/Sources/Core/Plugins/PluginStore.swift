#if !APPSTORE
import CryptoKit
import Foundation

// Plugins from GitHub, signed with Nook's update key.
//
// A release of github.com/originels/nook tagged "plugins-…" carries plugins.json, its signature
// plugins.json.sig (made with the private key that stays in the developer's Keychain, see
// scripts/update_key.swift and scripts/publish_plugins.sh), and a zip per plugin version that brings
// files. plugins.json gives each zip's SHA-256: the signature covers them all. An index without a
// valid signature, a zip that doesn't match, or a host other than GitHub, and nothing is installed.
//
// The code of every plugin is inside Nook; a plugin version brings its files (data, sounds,
// models…) and its number. A version that needs a newer Nook says so and waits for it.
// Files live in ~/Library/Application Support/Nook/Plugins/<id>/<version>/; the version before
// stays next to it, for « Revenir à la version d'avant ».
//
// Nook asks GitHub when it looks for its own updates (same switch, same pace). GitHub sees the
// Mac's IP address, as for any web page; nothing else goes with the request.

/// The signed list of plugin versions.
struct PluginIndex: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        let id: String
        let version: String
        /// The oldest Nook this version works with.
        let minNook: String?
        /// What changed, per language code ("fr", "en"…).
        let notes: [String: String]?
        /// The zip's file name in the release, when the version brings files.
        let archive: String?
        let sha256: String?
        let sizeKB: Int?
    }
    let format: Int
    let published: String
    let plugins: [Entry]

    func entry(_ id: String) -> Entry? { plugins.first { $0.id == id } }
}

@MainActor
final class PluginStore: ObservableObject {
    static let shared = PluginStore()

    enum Work: Equatable {
        case downloading(Double)
        case verifying
        case failed(String)
    }

    struct Installed: Codable, Equatable {
        var version: String
        var previous: String?
    }

    /// The last index whose signature checked out.
    @Published private(set) var index: PluginIndex?
    @Published private(set) var installed: [String: Installed] = [:]
    @Published private(set) var work: [String: Work] = [:]
    @Published private(set) var checking = false
    @Published private(set) var lastCheck: Date? = UserDefaults.standard.object(forKey: "nook.plugins.lastCheck") as? Date
    @Published private(set) var checkFailed = false

    /// Where the index's zips are, by file name (from the same release).
    private var assets: [String: URL] = [:]
    private var timer: Timer?

    private static let installedKey = "nook.plugins.versions.v1"
    static let tagPrefix = "plugins-"

    nonisolated static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Nook/Plugins", isDirectory: true)
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.installedKey),
           let value = try? JSONDecoder().decode([String: Installed].self, from: data) {
            installed = value
        }
        loadCachedIndex()
    }

    // MARK: Reading

    /// The version this Mac has: the one downloaded, else the one inside Nook.
    func version(_ id: String) -> String {
        installed[id]?.version ?? PluginCatalog.manifest(id)?.version ?? "1.0"
    }

    func previous(_ id: String) -> String? { installed[id]?.previous }

    /// A newer version in the index than the one here.
    func update(for id: String) -> PluginIndex.Entry? {
        guard let e = index?.entry(id), MacUpdate.isNewer(e.version, than: version(id)) else { return nil }
        return e
    }

    /// Whether this Nook is recent enough for that version.
    func fits(_ e: PluginIndex.Entry) -> Bool {
        guard let min = e.minNook else { return true }
        return !MacUpdate.isNewer(min, than: Self.nookVersion)
    }

    var updates: [PluginManifest] {
        PluginRegistry.shared.installedManifests.filter { update(for: $0.id) != nil }
    }

    func notes(_ e: PluginIndex.Entry) -> String? {
        guard let notes = e.notes else { return nil }
        return notes[LiveLanguage.shared.code] ?? notes["en"] ?? notes.values.first
    }

    /// The folder with the files of the version in use, when it brought some.
    func files(_ id: String) -> URL? {
        guard let v = installed[id]?.version else { return nil }
        let url = Self.folder.appendingPathComponent(id).appendingPathComponent(v)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static var nookVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    // MARK: Looking

    func start() {
        guard timer == nil else { return }
        Task { try? await Task.sleep(for: .seconds(20)); await checkIfDue() }
        let t = Timer(timeInterval: 3600, repeats: true) { _ in
            Task { @MainActor in await PluginStore.shared.checkIfDue() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func checkIfDue() async {
        // Same switch as Nook's own updates: off there, Nook only looks when asked.
        guard MacUpdater.automaticSetting, MacUpdate.shouldCheck(last: lastCheck, now: Date()) else { return }
        await check()
    }

    /// Asks GitHub for the newest plugin index and keeps it only if its signature is right.
    func check() async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        do {
            var req = URLRequest(url: MacUpdate.releasesURL)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: req)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let release = Self.newestPluginRelease(data) else { throw Failure(tr("Aucune liste de plugins sur GitHub.")) }
            let indexData = try await Self.fetch(release.index)
            let sigData = try await Self.fetch(release.signature)
            guard let signature = String(data: sigData, encoding: .utf8),
                  MacUpdate.isSigned(indexData, signature: signature) else {
                throw Failure(tr("La liste des plugins n’est pas signée : Nook l’ignore."))
            }
            let decoded = try JSONDecoder().decode(PluginIndex.self, from: indexData)
            index = decoded
            assets = release.assets
            try? Self.cache(index: indexData, signature: signature, assets: release.assets)
            checkFailed = false
        } catch {
            checkFailed = true
            appendAppLog("nb.log", "[Plugins] check failed: \(error)")
        }
        lastCheck = Date()
        UserDefaults.standard.set(lastCheck, forKey: "nook.plugins.lastCheck")
    }

    // MARK: Changing

    /// Brings the index's version of the plugin: downloads its files if it has some, checks them
    /// against the signed SHA-256, and keeps the version before for « Revenir ».
    func install(_ id: String) async {
        guard let e = index?.entry(id), work[id] == nil || isFailed(id) else { return }
        guard fits(e) else {
            work[id] = .failed(tr("Cette version demande Nook %1$@ ou plus récent.", e.minNook ?? ""))
            return
        }
        do {
            if let name = e.archive {
                guard let url = assets[name], let expected = e.sha256?.lowercased() else {
                    throw Failure(tr("Le fichier de ce plugin manque sur GitHub."))
                }
                work[id] = .downloading(0)
                let zip = try await download(url, id: id)
                work[id] = .verifying
                let target = Self.folder.appendingPathComponent(id).appendingPathComponent(e.version)
                try await Task.detached { try Self.unpack(zip, sha256: expected, to: target) }.value
            }
            let before = installed[id]?.version ?? PluginCatalog.manifest(id)?.version
            setInstalled(id, Installed(version: e.version, previous: before == e.version ? installed[id]?.previous : before))
            work[id] = nil
        } catch {
            work[id] = .failed((error as? Failure)?.message ?? tr("Le téléchargement a échoué."))
        }
    }

    /// Back to the version before, kept on this Mac.
    func revert(_ id: String) {
        guard let cur = installed[id], let prev = cur.previous else { return }
        let builtIn = PluginCatalog.manifest(id)?.version
        if prev == builtIn {
            installed[id] = nil
            save()
        } else {
            setInstalled(id, Installed(version: prev, previous: nil))
        }
        // The newer files go: a later update downloads them again.
        try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(id).appendingPathComponent(cur.version))
        work[id] = nil
    }

    /// The plugin is removed: its downloaded files go with it.
    func removeFiles(_ id: String) {
        try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(id))
        installed[id] = nil
        work[id] = nil
        save()
    }

    func isFailed(_ id: String) -> Bool { if case .failed = work[id] { return true } else { return false } }

    // MARK: Private

    private struct Failure: Error { let message: String; init(_ m: String) { message = m } }

    private func setInstalled(_ id: String, _ value: Installed) {
        installed[id] = value
        save()
        // Keep only the version in use and the one before.
        let dir = Self.folder.appendingPathComponent(id)
        let keep = Set([value.version, value.previous].compactMap { $0 })
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where !keep.contains(name) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(installed) { UserDefaults.standard.set(data, forKey: Self.installedKey) }
    }

    private func download(_ url: URL, id: String) async throws -> URL {
        guard MacUpdate.allowedHost(url.host) else { throw Failure(tr("Ce fichier ne vient pas de GitHub.")) }
        let (bytes, response) = try await URLSession.shared.bytes(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, MacUpdate.allowedHost(response.url?.host) else {
            throw Failure(tr("GitHub n’a pas donné le fichier."))
        }
        let total = max(1, response.expectedContentLength)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("nook-plugin-\(id)-\(UUID().uuidString).zip")
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        var buffer = Data(), count: Int64 = 0
        for try await byte in bytes {
            buffer.append(byte)
            if buffer.count >= 1 << 16 {
                try handle.write(contentsOf: buffer)
                count += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                work[id] = .downloading(min(1, Double(count) / Double(total)))
            }
        }
        try handle.write(contentsOf: buffer)
        return file
    }

    /// Checks the zip against the signed SHA-256, then unzips it with macOS's own ditto.
    nonisolated private static func unpack(_ zip: URL, sha256: String, to target: URL) throws {
        defer { try? FileManager.default.removeItem(at: zip) }
        let data = try Data(contentsOf: zip, options: .mappedIfSafe)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == sha256 else { throw Failure(tr("Le fichier ne correspond pas à la liste signée : refusé.")) }
        let fm = FileManager.default
        let temp = target.deletingLastPathComponent().appendingPathComponent(".unpacking-\(UUID().uuidString)")
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", zip.path, temp.path]
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            try? fm.removeItem(at: temp)
            throw Failure(tr("Le fichier du plugin est abîmé."))
        }
        try? fm.removeItem(at: target)
        try fm.moveItem(at: temp, to: target)
    }

    nonisolated private static func fetch(_ url: URL) async throws -> Data {
        guard MacUpdate.allowedHost(url.host) else { throw Failure(tr("Ce fichier ne vient pas de GitHub.")) }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, MacUpdate.allowedHost(response.url?.host) else {
            throw Failure(tr("GitHub n’a pas donné le fichier."))
        }
        return data
    }

    struct Release: Sendable {
        let index: URL
        let signature: URL
        let assets: [String: URL]
    }

    /// The newest release tagged "plugins-…" that carries plugins.json and its signature.
    nonisolated static func newestPluginRelease(_ data: Data) -> Release? {
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return nil }
        let found: [(String, Release)] = list.compactMap { r in
            guard r["draft"] as? Bool != true,
                  let tag = r["tag_name"] as? String, tag.hasPrefix(tagPrefix),
                  let raw = r["assets"] as? [[String: Any]] else { return nil }
            var assets: [String: URL] = [:]
            for a in raw {
                if let n = a["name"] as? String, let s = a["browser_download_url"] as? String, let u = URL(string: s) { assets[n] = u }
            }
            guard let index = assets["plugins.json"], let sig = assets["plugins.json.sig"] else { return nil }
            return (tag, Release(index: index, signature: sig, assets: assets))
        }
        // Tags are dated (plugins-2026-12-25): the greatest is the newest.
        return found.max { $0.0 < $1.0 }?.1
    }

    // The last good index stays on disk, checked again at each launch.
    nonisolated private static var cacheFile: URL { folder.appendingPathComponent("index.json") }

    private struct Cache: Codable { let index: Data; let signature: String; let assets: [String: URL] }

    nonisolated private static func cache(index: Data, signature: String, assets: [String: URL]) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(Cache(index: index, signature: signature, assets: assets)).write(to: cacheFile, options: .atomic)
    }

    private func loadCachedIndex() {
        guard let data = try? Data(contentsOf: Self.cacheFile),
              let c = try? JSONDecoder().decode(Cache.self, from: data),
              MacUpdate.isSigned(c.index, signature: c.signature),
              let decoded = try? JSONDecoder().decode(PluginIndex.self, from: c.index) else { return }
        index = decoded
        assets = c.assets.filter { MacUpdate.allowedHost($0.value.host) }
    }
}
#endif
