import Foundation
import SwiftUI

class SshStreamManager {
    static let shared = SshStreamManager()
    
    private var process: Process?
    private var outPipe: Pipe?
    
    init() {
        NotificationCenter.default.addObserver(self, selector: #selector(restart), name: Notification.Name("RestartSshStream"), object: nil)
    }
    
    func start() {
        restart()
    }
    
    @objc private func restart() {
        stop()
        
        let enabled = UserDefaults.standard.bool(forKey: "ssh-stream-enabled")
        guard enabled else { return }
        
        let host = UserDefaults.standard.string(forKey: "ssh-stream-host") ?? ""
        let command = UserDefaults.standard.string(forKey: "ssh-stream-command") ?? ""
        
        guard !host.isEmpty, !command.isEmpty else { return }
        
        process = Process()
        process?.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process?.arguments = [host, command]
        
        outPipe = Pipe()
        process?.standardOutput = outPipe
        
        outPipe?.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            
            if let str = String(data: data, encoding: .utf8) {
                let lines = str.components(separatedBy: .newlines).filter { !$0.isEmpty }
                for line in lines {
                    self?.handleNewLogLine(line)
                }
            }
        }
        
        do {
            try process?.run()
        } catch {
            print("Failed to start SSH stream: \\(error)")
        }
    }
    
    func stop() {
        outPipe?.fileHandleForReading.readabilityHandler = nil
        if let p = process, p.isRunning {
            p.terminate()
        }
        process = nil
        outPipe = nil
    }
    
    private func handleNewLogLine(_ line: String) {
        // Here we do some quick heuristic parsing to colorize/iconify the event
        let lower = line.lowercased()
        
        var icon = "terminal.fill"
        var color = "#FFFFFF"
        var title = "SSH Événement"
        
        if lower.contains("github") || lower.contains("push") || lower.contains("commit") {
            icon = "apple.terminal.fill"
            color = "#FFFFFF"
            title = "GitHub via SSH"
        } else if lower.contains("stripe") || lower.contains("payment") || lower.contains("charge") {
            icon = "creditcard.fill"
            color = "#6366F1" // Stripe purple/blue
            title = "Stripe via SSH"
        } else if lower.contains("vercel") || lower.contains("deploy") {
            icon = "triangle.fill"
            color = "#FFFFFF"
            title = "Vercel via SSH"
        } else if lower.contains("resend") || lower.contains("email") {
            icon = "envelope.fill"
            color = "#F43F5E"
            title = "Resend via SSH"
        } else if lower.contains("cloudflare") {
            icon = "cloud.fill"
            color = "#F59E0B"
            title = "Cloudflare via SSH"
        } else if lower.contains("accepted publickey") || lower.contains("session opened") {
            icon = "lock.open.fill"
            color = "#22C55E"
            title = "SSH Login"
        }
        
        // Record in persistent feed and show transient banner if not busy/pinned
        DispatchQueue.main.async {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            ActivityFeedManager.shared.record(
                source: .ssh,
                title: title,
                message: trimmed,
                icon: icon,
                colorHex: color
            )
            let state = AppState.shared
            guard !state.isPinned, state.mode != .expanded else { return }
            state.integrationEventMessage = trimmed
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
