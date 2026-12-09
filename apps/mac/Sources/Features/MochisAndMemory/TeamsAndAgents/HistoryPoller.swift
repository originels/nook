import Foundation
import SwiftUI

struct AIConversation: Identifiable {
    let id: String
    let name: String
    let date: Date
    let aiName: String
    let path: String
}

final class HistoryPoller: ObservableObject {
    static let shared = HistoryPoller()
    @Published var conversations: [AIConversation] = []
    
    private init() {
        loadHistory()
    }
    
    func loadHistory() {
        var results: [AIConversation] = []
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        
        // 1. Antigravity
        let agBrain = home.appendingPathComponent(".gemini/antigravity/brain")
        if let dirs = try? fm.contentsOfDirectory(at: agBrain, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles) {
            for dir in dirs {
                let attrs = try? fm.attributesOfItem(atPath: dir.path)
                let date = attrs?[.creationDate] as? Date ?? Date()
                let transcriptPath = dir.appendingPathComponent(".system_generated/logs/transcript.jsonl").path
                if fm.fileExists(atPath: transcriptPath) {
                    let id = dir.lastPathComponent
                    let name = String(id.prefix(8))
                    results.append(AIConversation(id: "ag-\(id)", name: "Antigravity Session \(name)", date: date, aiName: "Antigravity", path: transcriptPath))
                }
            }
        }
        
        // 2. Claude Code
        let ccSessions = home.appendingPathComponent(".claude/sessions")
        if let dirs = try? fm.contentsOfDirectory(at: ccSessions, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles) {
            for dir in dirs {
                let attrs = try? fm.attributesOfItem(atPath: dir.path)
                let date = attrs?[.creationDate] as? Date ?? Date()
                let id = dir.lastPathComponent
                results.append(AIConversation(id: "cc-\(id)", name: "Claude Session \(String(id.prefix(8)))", date: date, aiName: "Claude", path: dir.path))
            }
        }
        
        DispatchQueue.main.async {
            self.conversations = results.sorted(by: { $0.date > $1.date })
        }
    }
}
