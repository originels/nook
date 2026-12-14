import AppKit
import SwiftUI

#if !APPSTORE

/// Unified Presse-papier + Bloc-notes aligned with dark-OLED monochrome density.
struct HubClipboardAndNotesPage: View {
    enum Tab: String, CaseIterable, HubTabItem {
        case clipboard = "Presse-papier"
        case notes     = "Bloc-notes"

        var id: String { rawValue }
        var label: String { tr(rawValue) }
        var symbol: String {
            switch self {
            case .clipboard: return "doc.on.clipboard"
            case .notes:     return "note.text"
            }
        }
    }

    @State var tab: Tab = .clipboard
    @ObservedObject private var clipManager = ClipboardManager.shared
    @ObservedObject private var notesManager = NotesManager.shared

    @State private var clipQuery = ""
    @State private var clipFilter: ClipboardFilter = .all
    @State private var aiWorkingIds: Set<UUID> = []
    @State private var aiResults: [UUID: String] = [:]

    @State private var noteQuery = ""

    var body: some View {
        HubPageScaffold(
            title: tab.label,
            subtitle: tr("Historique unifié du presse-papier et notes Markdown.")
        ) {
            if tab == .notes {
                Button {
                    _ = notesManager.createNote()
                } label: {
                    Label(tr("Nouvelle note"), systemImage: "plus")
                }
                .buttonStyle(HubButtonStyle(primary: true))
            } else if tab == .clipboard && !clipManager.isLocked {
                HStack(spacing: 8) {
                    Menu {
                        Toggle(tr("Protéger par Touch ID / Mac"), isOn: $clipManager.lockEnabled)
                        if clipManager.lockEnabled {
                            Divider()
                            Picker(tr("Verrouillage auto"), selection: Binding(
                                get: { clipManager.sharedAutoLockMinutes },
                                set: { clipManager.setAutoLockMinutes($0) }
                            )) {
                                Text("5 min").tag(5)
                                Text("15 min").tag(15)
                                Text("30 min").tag(30)
                                Text(tr("Jamais")).tag(0)
                            }
                        }
                    } label: {
                        Label(
                            clipManager.lockEnabled ? tr("Protégé · %1$@", clipManager.autoLockLabel) : tr("Non protégé"),
                            systemImage: clipManager.lockEnabled ? "lock.shield" : "lock.open"
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(Capsule().fill(HubTheme.field))
                    .foregroundColor(HubTheme.secondary)
                    .help(tr("Durée partagée avec Mots de passe"))

                    if clipManager.lockEnabled {
                        Button {
                            clipManager.lock()
                        } label: {
                            Label(tr("Verrouiller"), systemImage: "lock.fill")
                        }
                        .buttonStyle(HubButtonStyle())
                    }
                    if !clipManager.history.isEmpty {
                        Button {
                            clipManager.clear(includePinned: false)
                        } label: {
                            Label(tr("Vider"), systemImage: "trash")
                        }
                        .buttonStyle(HubButtonStyle())
                    }
                }
            }
        } content: {
            HubSegmentedTabs(tabs: Tab.allCases, selection: $tab)

            switch tab {
            case .clipboard: clipboardSection
            case .notes:     notesSection
            }
        }
        .onAppear {
            clipManager.refreshAuthAvailability()
            if tab == .clipboard && !clipManager.isLocked {
                clipManager.markActivity()
            }
        }
        .onChange(of: tab) { _, newTab in
            if newTab == .clipboard {
                clipManager.refreshAuthAvailability()
                clipManager.markActivity()
            }
        }
        .onChange(of: clipQuery) { _, _ in
            clipManager.markActivity()
        }
        .onChange(of: clipFilter) { _, _ in
            clipManager.markActivity()
        }
    }

    // MARK: - Unified Clipboard (replaces duplicate ClipKeeper page)

    private var filteredClips: [ClipboardItem] {
        let q = clipQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return clipManager.history.filter { item in
            switch clipFilter {
            case .all: break
            case .pinned: if !item.isPinned { return false }
            case .kind(let k): if item.kind != k { return false }
            }
            if !q.isEmpty {
                let hay = [item.displaySummary, item.text ?? "", item.sourceAppName ?? ""].joined(separator: " ").lowercased()
                return hay.contains(q)
            }
            return true
        }
    }

    @ViewBuilder
    private var clipboardSection: some View {
        if clipManager.isLocked {
            HubCard(padding: 34) {
                VStack(spacing: 16) {
                    ZStack {
                        Circle()
                            .fill(HubTheme.field)
                            .frame(width: 56, height: 56)
                        Circle()
                            .strokeBorder(HubTheme.line, lineWidth: 1)
                            .frame(width: 56, height: 56)
                        Image(systemName: clipManager.biometricAvailable ? "touchid" : "lock.fill")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundColor(HubTheme.text)
                    }

                    VStack(spacing: 5) {
                        Text(tr("Presse-papier verrouillé"))
                            .font(.system(size: 18, weight: .bold))
                            .foregroundColor(HubTheme.text)
                        Text(tr("Déverrouillez l’historique avec Touch ID ou le mot de passe du Mac."))
                            .font(.system(size: 13))
                            .foregroundColor(HubTheme.secondary)
                            .multilineTextAlignment(.center)
                    }

                    if !clipManager.history.isEmpty {
                        Text(tr("%1$@ élément%2$@ masqué%3$@", clipManager.history.count, clipManager.history.count > 1 ? "s" : "", clipManager.history.count > 1 ? "s" : ""))
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            .foregroundColor(HubTheme.muted)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(HubTheme.field))
                    }

                    if let err = clipManager.authError, !err.isEmpty {
                        Text(err)
                            .font(.system(size: 12))
                            .foregroundColor(HubTheme.red)
                            .multilineTextAlignment(.center)
                    }

                    Button {
                        clipManager.unlockWithSystemAuth()
                    } label: {
                        Label(
                            clipManager.isAuthenticating
                                ? tr("Vérification…")
                                : (clipManager.biometricAvailable
                                   ? tr("Déverrouiller avec Touch ID")
                                   : tr("Déverrouiller avec mot de passe")),
                            systemImage: clipManager.biometricAvailable ? "touchid" : "lock.open.fill"
                        )
                    }
                    .buttonStyle(HubButtonStyle(primary: true))
                    .disabled(clipManager.isAuthenticating)

                    Text(tr("Verrouillage automatique (Mots de passe) : %1$@", clipManager.autoLockLabel))
                        .font(.system(size: 11.5))
                        .foregroundColor(HubTheme.muted)
                }
                .frame(maxWidth: .infinity)
            }
        } else {
            HStack(spacing: 10) {
                HubField(placeholder: tr("Rechercher dans le presse-papier…"), text: $clipQuery)
                Picker(tr("Filtre"), selection: $clipFilter) {
                    Text(tr("Tout")).tag(ClipboardFilter.all)
                    Text(tr("Épinglés")).tag(ClipboardFilter.pinned)
                    Text("Texte").tag(ClipboardFilter.kind(.text))
                    Text(tr("Images")).tag(ClipboardFilter.kind(.image))
                    Text(tr("Liens")).tag(ClipboardFilter.kind(.link))
                    Text(tr("Fichiers")).tag(ClipboardFilter.kind(.file))
                }
                .labelsHidden()
                .frame(width: 140)
            }

            if filteredClips.isEmpty {
                HubCard {
                    HubEmptyState(text: tr("Aucun élément copié pour le moment. Tout ce que vous copiez (⌘C) apparaît ici automatiquement."))
                }
            } else {
                HubCard(padding: 0) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(filteredClips.prefix(60).enumerated()), id: \.element.id) { idx, item in
                            if idx > 0 { HubDivider() }
                            clipRow(item)
                        }
                    }
                }
            }
        }
    }

    private func clipRow(_ item: ClipboardItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 24, height: 24)
                    .overlay(
                        Image(systemName: item.kind.icon)
                            .font(.system(size: 10.5))
                            .foregroundColor(item.isPinned ? Color(hex: "#F5F6F8") : Color(hex: "#D1D5DB"))
                    )

                VStack(alignment: .leading, spacing: 2) {
                    if item.kind == .image, let img = clipManager.image(for: item) {
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 90)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    } else {
                        Text(item.text ?? item.displaySummary)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(HubTheme.text)
                            .lineLimit(2)
                            .textSelection(.enabled)
                    }

                    HStack(spacing: 6) {
                        Text(item.kind.label)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(HubTheme.secondary)
                        if let app = item.sourceAppName {
                            Text("· \(app)")
                                .font(.system(size: 10))
                                .foregroundColor(HubTheme.muted)
                        }
                        Text("· \(item.timestamp.formatted(date: .omitted, time: .shortened))")
                            .font(.system(size: 10))
                            .foregroundColor(HubTheme.muted)
                    }
                }

                Spacer()

                HStack(spacing: 4) {
                    if let txt = item.text, !txt.isEmpty, FlowCleanup.isAvailable {
                        Button(aiWorkingIds.contains(item.id) ? "…" : tr("Résumer IA")) {
                            runAI(item: item, text: txt, summarize: true)
                        }
                        .buttonStyle(HubButtonStyle())
                        .disabled(aiWorkingIds.contains(item.id))
                    }
                    HubIconButton(symbol: item.isPinned ? "pin.fill" : "pin", help: tr("Épingler")) {
                        clipManager.togglePin(id: item.id)
                    }
                    HubIconButton(symbol: "doc.on.doc", help: tr("Copier")) {
                        clipManager.copyToPasteboard(item)
                    }
                    HubIconButton(symbol: "trash", help: tr("Supprimer")) {
                        clipManager.remove(id: item.id)
                    }
                }
            }

            if let aiText = aiResults[item.id] {
                VStack(alignment: .leading, spacing: 6) {
                    Text(aiText)
                        .font(.system(size: 12))
                        .foregroundColor(HubTheme.text)
                        .textSelection(.enabled)
                    Button(tr("Copier le résumé")) {
                        clipManager.markActivity()
                        NSPasteboard.copyText(aiText)
                    }
                    .buttonStyle(HubButtonStyle())
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HubTheme.field))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    private func runAI(item: ClipboardItem, text: String, summarize: Bool) {
        guard !clipManager.isLocked, !aiWorkingIds.contains(item.id) else { return }
        clipManager.markActivity()
        aiWorkingIds.insert(item.id)
        let prompt = summarize
            ? "Résume ce texte copié en 1 à 3 phrases courtes dans sa langue d'origine, sans introduction :\n"
            : "Corrige orthographe et grammaire dans la langue d'origine sans rien ajouter :\n"
        Task {
            let out = await FlowCleanup.rework(text, system: prompt)
            await MainActor.run {
                aiWorkingIds.remove(item.id)
                if let out, !out.isEmpty { aiResults[item.id] = out }
            }
        }
    }

    // MARK: - Markdown Notes (clean Hub view)

    private var filteredNotes: [NoteItem] {
        let q = noteQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return notesManager.notes }
        return notesManager.notes.filter {
            $0.title.lowercased().contains(q) || $0.content.lowercased().contains(q)
        }
    }

    @ViewBuilder
    private var notesSection: some View {
        HStack(alignment: .top, spacing: 18) {
            HubCard(padding: 12) {
                HubField(placeholder: tr("Filtrer les notes…"), text: $noteQuery)
                ForEach(filteredNotes) { note in
                    let active = notesManager.selectedNote?.id == note.id
                    Button {
                        notesManager.selectedNoteId = note.id
                    } label: {
                        HStack(spacing: 8) {
                            Circle().fill(active ? Color(hex: "#F5F6F8") : Color.white.opacity(0.32)).frame(width: 6, height: 6)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(note.title.isEmpty ? tr("Sans titre") : note.title)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(HubTheme.text)
                                    .lineLimit(1)
                                Text(note.previewLine)
                                    .font(.system(size: 10.5))
                                    .foregroundColor(HubTheme.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(active ? Color.white.opacity(0.095) : Color.clear))
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(width: 240)

            HubCard(padding: 18) {
                if let active = notesManager.selectedNote {
                    HStack {
                        TextField(tr("Titre de la note"), text: Binding(
                            get: { active.title },
                            set: { notesManager.updateTitle($0, for: active.id) }
                        ))
                        .textFieldStyle(.plain)
                        .font(.system(size: 17, weight: .bold))
                        Spacer()
                        HubIconButton(symbol: active.isPinned ? "pin.fill" : "pin", help: tr("Épingler")) {
                            notesManager.togglePin(id: active.id)
                        }
                        HubIconButton(symbol: "doc.on.doc", help: tr("Copier le contenu")) {
                            NSPasteboard.copyText(active.content)
                        }
                        HubIconButton(symbol: "trash", help: tr("Supprimer la note")) {
                            notesManager.deleteNote(id: active.id)
                        }
                    }
                    HubDivider()
                    TextEditor(text: Binding(
                        get: { active.content },
                        set: { notesManager.updateContent($0, for: active.id) }
                    ))
                    .font(.system(size: 14))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 360)
                } else {
                    HubEmptyState(text: tr("Sélectionnez ou créez une note."))
                }
            }
        }
    }
}

#endif
