import AppKit
import SwiftUI

#if !APPSTORE

/// Unified Captures & Video Clips Hub Page (replaces separated Memory->Captures + ReplayClip notch box).
struct HubCapturesAndClipsPage: View {
    enum Tab: String, CaseIterable, HubTabItem {
        case clips    = "Clips Vidéo"
        case captures = "Captures d’écran"

        var id: String { rawValue }
        var label: String { rawValue }
        var symbol: String {
            switch self {
            case .clips:    return "film.fill"
            case .captures: return "camera.viewfinder"
            }
        }
    }

    @State var tab: Tab = .clips
    @ObservedObject private var replay = ReplayBufferManager.shared
    @ObservedObject private var history = CaptureHistory.shared
    @ObservedObject private var overlay = ScreenshotOverlayManager.shared
    private let durations = ReplayBufferManager.supportedDurations

    var body: some View {
        HubPageScaffold(
            title: "Captures & Vidéo",
            subtitle: "Enregistrement vidéo instantané en 1 clic, replay automatique et galerie de captures annotées."
        ) {
            HStack(spacing: 8) {
                Button {
                    replay.toggleDirectRecording()
                } label: {
                    Label(replay.isDirectRecording ? "Arrêter & Sauver" : "Enregistrer (1 clic)",
                          systemImage: replay.isDirectRecording ? "stop.fill" : "video.fill")
                }
                .buttonStyle(HubButtonStyle(primary: true))
                .disabled(replay.isSaving)

                Button {
                    ScreenshotOverlayManager.shared.startCapture()
                } label: {
                    Label("Capture & Annoter", systemImage: "camera.viewfinder")
                }
                .buttonStyle(HubButtonStyle())
            }
        } content: {
            HubSegmentedTabs(tabs: Tab.allCases, selection: $tab)

            switch tab {
            case .clips:    clipsSection
            case .captures: capturesSection
            }
        }
        .onAppear {
            replay.refreshSavedClips()
            history.reload()
        }
    }

    // MARK: - Video Clips Section

    @ViewBuilder
    private var clipsSection: some View {
        HubLabel("Capture vidéo & Replay instantané")
        HubCard {
            HubRow(
                title: replay.isDirectRecording ? "Enregistrement vidéo actif…" : "Enregistrement vidéo en 1 clic",
                detail: replay.statusMessage.isEmpty
                    ? "Cliquez sur Enregistrer en haut, puis sur Arrêter."
                    : replay.statusMessage
            ) {
                Button(replay.isDirectRecording ? "Stop" : "Démarrer") {
                    replay.toggleDirectRecording()
                }
                .buttonStyle(HubButtonStyle(primary: replay.isDirectRecording))
                .disabled(replay.isSaving)
            }

            HubDivider()

            HubRow(
                title: "Replay automatique en arrière-plan",
                detail: "Garde en continu les dernières secondes pour clipper un moment déjà passé"
            ) {
                HStack(spacing: 12) {
                    Toggle("", isOn: $replay.autoBufferEnabled)
                        .toggleStyle(.switch)
                        .labelsHidden()

                    Button(replay.isRecording ? "Sauver -\(ReplayBufferManager.formattedDuration(replay.bufferSeconds))" : "Activer Replay") {
                        if replay.isRecording { replay.saveClip() }
                        else { replay.startBuffer() }
                    }
                    .buttonStyle(HubButtonStyle())
                    .disabled(replay.isSaving)
                }
            }

            HubDivider()

            HubRow(
                title: "Durée par défaut du Clip (Encoche)",
                detail: "Temps sauvegardé quand vous cliquez sur « Clip » dans l’encoche (actuel : -\(ReplayBufferManager.formattedDuration(replay.bufferSeconds)))"
            ) {
                Picker("Durée par défaut", selection: $replay.bufferSeconds) {
                    ForEach(durations, id: \.self) { Text(ReplayBufferManager.formattedDuration($0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 310)
            }
        }

        HubLabel("Audio & Sons enregistrés")
        HubCard {
            HubRow(
                title: "Enregistrer les sons dans les Clips (Replay)",
                detail: "Capture l’audio système du Mac dans les fichiers Nook-Clip"
            ) {
                Toggle("", isOn: $replay.clipAudioEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            HubDivider()

            HubRow(
                title: "Enregistrer les sons dans les Enregistrements (Rec)",
                detail: "Capture l’audio système du Mac dans les fichiers Nook-Rec"
            ) {
                Toggle("", isOn: $replay.recordAudioEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
        }

        HubLabel("Dossiers d’enregistrement")
        HubCard {
            CaptureFolderRow(
                title: "Dossier des Clips (Nook-Clip)",
                path: replay.clipsDisplayPath,
                isCustom: replay.isCustomClipsFolder,
                onOpen: { replay.revealClipsFolder() },
                onChoose: { replay.chooseClipsFolder() },
                onReset: { replay.resetClipsFolder() }
            )

            HubDivider()

            CaptureFolderRow(
                title: "Dossier des Enregistrements (Rec)",
                path: replay.recordingsDisplayPath,
                isCustom: replay.isCustomRecordingsFolder,
                onOpen: { replay.revealRecordingsFolder() },
                onChoose: { replay.chooseRecordingsFolder() },
                onReset: { replay.resetRecordingsFolder() }
            )

            HubDivider()

            CaptureFolderRow(
                title: "Dossier des Captures d’écran (Screen)",
                path: history.displayFolderPath,
                isCustom: history.isCustomFolder,
                onOpen: { history.revealFolder() },
                onChoose: { history.chooseFolder() },
                onReset: { history.resetFolder() }
            )
        }

        HubLabel("Clips & Enregistrements sauvegardés (\(replay.savedClips.count))")
        if replay.savedClips.isEmpty {
            HubCard {
                HubEmptyState(
                    text: "Aucune vidéo enregistrée pour le moment. Cliquez sur « Enregistrer (1 clic) » en haut à droite pour tester tout de suite."
                )
            }
        } else {
            HubCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(replay.savedClips.enumerated()), id: \.element.id) { idx, clip in
                        if idx > 0 { HubDivider() }
                        HStack(spacing: 10) {
                            Image(systemName: clip.isDirectRecording ? "video.fill" : "film.fill")
                                .font(.system(size: 12))
                                .foregroundColor(Color(hex: "#D1D5DB"))
                                .frame(width: 24, height: 24)
                                .background(Color.white.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 5) {
                                    Text(clip.name)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(HubTheme.text)
                                    Text(clip.isDirectRecording ? "Rec" : "Clip")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundColor(Color(hex: "#D1D5DB"))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.white.opacity(0.08))
                                        .clipShape(Capsule())
                                }
                                Text("\(clip.date.formatted(date: .abbreviated, time: .shortened)) · \(ByteCountFormatter.string(fromByteCount: clip.sizeBytes, countStyle: .file)) · \(MarkFolderPicker.friendlyPath(for: clip.url.deletingLastPathComponent()))")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(HubTheme.secondary)
                            }
                            Spacer()
                            Button("Lire") { NSWorkspace.shared.open(clip.url) }
                                .buttonStyle(HubButtonStyle(primary: true))
                            Button("Finder") { NSWorkspace.shared.activateFileViewerSelecting([clip.url]) }
                                .buttonStyle(HubButtonStyle())
                            HubIconButton(symbol: "trash", help: "Supprimer") {
                                replay.deleteClip(clip)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    }
                }
            }
        }
    }

    // MARK: - Screenshots Gallery

    @ViewBuilder
    private var capturesSection: some View {
        HubLabel("Réglages & Dossier des captures (Screen)")
        HubCard {
            CaptureFolderRow(
                title: "Enregistrer les captures dans",
                path: history.displayFolderPath,
                isCustom: history.isCustomFolder,
                onOpen: { history.revealFolder() },
                onChoose: { history.chooseFolder() },
                onReset: { history.resetFolder() }
            )

            HubDivider()

            HubRow(
                title: "Compte à rebours avant capture (Screen)",
                detail: "Referme proprement l’encoche et laisse le temps de préparer votre écran."
            ) {
                Picker("Compte à rebours", selection: $overlay.countdownSeconds) {
                    ForEach(ScreenshotOverlayManager.supportedCountdowns, id: \.self) { sec in
                        Text(sec == 0 ? "Sans" : "\(sec)s").tag(sec)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
            }

            HubDivider()

            HubRow(
                title: "Mode par défaut (bouton Screen)",
                detail: "Modifiable aussi pendant le compte à rebours ou depuis la barre de capture."
            ) {
                Picker("Mode", selection: $overlay.defaultScope) {
                    ForEach(ScreenCaptureScope.allCases) { scope in
                        Text(scope.rawValue).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)
            }
        }

        HStack(spacing: 8) {
            HubLabel(history.isCustomFolder ? "Captures dans le dossier choisi" : "Historique des captures (30 jours)")
            Spacer()
            Button("Zone & Recadrer") { ScreenshotOverlayManager.shared.startCapture(scope: .zone) }
                .buttonStyle(HubButtonStyle())
            Button("Écran entier") { ScreenshotOverlayManager.shared.startCapture(scope: .currentScreen) }
                .buttonStyle(HubButtonStyle())
            Button("Tous les écrans") { ScreenshotOverlayManager.shared.startCapture(scope: .allScreens) }
                .buttonStyle(HubButtonStyle(primary: true))
        }

        if history.items.isEmpty {
            HubCard {
                HubEmptyState(
                    text: "Aucune capture dans ce dossier. Utilisez « Screen » dans l’encoche, « Capture & Recadrer » ou ⌘⇧S."
                )
            }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 14)], spacing: 14) {
                ForEach(history.items) { item in
                    HubCard(padding: 12) {
                        HubCaptureThumbnail(item: item)
                            .onTapGesture { NSWorkspace.shared.open(item.url) }
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.url.lastPathComponent)
                                    .font(.system(size: 12, weight: .semibold))
                                    .lineLimit(1)
                                Text(item.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.system(size: 11))
                                    .foregroundColor(HubTheme.secondary)
                            }
                            Spacer()
                            HubIconButton(symbol: "doc.on.doc", help: "Copier") { history.copy(item) }
                            HubIconButton(symbol: "folder", help: "Finder") { history.reveal(item) }
                            HubIconButton(symbol: "trash", help: "Supprimer") { history.delete(item) }
                        }
                    }
                }
            }
        }
    }
}

private struct HubCaptureThumbnail: View {
    let item: CaptureHistory.Item
    @State private var thumb: NSImage? = nil

    var body: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(Color(hex: "#111214"))
            .overlay {
                if let thumb {
                    Image(nsImage: thumb)
                        .resizable()
                        .scaledToFill()
                }
            }
            .frame(height: 130)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
            .task(id: item.url) {
                thumb = await CaptureHistory.shared.thumbnail(item.url)
            }
    }
}

private struct CaptureFolderRow: View {
    let title: String
    let path: String
    let isCustom: Bool
    let onOpen: () -> Void
    let onChoose: () -> Void
    let onReset: () -> Void

    var body: some View {
        HubRow(title: title, detail: path) {
            HStack(spacing: 8) {
                Button("Ouvrir", action: onOpen)
                    .buttonStyle(HubButtonStyle())
                Button("Choisir…", action: onChoose)
                    .buttonStyle(HubButtonStyle(primary: true))
                if isCustom {
                    Button("Défaut", action: onReset)
                        .buttonStyle(HubButtonStyle())
                }
            }
        }
    }
}

#endif
