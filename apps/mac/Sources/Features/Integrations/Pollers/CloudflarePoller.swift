import Foundation

struct CloudflareDeployment: Identifiable, Sendable {
    let id: String
    let projectName: String
    let url: String
    let state: String
    let createdAt: Date
    let environment: String
    var isSuccess: Bool { state == "SUCCESS" }
}

final class CloudflarePoller: @unchecked Sendable {
    static let shared = CloudflarePoller()
    private var timer: DispatchSourceTimer?
    private var lastDeploymentId: String = ""

    private init() {}

    func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: .global(qos: .background))
        t.schedule(deadline: .now() + 3, repeating: 45)
        t.setEventHandler { [weak self] in self?.poll() }
        t.resume()
        timer = t
    }

    func refreshNow() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.poll()
        }
    }

    private func poll() {
        var tokens: [String] = []
        if let tokenStr = KeychainStore.shared.get("cloudflare-api-key") {
            let manual = tokenStr
                .split(separator: ",")
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            tokens.append(contentsOf: manual)
        }
        if let wranglerToken = CloudCLIManager.resolveWranglerTokenSync(),
           !tokens.contains(wranglerToken) {
            tokens.append(wranglerToken)
        }

        for token in tokens {
            fetchAccounts(token: token)
        }
    }

    private func fetchAccounts(token: String) {
        guard let url = URL(string: "https://api.cloudflare.com/client/v4/accounts") else { return }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        
        URLSession.shared.dataTask(with: req) { [weak self] data, response, _ in
            guard let self, let data = data else { return }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [[String: Any]] else { return }
            
            for account in result {
                if let accountId = account["id"] as? String {
                    self.fetchProjects(accountId: accountId, token: token)
                    self.fetchWorkers(accountId: accountId, token: token)
                }
            }
        }.resume()
    }

    private func fetchWorkers(accountId: String, token: String) {
        guard let url = URL(string: "https://api.cloudflare.com/client/v4/accounts/\(accountId)/workers/scripts") else { return }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        URLSession.shared.dataTask(with: req) { data, _, _ in
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [[String: Any]] else { return }

            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let workers: [CloudflareWorkerInfo] = result.compactMap { item in
                guard let name = item["id"] as? String else { return nil }
                let modStr = item["modified_on"] as? String ?? ""
                let modDate = iso.date(from: modStr) ?? ISO8601DateFormatter().date(from: modStr) ?? Date()
                return CloudflareWorkerInfo(name: name, modifiedOn: modDate)
            }
            Task { @MainActor in
                AppState.shared.cloudflareWorkers = workers
            }
        }.resume()
    }

    private func fetchProjects(accountId: String, token: String) {
        guard let url = URL(string: "https://api.cloudflare.com/client/v4/accounts/\(accountId)/pages/projects") else { return }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        
        URLSession.shared.dataTask(with: req) { [weak self] data, response, _ in
            guard let self, let data = data else { return }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [[String: Any]] else { return }
            
            var allDeps: [CloudflareDeployment] = []
            let group = DispatchGroup()
            
            for proj in result {
                if let projName = proj["name"] as? String {
                    group.enter()
                    self.fetchDeployments(accountId: accountId, projectName: projName, token: token) { deps in
                        allDeps.append(contentsOf: deps)
                        group.leave()
                    }
                }
            }
            
            group.notify(queue: .main) {
                let sorted = allDeps.sorted { $0.createdAt > $1.createdAt }
                Task { @MainActor in
                    self.handleDeployments(Array(sorted.prefix(5)))
                }
            }
        }.resume()
    }
    
    private func fetchDeployments(accountId: String, projectName: String, token: String, completion: @escaping ([CloudflareDeployment]) -> Void) {
        guard let url = URL(string: "https://api.cloudflare.com/client/v4/accounts/\(accountId)/pages/projects/\(projectName)/deployments") else { 
            completion([])
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        
        URLSession.shared.dataTask(with: req) { data, response, _ in
            guard let data = data else { completion([]); return }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [[String: Any]] else { completion([]); return }
            
            let deps = result.compactMap { d -> CloudflareDeployment? in
                guard let id = d["id"] as? String,
                      let env = d["environment"] as? String,
                      let urlStr = d["url"] as? String,
                      d["stages"] != nil,
                      let createdStr = d["created_on"] as? String else { return nil }
                
                let formatter = ISO8601DateFormatter()
                formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                let date = formatter.date(from: createdStr) ?? ISO8601DateFormatter().date(from: createdStr) ?? Date()
                
                // Determine state
                let state = (d["latest_stage"] as? [String: Any])?["status"] as? String ?? "UNKNOWN"
                // Translate state
                var finalState = state
                if state == "success" { finalState = "SUCCESS" }
                if state == "failure" { finalState = "ERROR" }
                
                return CloudflareDeployment(id: id, projectName: projectName, url: urlStr, state: finalState, createdAt: date, environment: env)
            }
            completion(deps)
        }.resume()
    }

    @MainActor
    private func handleDeployments(_ deployments: [CloudflareDeployment]) {
        let appState = AppState.shared
        appState.cloudflareDeployments = deployments
        guard let latest = deployments.first else { return }
        
        if latest.id != lastDeploymentId && !lastDeploymentId.isEmpty {
            lastDeploymentId = latest.id
            guard let idx = appState.tasks.firstIndex(where: { $0.id == "integration_cloudflare" }) else { return }
            let focused = appState.focusId == "integration_cloudflare"

            appState.tasks[idx].state = latest.isSuccess ? .finished : .error
            appState.tasks[idx].steps = [latest.projectName]

            if !focused {
                appState.tasks[idx].pillBadge = latest.isSuccess ? .finished : .error
            }
            NotificationCenter.default.post(name: .hookReveal, object: nil)
            
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
                guard let i = appState.tasks.firstIndex(where: { $0.id == "integration_cloudflare" }) else { return }
                guard appState.tasks[i].state == .finished || appState.tasks[i].state == .error else { return }
                appState.tasks[i].state = .idle
                appState.tasks[i].steps = []
                appState.tasks[i].pillBadge = nil
            }
        } else {
            lastDeploymentId = latest.id
        }
    }
}
