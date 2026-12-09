import Foundation
import SwiftUI

class IntegrationsPoller {
    static let shared = IntegrationsPoller()
    
    private var timer: Timer?
    private var lastGithubEventId: String?
    private var githubUsername: String?
    
    func start() {
        fetchGithubUser { [weak self] success in
            self?.poll()
            
            DispatchQueue.main.async {
                self?.timer?.invalidate()
                self?.timer = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { _ in
                    self?.poll()
                }
            }
        }
    }
    
    private func poll() {
        pollGithub()
        // Here we would call pollStripe(), pollVercel(), etc.
    }
    
    // MARK: - GitHub
    
    private func fetchGithubUser(completion: @escaping (Bool) -> Void) {
        guard let token = KeychainStore.shared.get("github-api-key"), !token.isEmpty else {
            completion(false)
            return
        }
        
        var request = URLRequest(url: URL(string: "https://api.github.com/user")!)
        request.setValue("Bearer \\(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github.v3+json", forHTTPHeaderField: "Accept")
        
        URLSession.shared.dataTask(with: request) { data, _, _ in
            guard let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let login = json["login"] as? String else {
                completion(false)
                return
            }
            self.githubUsername = login
            completion(true)
        }.resume()
    }
    
    private func pollGithub() {
        guard let token = KeychainStore.shared.get("github-api-key"), !token.isEmpty,
              let user = githubUsername else { return }
        
        var request = URLRequest(url: URL(string: "https://api.github.com/users/\\(user)/received_events")!)
        request.setValue("Bearer \\(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github.v3+json", forHTTPHeaderField: "Accept")
        
        URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            guard let data = data,
                  let events = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
                  let firstEvent = events.first,
                  let eventId = firstEvent["id"] as? String else { return }
            
            DispatchQueue.main.async {
                if self?.lastGithubEventId == nil {
                    self?.lastGithubEventId = eventId
                    return
                }
                
                if let lastId = self?.lastGithubEventId, eventId != lastId {
                    self?.lastGithubEventId = eventId
                    self?.triggerNotchEvent(
                        message: self?.parseGithubEvent(firstEvent) ?? "Nouvel événement GitHub",
                        icon: "apple.terminal.fill",
                        color: "#FFFFFF"
                    )
                }
            }
        }.resume()
    }
    
    private func parseGithubEvent(_ event: [String: Any]) -> String {
        guard let type = event["type"] as? String,
              let actor = event["actor"] as? [String: Any],
              let actorName = actor["login"] as? String,
              let repo = event["repo"] as? [String: Any],
              let repoName = repo["name"] as? String else { return "Nouvel événement GitHub" }
        
        switch type {
        case "PushEvent":
            if let payload = event["payload"] as? [String: Any],
               let commits = payload["commits"] as? [[String: Any]],
               let firstCommit = commits.first?["message"] as? String {
                return "\\(actorName) a push sur \\(repoName)\\n\\\"\\(firstCommit)\\\""
            } else {
                return "\\(actorName) a push sur \\(repoName)"
            }
        case "IssuesEvent":
            let action = (event["payload"] as? [String: Any])?["action"] as? String ?? "modifié"
            return "\\(actorName) a \\(action) une issue sur \\(repoName)"
        case "PullRequestEvent":
            let action = (event["payload"] as? [String: Any])?["action"] as? String ?? "modifié"
            return "\\(actorName) a \\(action) une PR sur \\(repoName)"
        default:
            return "Nouvel événement (\\(type)) par \\(actorName) sur \\(repoName)"
        }
    }
    
    // MARK: - Global Notch Trigger
    
    private func triggerNotchEvent(message: String, icon: String, color: String) {
        DispatchQueue.main.async {
            ActivityFeedManager.shared.record(
                source: .github,
                title: "GitHub",
                message: message,
                icon: icon,
                colorHex: color
            )
            let state = AppState.shared
            guard !state.isPinned, state.mode != .expanded else { return }
            state.integrationEventMessage = message
            state.integrationEventIcon = icon
            state.integrationEventColor = color
            state.view = .integrationEvent
            
            NotificationCenter.default.post(name: .hookReveal, object: nil)
            
            DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) {
                if AppState.shared.view == .integrationEvent && !AppState.shared.isPinned {
                    NotificationCenter.default.post(name: .islandCollapse, object: nil)
                }
            }
        }
    }
}
