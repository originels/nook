import Foundation
import Network
import Combine

struct ServerStatus: Identifiable, Hashable {
    let id = UUID()
    let host: String
    let hostname: String
    var isOnline: Bool? = nil
}

@MainActor
final class DashboardManager: ObservableObject {
    static let shared = DashboardManager()
    @Published var isVpnActive: Bool = false
    @Published var currentIp: String? = nil
    @Published var isFetchingIp: Bool = false
    
    @Published var servers: [ServerStatus] = []
    @Published var isPinging: Bool = false
    @Published var hasAuthorizedPing: Bool = false
    
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "NetworkMonitor")

    init() {
        startMonitoring()
        loadSshServers()
    }
    
    private func startMonitoring() {
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                self?.isVpnActive = path.usesInterfaceType(.other) || path.availableInterfaces.contains(where: { $0.name.lowercased().contains("utun") || $0.name.lowercased().contains("ipsec") || $0.name.lowercased().contains("wg") })
            }
        }
        monitor.start(queue: queue)
    }
    
    func fetchIp() {
        isFetchingIp = true
        guard let url = URL(string: "https://api.ipify.org") else { return }
        
        URLSession.shared.dataTask(with: url) { [weak self] data, response, error in
            DispatchQueue.main.async {
                self?.isFetchingIp = false
                if let data = data, let ip = String(data: data, encoding: .utf8) {
                    self?.currentIp = ip
                } else {
                    self?.currentIp = "Erreur"
                }
            }
        }.resume()
    }
    
    func loadSshServers() {
        let sshConfigPath = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/config").path
        guard FileManager.default.fileExists(atPath: sshConfigPath) else { return }
        
        do {
            let content = try String(contentsOfFile: sshConfigPath, encoding: .utf8)
            let lines = content.components(separatedBy: .newlines)
            
            var currentHost = ""
            var parsedServers: [ServerStatus] = []
            
            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.lowercased().hasPrefix("host ") && !trimmed.contains("*") {
                    currentHost = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                } else if trimmed.lowercased().hasPrefix("hostname ") && !currentHost.isEmpty {
                    let hostName = String(trimmed.dropFirst(9)).trimmingCharacters(in: .whitespaces)
                    parsedServers.append(ServerStatus(host: currentHost, hostname: hostName))
                    currentHost = ""
                }
            }
            
            DispatchQueue.main.async {
                self.servers = parsedServers
            }
        } catch {
            print("Could not read SSH config: \\(error)")
        }
    }
    
    func startPing() {
        hasAuthorizedPing = true
        isPinging = true
        
        let group = DispatchGroup()
        
        for i in 0..<servers.count {
            group.enter()
            let hostname = servers[i].hostname
            
            DispatchQueue.global(qos: .background).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/nc")
                process.arguments = ["-z", "-w", "1", hostname, "22"]
                
                do {
                    try process.run()
                    process.waitUntilExit()
                    let success = (process.terminationStatus == 0)
                    
                    DispatchQueue.main.async {
                        self.servers[i].isOnline = success
                        group.leave()
                    }
                } catch {
                    DispatchQueue.main.async {
                        self.servers[i].isOnline = false
                        group.leave()
                    }
                }
            }
        }
        
        group.notify(queue: .main) {
            self.isPinging = false
        }
    }
}
