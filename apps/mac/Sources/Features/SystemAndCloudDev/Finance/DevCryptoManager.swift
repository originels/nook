import AppKit
import Foundation

// MARK: - Models

struct GitHubRepoItem: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let url: String
    let isPrivate: Bool
}

struct DockerContainerItem: Identifiable, Equatable {
    let id: String
    let name: String
    let status: String
    let image: String
    var isRunning: Bool { status.lowercased().hasPrefix("up") }
}

struct SSHHostItem: Identifiable, Equatable {
    var id: String { alias }
    let alias: String
    let hostName: String?
    let user: String?
}

enum CryptoChain: String, CaseIterable, Codable, Identifiable {
    case eth = "ETH"
    case sol = "SOL"
    case btc = "BTC"
    var id: String { rawValue }
}

struct CryptoWalletItem: Identifiable, Codable, Equatable {
    let id: UUID
    var label: String
    var chain: CryptoChain
    var address: String
    var balanceText: String = "—"

    init(id: UUID = UUID(), label: String, chain: CryptoChain, address: String, balanceText: String = "—") {
        self.id = id
        self.label = label
        self.chain = chain
        self.address = address
        self.balanceText = balanceText
    }
}

// MARK: - DevCryptoManager

@MainActor
final class DevCryptoManager: ObservableObject {
    static let shared = DevCryptoManager()

    // GitHub
    @Published private(set) var ghUsername: String? = nil
    @Published private(set) var ghRepos: [GitHubRepoItem] = []

    // Docker / Colima
    @Published private(set) var dockerRunning: Bool = false
    @Published private(set) var containers: [DockerContainerItem] = []
    @Published private(set) var isBusyDocker: Bool = false

    // SSH
    @Published private(set) var sshHosts: [SSHHostItem] = []

    // Crypto Wallets
    @Published var wallets: [CryptoWalletItem] = []
    private let walletsKey = "mark.cryptoWallets.v1"

    private init() {
        loadWallets()
        loadSSHConfig()
    }

    func refreshAll() {
        refreshGitHub()
        refreshDocker()
        loadSSHConfig()
        refreshWallets()
    }

    // MARK: - GitHub (`gh`)

    func refreshGitHub() {
        guard let gh = CloudCLIManager.findExecutable(["gh"])?.path else { return }
        Task.detached(priority: .utility) {
            let userOut = Self.runSync(gh, ["api", "user", "--jq", ".login"])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let repoOut = Self.runSync(gh, ["repo", "list", "--limit", "8", "--json", "name,url,isPrivate"])
            var parsed: [GitHubRepoItem] = []
            if let data = repoOut.data(using: .utf8),
               let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                parsed = arr.compactMap { item in
                    guard let name = item["name"] as? String,
                          let url = item["url"] as? String else { return nil }
                    let priv = (item["isPrivate"] as? Bool) ?? false
                    return GitHubRepoItem(name: name, url: url, isPrivate: priv)
                }
            }
            await MainActor.run {
                if !userOut.isEmpty { self.ghUsername = userOut }
                self.ghRepos = parsed
            }
        }
    }

    // MARK: - Docker / Colima

    func refreshDocker() {
        guard let docker = CloudCLIManager.findExecutable(["docker"])?.path else { return }
        Task.detached(priority: .utility) {
            let out = Self.runSync(docker, ["ps", "-a", "--format", "{{.ID}}|{{.Names}}|{{.Status}}|{{.Image}}"])
            let running = !out.contains("Cannot connect to the Docker daemon") && !out.contains("error during connect")
            var items: [DockerContainerItem] = []
            if running {
                for line in out.components(separatedBy: .newlines) where !line.isEmpty {
                    let parts = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                    if parts.count >= 4 {
                        items.append(DockerContainerItem(id: parts[0], name: parts[1], status: parts[2], image: parts[3]))
                    }
                }
            }
            await MainActor.run {
                self.dockerRunning = running
                self.containers = items
            }
        }
    }

    func toggleColima() {
        guard let colima = CloudCLIManager.findExecutable(["colima"])?.path else { return }
        isBusyDocker = true
        let action = dockerRunning ? "stop" : "start"
        Task.detached(priority: .userInitiated) {
            _ = Self.runSync(colima, [action])
            await MainActor.run {
                self.isBusyDocker = false
                self.refreshDocker()
            }
        }
    }

    func toggleContainer(_ container: DockerContainerItem) {
        guard let docker = CloudCLIManager.findExecutable(["docker"])?.path else { return }
        let cmd = container.isRunning ? "stop" : "start"
        Task.detached(priority: .userInitiated) {
            _ = Self.runSync(docker, [cmd, container.id])
            await MainActor.run {
                self.refreshDocker()
            }
        }
    }

    // MARK: - SSH Config

    func loadSSHConfig() {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/config")
        guard let content = try? String(contentsOf: url, encoding: .utf8) else {
            sshHosts = []
            return
        }
        var hosts: [SSHHostItem] = []
        var curAlias: String? = nil
        var curHostName: String? = nil
        var curUser: String? = nil

        func flush() {
            if let a = curAlias, !a.contains("*") {
                hosts.append(SSHHostItem(alias: a, hostName: curHostName, user: curUser))
            }
        }

        for raw in content.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard parts.count == 2 else { continue }
            let key = parts[0].lowercased()
            let val = parts[1].trimmingCharacters(in: .whitespaces)
            if key == "host" {
                flush()
                curAlias = val
                curHostName = nil
                curUser = nil
            } else if key == "hostname" {
                curHostName = val
            } else if key == "user" {
                curUser = val
            }
        }
        flush()
        sshHosts = hosts
    }

    func openSSHInTerminal(_ host: SSHHostItem) {
        let script = "tell application \"Terminal\" to do script \"ssh \(host.alias)\""
        if let ascr = NSAppleScript(source: script) {
            var err: NSDictionary?
            ascr.executeAndReturnError(&err)
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"))
    }

    // MARK: - Crypto Wallets (Watch-only)

    func addWallet(label: String, chain: CryptoChain, address: String) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        wallets.append(CryptoWalletItem(label: cleanLabel.isEmpty ? chain.rawValue : cleanLabel, chain: chain, address: trimmed))
        saveWallets()
        refreshWallets()
    }

    func removeWallet(_ wallet: CryptoWalletItem) {
        wallets.removeAll { $0.id == wallet.id }
        saveWallets()
    }

    func refreshWallets() {
        for wallet in wallets {
            Task.detached(priority: .utility) {
                let bal = await Self.fetchBalance(chain: wallet.chain, address: wallet.address)
                await MainActor.run {
                    if let idx = self.wallets.firstIndex(where: { $0.id == wallet.id }) {
                        self.wallets[idx].balanceText = bal
                    }
                }
            }
        }
    }

    nonisolated private static func fetchBalance(chain: CryptoChain, address: String) async -> String {
        switch chain {
        case .eth:
            guard let url = URL(string: "https://cloudflare-eth.com") else { return "—" }
            var req = URLRequest(url: url, timeoutInterval: 8)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = ["jsonrpc": "2.0", "method": "eth_getBalance", "params": [address, "latest"], "id": 1]
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            guard let (data, _) = try? await URLSession.shared.data(for: req),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let hex = json["result"] as? String else { return "—" }
            let clean = hex.hasPrefix("0x") ? String(hex.dropFirst(2)) : hex
            if let wei = UInt64(clean, radix: 16) {
                let eth = Double(wei) / 1e18
                return String(format: "%.4f ETH", eth)
            }
            return "—"

        case .sol:
            guard let url = URL(string: "https://api.mainnet-beta.solana.com") else { return "—" }
            var req = URLRequest(url: url, timeoutInterval: 8)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "getBalance", "params": [address]]
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            guard let (data, _) = try? await URLSession.shared.data(for: req),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let res = json["result"] as? [String: Any],
                  let lamports = res["value"] as? Double else { return "—" }
            return String(format: "%.4f SOL", lamports / 1e9)

        case .btc:
            guard let url = URL(string: "https://blockstream.info/api/address/\(address)") else { return "—" }
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let stats = json["chain_stats"] as? [String: Any],
                  let funded = stats["funded_txo_sum"] as? Double,
                  let spent = stats["spent_txo_sum"] as? Double else { return "—" }
            return String(format: "%.6f BTC", (funded - spent) / 1e8)
        }
    }

    private func loadWallets() {
        guard let data = UserDefaults.standard.data(forKey: walletsKey),
              let decoded = try? JSONDecoder().decode([CryptoWalletItem].self, from: data) else { return }
        wallets = decoded
    }

    private func saveWallets() {
        if let data = try? JSONEncoder().encode(wallets) {
            UserDefaults.standard.set(data, forKey: walletsKey)
        }
    }

    nonisolated private static func runSync(_ path: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.environment = CloudCLIManager.defaultEnv()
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
