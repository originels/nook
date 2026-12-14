import AppKit
import Foundation
import SwiftUI

struct NoteItem: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var content: String
    var isPinned: Bool
    var colorHex: String
    let createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        title: String = tr("Nouvelle note"),
        content: String = "",
        isPinned: Bool = false,
        colorHex: String = "#F59E0B",
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.content = content
        self.isPinned = isPinned
        self.colorHex = colorHex
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var previewLine: String {
        let lines = content.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.first ?? tr("Note vide…")
    }
}

@MainActor
final class NotesManager: ObservableObject {
    static let shared = NotesManager()

    static let palette: [String] = [
        "#F59E0B", // Amber
        "#38BDF8", // Sky
        "#22C55E", // Emerald
        "#A78BFA", // Purple
        "#EC4899", // Pink
    ]

    @Published private(set) var notes: [NoteItem] = []
    @Published var selectedNoteId: UUID? = nil

    private var saveWork: DispatchWorkItem?

    private struct NoteMetadata: Codable {
        let id: UUID
        var title: String
        var isPinned: Bool
        var colorHex: String
        let createdAt: Date
        var updatedAt: Date
    }

    private var notesDir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Nook/notes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var indexURL: URL {
        notesDir.appendingPathComponent("index.json")
    }

    private func markdownURL(for id: UUID) -> URL {
        notesDir.appendingPathComponent("\(id.uuidString).md")
    }

    private init() {
        load()
        if notes.isEmpty {
            let starter = NoteItem(
                title: "Scratchpad",
                content: tr("- [ ] Tester le presse-papier (⌘⇧V)\n- [ ] Épingler ou détacher en Post-it\n"),
                isPinned: true,
                colorHex: "#F59E0B"
            )
            notes = [starter]
            selectedNoteId = starter.id
            persistAllImmediate()
        } else {
            selectedNoteId = notes.first?.id
        }
    }

    var selectedNote: NoteItem? {
        guard let selectedNoteId else { return notes.first }
        return notes.first(where: { $0.id == selectedNoteId }) ?? notes.first
    }

    @discardableResult
    func createNote(title: String = tr("Nouvelle note"), content: String = "", colorHex: String = "#F59E0B") -> NoteItem {
        let note = NoteItem(title: title, content: content, isPinned: false, colorHex: colorHex)
        notes.insert(note, at: 0)
        sortNotes()
        selectedNoteId = note.id
        persistMarkdown(for: note)
        persistIndex()
        return note
    }

    func updateTitle(_ title: String, for id: UUID) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[idx].title = title
        notes[idx].updatedAt = Date()
        sortNotes()
        schedulePersist(for: id)
    }

    func updateContent(_ content: String, for id: UUID) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[idx].content = content
        notes[idx].updatedAt = Date()
        if ["Nouvelle note", tr("Nouvelle note")].contains(notes[idx].title) || notes[idx].title.isEmpty {
            let candidate = content.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
            if let candidate {
                let clean = candidate.replacingOccurrences(of: "^#+\\s*", with: "", options: .regularExpression)
                if !clean.isEmpty {
                    notes[idx].title = String(clean.prefix(40))
                }
            }
        }
        sortNotes()
        schedulePersist(for: id)
    }

    func togglePin(id: UUID) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[idx].isPinned.toggle()
        sortNotes()
        persistIndex()
    }

    func setColor(_ colorHex: String, for id: UUID) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[idx].colorHex = colorHex
        persistIndex()
    }

    func deleteNote(id: UUID) {
        notes.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: markdownURL(for: id))
        if selectedNoteId == id {
            selectedNoteId = notes.first?.id
        }
        if notes.isEmpty {
            _ = createNote(title: "Scratchpad")
        } else {
            persistIndex()
        }
    }

    func appendSnippet(_ text: String, titleHint: String? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if let id = selectedNoteId ?? notes.first?.id,
           let idx = notes.firstIndex(where: { $0.id == id }) {
            let sep = notes[idx].content.isEmpty || notes[idx].content.hasSuffix("\n") ? "" : "\n"
            notes[idx].content += "\(sep)\(trimmed)\n"
            notes[idx].updatedAt = Date()
            let updated = notes[idx]
            sortNotes()
            persistMarkdown(for: updated)
            persistIndex()
        } else {
            _ = createNote(title: titleHint ?? tr("Extrait"), content: trimmed + "\n")
        }
    }

    func toggleChecklistLine(in noteId: UUID, lineIndex: Int) {
        guard let idx = notes.firstIndex(where: { $0.id == noteId }) else { return }
        var lines = notes[idx].content.components(separatedBy: "\n")
        guard lines.indices.contains(lineIndex) else { return }

        let line = lines[lineIndex]
        if let range = line.range(of: "- [ ] ") {
            lines[lineIndex] = line.replacingCharacters(in: range, with: "- [x] ")
        } else if let range = line.range(of: "- [x] ", options: .caseInsensitive) {
            lines[lineIndex] = line.replacingCharacters(in: range, with: "- [ ] ")
        } else {
            return
        }

        notes[idx].content = lines.joined(separator: "\n")
        notes[idx].updatedAt = Date()
        let updated = notes[idx]
        sortNotes()
        persistMarkdown(for: updated)
        persistIndex()
    }

    // MARK: - Persistence

    private func sortNotes() {
        notes.sort { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    private func schedulePersist(for id: UUID) {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self,
                      let note = self.notes.first(where: { $0.id == id }) else { return }
                self.persistMarkdown(for: note)
                self.persistIndex()
            }
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func persistAllImmediate() {
        for note in notes {
            persistMarkdown(for: note)
        }
        persistIndex()
    }

    private func persistMarkdown(for note: NoteItem) {
        let url = markdownURL(for: note.id)
        try? note.content.data(using: .utf8)?.write(to: url, options: .atomic)
    }

    private func persistIndex() {
        let meta = notes.map {
            NoteMetadata(
                id: $0.id,
                title: $0.title,
                isPinned: $0.isPinned,
                colorHex: $0.colorHex,
                createdAt: $0.createdAt,
                updatedAt: $0.updatedAt
            )
        }
        if let data = try? JSONEncoder().encode(meta) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let metaList = try? JSONDecoder().decode([NoteMetadata].self, from: data) else {
            return
        }

        notes = metaList.map { meta in
            let content = (try? String(contentsOf: markdownURL(for: meta.id), encoding: .utf8)) ?? ""
            return NoteItem(
                id: meta.id,
                title: meta.title,
                content: content,
                isPinned: meta.isPinned,
                colorHex: meta.colorHex,
                createdAt: meta.createdAt,
                updatedAt: meta.updatedAt
            )
        }
        sortNotes()
    }
}
