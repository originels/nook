import Foundation

// MARK: - AgentPlan
// The list of steps an AI keeps while it works, read from the tool it keeps it with:
//   Claude Code   TodoWrite {todos: [{content, status, activeForm}]}, or
//                 TaskCreate {subject, activeForm} / TaskUpdate {taskId, status, subject}
//   the Claude app mcp__ccd_turn__update_plan {items: [{content, status}]} or {advance} or {done, start}
//   Codex         update_plan {plan: [{step, status}]}
//   Gemini CLI    write_todos {todos: [{description, status}]}
// A whole list replaces the one before; the others change it.

struct PlanStep: Identifiable, Equatable, Sendable {
    enum Status: Equatable, Sendable { case pending, running, done }
    var id: String
    var title: String
    var status: Status
}

enum AgentPlan {
    /// True when `tool` keeps a list of steps.
    static func isPlanTool(_ tool: String) -> Bool { kind(tool) != nil }

    private enum Kind { case todos, taskCreate, taskUpdate, appPlan, codexPlan }

    private static func kind(_ tool: String) -> Kind? {
        let name = tool.lowercased()
        if name.hasSuffix("__update_plan") { return .appPlan }
        switch name {
        case "todowrite", "todo_write", "write_todos": return .todos
        case "taskcreate": return .taskCreate
        case "taskupdate": return .taskUpdate
        case "update_plan": return .codexPlan
        default: return nil
        }
    }

    /// Changes `plan` as the tool call says. Returns false when the call says nothing about it.
    @discardableResult
    static func apply(tool: String, input: [String: Any], to plan: inout [PlanStep]) -> Bool {
        guard let kind = kind(tool) else { return false }
        switch kind {
        case .todos:
            guard let list = input["todos"] as? [[String: Any]] else { return false }
            plan = steps(list, title: ["content", "description", "title"])
        case .codexPlan:
            guard let list = input["plan"] as? [[String: Any]] else { return false }
            plan = steps(list, title: ["step", "content", "title"])
        case .appPlan:
            if let list = input["items"] as? [[String: Any]] {
                plan = steps(list, title: ["content", "step", "title"])
            } else if input["advance"] as? Bool == true {
                if let i = plan.firstIndex(where: { $0.status == .running }) { plan[i].status = .done }
                if let next = plan.firstIndex(where: { $0.status == .pending }) { plan[next].status = .running }
            } else {
                // Numbers count from 1.
                for n in numbers(input["done"]) where plan.indices.contains(n - 1) { plan[n - 1].status = .done }
                if let n = numbers(input["start"]).first, plan.indices.contains(n - 1) {
                    for i in plan.indices where plan[i].status == .running { plan[i].status = .done }
                    plan[n - 1].status = .running
                }
            }
        case .taskCreate:
            let title = text(input, ["subject", "content", "title", "description"])
            guard !title.isEmpty else { return false }
            // Claude Code numbers its tasks 1, 2, 3… in each session.
            let next = (plan.compactMap { Int($0.id) }.max() ?? 0) + 1
            plan.append(PlanStep(id: String(next), title: title, status: .pending))
        case .taskUpdate:
            let id = "\(input["taskId"] ?? input["task_id"] ?? input["id"] ?? "")"
            guard let i = plan.firstIndex(where: { $0.id == id }) else { return false }
            if let status = input["status"] as? String {
                if status == "deleted" { plan.remove(at: i); return true }
                plan[i].status = Self.status(status)
            }
            let title = text(input, ["subject"])
            if !title.isEmpty { plan[i].title = title }
        }
        return true
    }

    private static func steps(_ list: [[String: Any]], title keys: [String]) -> [PlanStep] {
        list.enumerated().compactMap { index, entry in
            let title = text(entry, keys)
            guard !title.isEmpty, (entry["status"] as? String) != "cancelled" else { return nil }
            return PlanStep(id: "\(entry["id"] ?? index + 1)", title: title, status: status(entry["status"] as? String ?? ""))
        }
    }

    private static func status(_ raw: String) -> PlanStep.Status {
        switch raw.lowercased() {
        case "in_progress", "in-progress", "inprogress", "running", "active": return .running
        case "completed", "complete", "done": return .done
        default: return .pending
        }
    }

    private static func text(_ entry: [String: Any], _ keys: [String]) -> String {
        for key in keys {
            if let value = entry[key] as? String {
                let line = value.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
                let clean = line.trimmingCharacters(in: .whitespaces)
                if !clean.isEmpty { return clean }
            }
        }
        return ""
    }

    private static func numbers(_ value: Any?) -> [Int] {
        if let list = value as? [Any] { return list.compactMap { ($0 as? Int) ?? ($0 as? NSNumber)?.intValue } }
        if let one = value as? Int { return [one] }
        if let one = value as? NSNumber { return [one.intValue] }
        return []
    }
}
