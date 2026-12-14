import AppKit
import AVFoundation
import SwiftUI

#if !APPSTORE

/// Screenshots, clips and recordings: three galleries drawn the same way, and their settings apart.
struct HubCapturesAndClipsPage: View {
    enum Tab: String, CaseIterable, HubTabItem {
        case captures, clips, recordings, settings

        var id: String { rawValue }
        var label: String {
            switch self {
            case .captures:   return "Captures"
            case .clips:      return "Clips"
            case .recordings: return tr("Enregistrements")
            case .settings:   return tr("Réglages")
            }
        }
        var symbol: String {
            switch self {
            case .captures:   return "camera.viewfinder"
            case .clips:      return "film.fill"
            case .recordings: return "video.fill"
            case .settings:   return "slider.horizontal.3"
            }
        }
    }

    @State var tab: Tab = .captures
    @ObservedObject private var replay = ReplayBufferManager.shared
    @ObservedObject private var history = CaptureHistory.shared
    @ObservedObject private var overlay = ScreenshotOverlayManager.shared
    private let durations = ReplayBufferManager.supportedDurations

    var body: some View {
        HubPageScaffold(
            title: tr("Captures & Vidéo"),
            subtitle: replay.statusMessage.isEmpty ? tr("Tes captures, tes clips et tes enregistrements.") : replay.statusMessage
        ) {
            HStack(spacing: 8) {
                Button {
                    replay.toggleDirectRecording()
                } label: {
                    Label(replay.isDirectRecording ? tr("Arrêter") : tr("Enregistrer"),
                          systemImage: replay.isDirectRecording ? "stop.fill" : "video.fill")
                }
                .buttonStyle(HubButtonStyle(primary: replay.isDirectRecording))
                .disabled(replay.isSaving)

                Button {
                    if replay.isRecording { replay.saveClip() } else { replay.startBuffer() }
                } label: {
                    Label(replay.isRecording ? "Clip -\(ReplayBufferManager.formattedDuration(replay.bufferSeconds))" : tr("Activer le replay"),
                          systemImage: "film.fill")
                }
                .buttonStyle(HubButtonStyle())
                .disabled(replay.isSaving)

                Button {
                    ScreenshotOverlayManager.shared.startCapture()
                } label: {
                    Label("Capture", systemImage: "camera.viewfinder")
                }
                .buttonStyle(HubButtonStyle(primary: true))
            }
        } content: {
            HubSegmentedTabs(tabs: Tab.allCases, selection: $tab)

            switch tab {
            case .captures:   capturesGallery
            case .clips:      videoGallery(recordings: false)
            case .recordings: videoGallery(recordings: true)
            case .settings:   settings
            }
        }
        .onAppear {
            replay.refreshSavedClips()
            history.reload()
        }
    }

    // MARK: - Galleries

    private func gallery<Cards: View>(_ title: String, count: Int, empty: String, open: @escaping () -> Void,
                                      @ViewBuilder cards: () -> Cards) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HubLabel("\(title) (\(count))")
                Spacer()
                Button(tr("Ouvrir le dossier"), action: open)
                    .buttonStyle(HubButtonStyle())
            }
            if count == 0 {
                HubCard { HubEmptyState(text: empty) }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 14)], spacing: 14) { cards() }
            }
        }
    }

    private var capturesGallery: some View {
        gallery(tr("Captures d’écran"), count: history.items.count,
                empty: tr("Aucune capture dans ce dossier. Clique sur « Capture » ou fais ⌘⇧S."),
                open: { history.revealFolder() }) {
            ForEach(history.items) { item in
                HubMediaCard(url: item.url, date: item.date, video: false, detail: nil,
                             copy: { history.copy(item) }, delete: { history.delete(item) })
            }
        }
    }

    private func videoGallery(recordings: Bool) -> some View {
        let videos = replay.savedClips.filter { $0.isDirectRecording == recordings }
        return gallery(recordings ? tr("Enregistrements") : "Clips", count: videos.count,
                       empty: recordings ? tr("Aucun enregistrement. Clique sur « Enregistrer », puis sur « Arrêter ».")
                                         : tr("Aucun clip. Active le replay, puis clique sur « Clip » pour garder les dernières secondes."),
                       open: { recordings ? replay.revealRecordingsFolder() : replay.revealClipsFolder() }) {
            ForEach(videos) { clip in
                HubMediaCard(url: clip.url, date: clip.date, video: true,
                             detail: ByteCountFormatter.string(fromByteCount: clip.sizeBytes, countStyle: .file),
                             copy: {
                                 NSPasteboard.general.clearContents()
                                 NSPasteboard.general.writeObjects([clip.url as NSURL])
                             },
                             delete: { replay.deleteClip(clip) })
            }
        }
    }

    // MARK: - Settings

    @ViewBuilder
    private var settings: some View {
        HubLabel(tr("Captures d’écran"))
        HubCard {
            HubRow(title: tr("Mode par défaut"), detail: tr("Modifiable aussi pendant la capture.")) {
                Picker(tr("Mode"), selection: $overlay.defaultScope) {
                    ForEach(ScreenCaptureScope.allCases) { scope in
                        Text(tr(scope.rawValue)).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)
            }

            HubDivider()

            HubRow(title: tr("Compte à rebours"), detail: tr("Le temps de préparer ton écran.")) {
                Picker(tr("Compte à rebours"), selection: $overlay.countdownSeconds) {
                    ForEach(ScreenshotOverlayManager.supportedCountdowns, id: \.self) { sec in
                        Text(sec == 0 ? tr("Sans") : "\(sec)s").tag(sec)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
            }
        }

        HubLabel("Clips")
        HubCard {
            HubRow(title: tr("Replay automatique"), detail: tr("Garde en continu les dernières secondes, pour clipper un moment déjà passé.")) {
                Toggle("", isOn: $replay.autoBufferEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            HubDivider()

            HubRow(title: tr("Durée d’un clip")) {
                Picker(tr("Durée d’un clip"), selection: $replay.bufferSeconds) {
                    ForEach(durations, id: \.self) { Text(ReplayBufferManager.formattedDuration($0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 310)
            }
        }

        HubLabel(tr("Son du Mac dans les vidéos"))
        HubCard {
            HubRow(title: tr("Dans les clips")) {
                Toggle("", isOn: $replay.clipAudioEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            HubDivider()

            HubRow(title: tr("Dans les enregistrements")) {
                Toggle("", isOn: $replay.recordAudioEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
        }

        HubLabel(tr("Dossiers"))
        HubCard {
            CaptureFolderRow(
                title: tr("Captures d’écran"),
                path: history.displayFolderPath,
                isCustom: history.isCustomFolder,
                onOpen: { history.revealFolder() },
                onChoose: { history.chooseFolder() },
                onReset: { history.resetFolder() }
            )

            HubDivider()

            CaptureFolderRow(
                title: "Clips",
                path: replay.clipsDisplayPath,
                isCustom: replay.isCustomClipsFolder,
                onOpen: { replay.revealClipsFolder() },
                onChoose: { replay.chooseClipsFolder() },
                onReset: { replay.resetClipsFolder() }
            )

            HubDivider()

            CaptureFolderRow(
                title: tr("Enregistrements"),
                path: replay.recordingsDisplayPath,
                isCustom: replay.isCustomRecordingsFolder,
                onOpen: { replay.revealRecordingsFolder() },
                onChoose: { replay.chooseRecordingsFolder() },
                onReset: { replay.resetRecordingsFolder() }
            )
        }
    }
}

/// A screenshot or a video in its gallery: the same card for both.
private struct HubMediaCard: View {
    let url: URL
    let date: Date
    let video: Bool
    let detail: String?
    let copy: () -> Void
    let delete: () -> Void

    var body: some View {
        HubCard(padding: 12) {
            HubMediaThumbnail(url: url, video: video, detail: detail)
                .onTapGesture { NSWorkspace.shared.open(url) }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(url.lastPathComponent)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                        .font(.system(size: 11))
                        .foregroundColor(HubTheme.secondary)
                        .lineLimit(1)
                }
                Spacer()
                HubIconButton(symbol: "doc.on.doc", help: tr("Copier"), action: copy)
                HubIconButton(symbol: "folder", help: "Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                HubIconButton(symbol: "trash", help: tr("Supprimer"), action: delete)
            }
        }
    }
}

private struct HubMediaThumbnail: View {
    let url: URL
    let video: Bool
    let detail: String?
    @State private var thumb: NSImage? = nil
    @State private var length: String? = nil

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
            .overlay {
                if video {
                    Image(systemName: "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.black.opacity(0.6))
                        .clipShape(Circle())
                }
            }
            .frame(height: 130)
            .clipped()
            .overlay(alignment: .bottomTrailing) {
                if let length {
                    Text([length, detail].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundColor(.white)
                        .padding(.horizontal, 6)
                        .frame(height: 18)
                        .background(Color.black.opacity(0.7))
                        .clipShape(Capsule())
                        .padding(6)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
            .task(id: url) {
                guard video else {
                    thumb = await CaptureHistory.shared.thumbnail(url)
                    return
                }
                guard thumb == nil else { return }
                let asset = AVURLAsset(url: url)
                if let seconds = try? await asset.load(.duration).seconds, seconds.isFinite {
                    let total = Int(seconds.rounded())
                    length = String(format: "%d:%02d", total / 60, total % 60)
                }
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 640, height: 640)
                if let image = try? await generator.image(at: .zero).image {
                    thumb = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
                }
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
                Button(tr("Ouvrir"), action: onOpen)
                    .buttonStyle(HubButtonStyle())
                Button(tr("Choisir…"), action: onChoose)
                    .buttonStyle(HubButtonStyle(primary: true))
                if isCustom {
                    Button(tr("Défaut"), action: onReset)
                        .buttonStyle(HubButtonStyle())
                }
            }
        }
    }
}

#endif
