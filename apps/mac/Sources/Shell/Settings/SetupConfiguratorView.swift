import AppKit
import SwiftUI

/// All-in-one modular installer & configurator (choose avatar name, toggle modules, download dependencies)
struct SetupConfiguratorView: View {
    @ObservedObject private var cfg = FeatureConfigManager.shared
    @Environment(\.dismiss) private var dismiss
    var embeddedInHub: Bool = false
    var onDone: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header with live Mochi avatar preview
            HStack(spacing: 12) {
                MarkMochiAvatar(size: 46, viewOverride: .overview)
                    .frame(width: 52, height: 52)
                    .background(Color.white.opacity(0.06))
                    .clipShape(Circle())

                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("Configuration de Nook"))
                        .font(.system(size: 16, weight: .bold))
                    Text(tr("Personnalise le petit compagnon (%1$@), active tes modules et prépare les outils en 1 clic.", cfg.displayAvatarName))
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                }
                Spacer()
            }

            // 1. Avatar Customization
            HStack(spacing: 10) {
                Text(tr("Nom du compagnon :"))
                    .font(.system(size: 12, weight: .semibold))
                TextField("Mark", text: $cfg.avatarName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 150)

                Spacer()

                Text(tr("Couleur :"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.secondary)

                ForEach(FeatureConfigManager.colorChoices, id: \.self) { hex in
                    Button(action: { cfg.avatarAccentHex = hex }) {
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 16, height: 16)
                            .overlay(Circle().stroke(Color.white, lineWidth: cfg.avatarAccentHex == hex ? 2 : 0))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(Color.white.opacity(0.05))
            .cornerRadius(10)

            // 2. Modular Features Selection
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(tr("Fonctionnalités actives (%1$@/%2$@)", cfg.enabledModules.count, MarkModule.allCases.count))
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Button(tr("Tout cocher")) {
                        cfg.enabledModules = Set(MarkModule.allCases)
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11))
                    Button(tr("Essentiel")) {
                        cfg.enabledModules = [.audio, .clipboard, .notes, .capture, .translate, .system]
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11))
                }

                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 7) {
                        ForEach(MarkModule.allCases) { mod in
                            let on = cfg.isEnabled(mod)
                            Button(action: { cfg.toggleModule(mod) }) {
                                HStack(spacing: 8) {
                                    Image(systemName: mod.icon)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(on ? Color(hex: mod.accentHex) : .secondary)
                                        .frame(width: 24, height: 24)
                                        .background((on ? Color(hex: mod.accentHex) : Color.gray).opacity(0.16))
                                        .cornerRadius(6)

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(mod.displayName)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundColor(on ? .primary : .secondary)
                                            .lineLimit(1)
                                        Text(mod.description)
                                            .font(.system(size: 10))
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 14))
                                        .foregroundColor(on ? Color(hex: mod.accentHex) : .secondary.opacity(0.5))
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 7)
                                .background(on ? Color.white.opacity(0.08) : Color.white.opacity(0.03))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(on ? Color(hex: mod.accentHex).opacity(0.45) : Color.white.opacity(0.06), lineWidth: 1)
                                )
                                .cornerRadius(10)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: 250)
            }

            // 3. Batch Installer & Finish
            VStack(alignment: .leading, spacing: 6) {
                if cfg.isInstallingDeps || !cfg.installProgressText.isEmpty {
                    HStack(spacing: 8) {
                        if cfg.isInstallingDeps {
                            ProgressView(value: cfg.installProgressRatio)
                                .frame(width: 140)
                        }
                        Text(cfg.installProgressText)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }

                HStack(spacing: 10) {
                    Button(action: { cfg.installAllSelectedDependencies() }) {
                        Label(cfg.isInstallingDeps ? tr("Installation…") : tr("Tout télécharger & préparer"),
                              systemImage: "arrow.down.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .disabled(cfg.isInstallingDeps)

                    Spacer()

                    Button(action: {
                        if cfg.avatarName.trimmingCharacters(in: .whitespaces).isEmpty {
                            cfg.avatarName = "Mark"
                        }
                        cfg.hasCompletedSetup = true
                        onDone?()
                    }) {
                        Text(tr("Terminer & Ouvrir Nook"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(hex: cfg.avatarAccentHex))
                }
            }
        }
        .padding(embeddedInHub ? 4 : 18)
        .frame(
            maxWidth: embeddedInHub ? .infinity : 560,
            maxHeight: embeddedInHub ? .infinity : 500,
            alignment: .topLeading
        )
        .background(embeddedInHub ? Color.clear : MarkTheme.panelSurface)
        .foregroundColor(MarkTheme.textPrimary)
    }
}
