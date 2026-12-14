import AppKit
import SwiftUI

struct NotesView: View {
    @ObservedObject private var manager = NotesManager.shared
    @State private var searchText: String = ""
    @State private var isPreviewMode: Bool = false
    @State private var copiedFeedback: Bool = false

    private var filteredNotes: [NoteItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return manager.notes }
        return manager.notes.filter {
            $0.title.lowercased().contains(q) || $0.content.lowercased().contains(q)
        }
    }

    private var activeNote: NoteItem? {
        manager.selectedNote
    }

    var body: some View {
        GeometryReader { geo in
            let compactLayout = geo.size.width < 470

            if compactLayout {
                VStack(spacing: 8) {
                    compactHeader
                    editorPane(compact: true)
                }
            } else {
                HStack(spacing: 10) {
                    sidebarPane
                        .frame(width: 175)
                    editorPane(compact: false)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Sidebar (wide layout)

    private var sidebarPane: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                TextField("Notes…", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)

                Button(action: { manager.createNote() }) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 24, height: 22)
                        .background(Color.white.opacity(0.12))
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)
                .help(tr("Nouvelle note"))
            }

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(filteredNotes) { note in
                        let selected = activeNote?.id == note.id
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color(hex: note.colorHex))
                                .frame(width: 7, height: 7)

                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 4) {
                                    if note.isPinned {
                                        Image(systemName: "pin.fill")
                                            .font(.system(size: 8))
                                            .foregroundColor(Color(hex: "#F59E0B"))
                                    }
                                    Text(note.title.isEmpty ? tr("Sans titre") : note.title)
                                        .font(.system(size: 11, weight: .semibold))
                                        .lineLimit(1)
                                }
                                Text(note.previewLine)
                                    .font(.system(size: 9.5))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(selected ? Color.white.opacity(0.14) : Color.white.opacity(0.04))
                        .cornerRadius(7)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            manager.selectedNoteId = note.id
                        }
                        .contextMenu {
                            Button(note.isPinned ? tr("Désépingler") : tr("Épingler")) {
                                manager.togglePin(id: note.id)
                            }
                            Button(tr("Supprimer"), role: .destructive) {
                                manager.deleteNote(id: note.id)
                            }
                        }
                    }
                }
            }
        }
        .padding(8)
        .background(Color.white.opacity(0.03))
        .cornerRadius(12)
    }

    // MARK: - Compact header (split / narrow floating window)

    private var compactHeader: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(manager.notes) { note in
                    Button {
                        manager.selectedNoteId = note.id
                    } label: {
                        HStack {
                            Text(note.isPinned ? "📌 \(note.title)" : note.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    if let note = activeNote {
                        Circle()
                            .fill(Color(hex: note.colorHex))
                            .frame(width: 7, height: 7)
                    }
                    Text(activeNote?.title ?? "Notes")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.08))
                .cornerRadius(6)
            }
            .menuStyle(.borderlessButton)

            Spacer()

            Button(action: { manager.createNote() }) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(Color.white.opacity(0.1))
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help(tr("Nouvelle note"))
        }
    }

    // MARK: - Editor pane

    @ViewBuilder
    private func editorPane(compact: Bool) -> some View {
        if let note = activeNote {
            VStack(spacing: 6) {
                // The title on its own line when the tools leave it no room.
                (compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))) {
                    TextField(
                        "Titre…",
                        text: Binding(
                            get: { note.title },
                            set: { manager.updateTitle($0, for: note.id) }
                        )
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .bold))

                    HStack(spacing: compact ? 9 : 6) {
                    if !compact { Spacer() }

                    // Color tag dots
                    HStack(spacing: 4) {
                        ForEach(NotesManager.palette, id: \.self) { hex in
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 9, height: 9)
                                .overlay(
                                    Circle()
                                        .stroke(Color.white, lineWidth: note.colorHex == hex ? 1.5 : 0)
                                )
                                .onTapGesture {
                                    manager.setColor(hex, for: note.id)
                                }
                        }
                    }

                    if compact { Spacer(minLength: 0) }

                    Button(action: {
                        let sep = note.content.isEmpty || note.content.hasSuffix("\n") ? "" : "\n"
                        manager.updateContent(note.content + "\(sep)- [ ] ", for: note.id)
                    }) {
                        Image(systemName: "checklist")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(tr("Ajouter une case à cocher"))

                    Button(action: { isPreviewMode.toggle() }) {
                        Image(systemName: isPreviewMode ? "pencil" : "eye")
                            .font(.system(size: 11))
                            .foregroundColor(isPreviewMode ? Color.accentColor : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help(isPreviewMode ? tr("Mode édition") : tr("Aperçu & checklists interactives"))

                    Button(action: { manager.togglePin(id: note.id) }) {
                        Image(systemName: note.isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 11))
                            .foregroundColor(note.isPinned ? Color(hex: "#F59E0B") : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help(tr("Épingler cette note"))

                    Button(action: {
                        ClipboardManager.shared.copyToPasteboard(note.content)
                        copiedFeedback = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                            copiedFeedback = false
                        }
                    }) {
                        Image(systemName: copiedFeedback ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11))
                            .foregroundColor(copiedFeedback ? .green : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help(tr("Copier le contenu"))

                    Button(action: {
                        FloatingWindowManager.shared.openPopout(for: .notes)
                    }) {
                        Image(systemName: "macwindow.badge.plus")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(tr("Détacher en Post-it flottant"))

                    Button(action: { manager.deleteNote(id: note.id) }) {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(tr("Supprimer la note"))
                    }
                }

                Divider().opacity(0.2)

                if isPreviewMode {
                    interactiveChecklistPreview(note: note)
                } else {
                    TextEditor(
                        text: Binding(
                            get: { note.content },
                            set: { manager.updateContent($0, for: note.id) }
                        )
                    )
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .background(Color.clear)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(10)
            .background(Color.white.opacity(0.03))
            .cornerRadius(12)
        }
    }

    private func interactiveChecklistPreview(note: NoteItem) -> some View {
        let lines = note.content.components(separatedBy: "\n")
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 5) {
                ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                    if line.contains("- [ ] ") || line.lowercased().contains("- [x] ") {
                        let checked = line.lowercased().contains("- [x] ")
                        let cleanText = line
                            .replacingOccurrences(of: "- [ ] ", with: "")
                            .replacingOccurrences(of: "- [x] ", with: "", options: .caseInsensitive)
                        Button(action: {
                            manager.toggleChecklistLine(in: note.id, lineIndex: idx)
                        }) {
                            HStack(alignment: .top, spacing: 7) {
                                Image(systemName: checked ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 12))
                                    .foregroundColor(checked ? Color(hex: "#22C55E") : .secondary)
                                Text(cleanText)
                                    .font(.system(size: 12))
                                    .strikethrough(checked)
                                    .foregroundColor(checked ? .secondary : .primary)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        .buttonStyle(.plain)
                    } else if line.hasPrefix("# ") {
                        Text(String(line.dropFirst(2)))
                            .font(.system(size: 14, weight: .bold))
                    } else if line.hasPrefix("## ") {
                        Text(String(line.dropFirst(3)))
                            .font(.system(size: 12.5, weight: .semibold))
                    } else if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text(line)
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.9))
                    } else {
                        Spacer().frame(height: 4)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
