import Foundation

extension PillCatalog {
    /// Agent sessions (VS Code, Cursor, Codex…), as opposed to services and chat providers.
    static func isSession(_ id: String) -> Bool {
        switch definition(for: id)?.category {
        case .service, .ai: false
        default: true
        }
    }
}
