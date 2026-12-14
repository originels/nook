import AppKit
import SwiftUI

/// Compact NVIDIA Instant Replay + OBS Continuous Record view inside the Notch.
struct ReplayClipView: View {
    @ObservedObject private var replay = ReplayBufferManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Compact Top Strip: Live Replay & OBS Status + Hub Gallery link
            HStack(spacing: 8) {
                Circle()
                    .fill(replay.isDirectRecording ? Color.red : (replay.isRecording ? Color(hex: "#22C55E") : MarkTheme.textMuted))
                    .frame(width: 7, height: 7)
                Text(tr("Clip & Record"))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(MarkTheme.textPrimary)

                if !replay.statusMessage.isEmpty {
                    Text(replay.statusMessage)
                        .font(.system(size: 10.5))
                        .foregroundColor(MarkTheme.textSecondary)
                        .lineLimit(1)
                }

                Spacer()

                #if !APPSTORE
                Button {
                    NotificationCenter.default.post(name: .islandCollapse, object: nil)
                    FlowHubController.shared.show(.captures)
                } label: {
                    HStack(spacing: 3) {
                        Text(tr("Galerie Hub"))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(MarkTheme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(MarkTheme.accent.opacity(0.14))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                #endif
            }

            // Dual Action Control Deck (NVIDIA Replay + OBS Record)
            HStack(spacing: 8) {
                // 1. NVIDIA Instant Replay card
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Toggle(isOn: $replay.autoBufferEnabled) {
                            Text(tr("Replay Auto"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(MarkTheme.textPrimary)
                        }
                        .toggleStyle(.switch)
                        .controlSize(.mini)

                        Spacer()

                        Button {
                            replay.saveClip()
                        } label: {
                            Label(
                                "Clip -\(ReplayBufferManager.formattedDuration(replay.bufferSeconds))",
                                systemImage: "arrow.trianglehead.2.counterclockwise.rotate.90"
                            )
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color(hex: "#06B6D4"))
                            .foregroundColor(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(replay.isSaving)
                    }

                    // Duration chips up to 5 minutes
                    HStack(spacing: 4) {
                        Text(tr("Durée :"))
                            .font(.system(size: 10))
                            .foregroundColor(MarkTheme.textSecondary)
                        ForEach(ReplayBufferManager.supportedDurations, id: \.self) { sec in
                            let selected = (replay.bufferSeconds == sec)
                            Button(ReplayBufferManager.formattedDuration(sec)) {
                                replay.bufferSeconds = sec
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10, weight: selected ? .bold : .medium))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(selected ? Color(hex: "#06B6D4").opacity(0.24) : Color.white.opacity(0.06))
                            .foregroundColor(selected ? Color(hex: "#67E8F9") : MarkTheme.textSecondary)
                            .clipShape(Capsule())
                        }
                    }
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(MarkTheme.cardSurface)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(MarkTheme.hairline, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                // 2. OBS-Style Continuous Record card
                VStack(alignment: .leading, spacing: 6) {
                    Text(replay.isDirectRecording ? "● REC \(replay.recordingElapsedText)" : tr("Enregistrement OBS"))
                        .font(.system(size: 11, weight: .bold, design: replay.isDirectRecording ? .monospaced : .default))
                        .foregroundColor(replay.isDirectRecording ? Color(hex: "#EF4444") : MarkTheme.textPrimary)
                        .lineLimit(1)

                    Button {
                        replay.toggleDirectRecording()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: replay.isDirectRecording ? "stop.fill" : "record.circle")
                            Text(replay.isDirectRecording ? tr("Arrêter") : tr("Enregistrer"))
                        }
                        .font(.system(size: 11, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(replay.isDirectRecording ? Color(hex: "#EF4444") : MarkTheme.controlSurface)
                        .foregroundColor(.white)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(replay.isDirectRecording ? Color.red.opacity(0.6) : MarkTheme.hairline, lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(replay.isSaving)
                }
                .padding(9)
                .frame(width: 155)
                .background(MarkTheme.cardSurface)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(MarkTheme.hairline, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            // Recent saved clips strip (compact)
            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 4) {
                    if replay.savedClips.isEmpty {
                        Text(tr("Le Replay auto capture en continu les dernières %1$@ sans rien démarrer.", ReplayBufferManager.formattedDuration(replay.bufferSeconds)))
                            .font(.system(size: 10.5))
                            .foregroundColor(MarkTheme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                    } else {
                        ForEach(replay.savedClips.prefix(6)) { clip in
                            HStack(spacing: 8) {
                                Image(systemName: clip.isDirectRecording ? "video.fill" : "sparkles")
                                    .font(.system(size: 10))
                                    .foregroundColor(clip.isDirectRecording ? Color(hex: "#EF4444") : Color(hex: "#06B6D4"))
                                Text(clip.name)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(MarkTheme.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Button(tr("Lire")) { NSWorkspace.shared.open(clip.url) }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.white.opacity(0.12))
                                    .cornerRadius(5)
                                Button("Finder") { NSWorkspace.shared.activateFileViewerSelecting([clip.url]) }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 10))
                                    .foregroundColor(MarkTheme.textSecondary)
                                Button(action: { replay.deleteClip(clip) }) {
                                    Image(systemName: "trash").font(.system(size: 10)).foregroundColor(MarkTheme.textMuted)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(MarkTheme.cardSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 6)
        .onAppear { replay.refreshSavedClips() }
    }
}
