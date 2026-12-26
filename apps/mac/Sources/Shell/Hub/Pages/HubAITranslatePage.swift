import AppKit
import SwiftUI

#if !APPSTORE

/// The Hub page for the AIs' usage and the offline translation (Argos).
struct HubAITranslatePage: View {
    enum Tab: String, CaseIterable, HubTabItem {
        case usage     = "Usage & Quotas"
        case translate = "Traduction"

        var id: String { rawValue }
        var label: String { tr(rawValue) }
        var symbol: String {
            switch self {
            case .usage:     return "gauge.with.dots.needle.67percent"
            case .translate: return "character.book.closed.fill"
            }
        }
    }

    @State var tab: Tab = .usage

    @ObservedObject private var state = AppState.shared
    @ObservedObject private var tools = QuickToolsManager.shared
    @ObservedObject private var argos = ArgosTranslateService.shared

    // Translation state
    @State private var copiedTranslation = false
    private let sourceLanguages = ["Auto", "Français", "Anglais", "Espagnol", "Allemand", "Italien", "Portugais", "Arabe"]
    private let targetLanguages = ["Français", "Anglais", "Espagnol", "Allemand", "Italien", "Portugais", "Arabe"]

    var body: some View {
        HubPageScaffold(
            title: tr("Usage IA & Traduction"),
            subtitle: tr("Suis l’usage de tes IA et traduis hors-ligne.")
        ) {
            if tab == .translate {
                Button {
                    tools.openQuickTranslateFromPasteboard()
                } label: {
                    Label(tr("Coller & Traduire"), systemImage: "doc.on.clipboard")
                }
                .buttonStyle(HubButtonStyle())
            } else {
                Button {
                    Task { await AIUsageManager.shared.refreshNow() }
                } label: {
                    Label(tr("Actualiser"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(HubButtonStyle())
            }
        } content: {
            HubSegmentedTabs(tabs: Tab.allCases, selection: $tab)

            switch tab {
            case .usage:     HubAIUsageSection()
            case .translate: translateSection
            }
        }
        .onAppear {
            if tab == .usage { Task { await AIUsageManager.shared.refreshNow() } }
        }
        .onChange(of: tab) { _, next in
            if next == .usage { Task { await AIUsageManager.shared.refreshNow() } }
        }
    }

    // MARK: - 2. Argos Offline Translation

    @ViewBuilder
    private var translateSection: some View {
        // Argos runtime status banner
        HubCard(padding: 16) {
            HStack(spacing: 14) {
                Circle()
                    .fill(argos.isRuntimeInstalled ? HubTheme.green : HubTheme.accent)
                    .frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 3) {
                    Text(argos.isRuntimeInstalled
                         ? tr("Traduction Nook hors-ligne active (%1$@ packs)", argos.installedPairs.count)
                         : (argos.isInstalling ? tr("Préparation automatique de la traduction hors-ligne…") : tr("Mode en ligne actif — téléchargement hors-ligne prêt")))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(HubTheme.text)
                    Text(argos.statusText.isEmpty ? tr("Moteur courant : %1$@", tools.translationEngineLabel) : argos.statusText)
                        .font(.system(size: 12))
                        .foregroundColor(HubTheme.secondary)
                }
                Spacer()
                if argos.isInstalling {
                    ProgressView(value: argos.installProgress)
                        .frame(width: 130)
                } else if argos.isRuntimeInstalled && argos.installedPairs.count < 12 {
                    Button(tr("Télécharger toutes les langues")) {
                        argos.installRuntimeAndCorePacks(includeAllLanguages: true)
                    }
                    .buttonStyle(HubButtonStyle())
                }
            }
            .onAppear {
                if FeatureConfigManager.shared.isEnabled(.translate),
                   !argos.isRuntimeInstalled && !argos.isInstalling {
                    argos.installRuntimeAndCorePacks(includeAllLanguages: false)
                }
            }
            if let err = argos.lastError, !err.isEmpty {
                Text(err)
                    .font(.system(size: 12))
                    .foregroundColor(HubTheme.red)
            }
        }

        // Translator workspace (two spacious side-by-side cards)
        HubCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Picker("Source", selection: $tools.sourceLanguage) {
                        ForEach(sourceLanguages, id: \.self) { Text(languageName($0)).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 150)

                    Button {
                        tools.swapLanguages()
                    } label: {
                        Image(systemName: "arrow.left.arrow.right")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(HubButtonStyle())
                    .help(tr("Inverser les langues"))

                    Picker(tr("Cible"), selection: $tools.targetLanguage) {
                        ForEach(targetLanguages, id: \.self) { Text(languageName($0)).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 150)

                    Spacer()

                    Button {
                        tools.translateInput = ""
                        tools.translateOutput = ""
                    } label: {
                        Label(tr("Effacer"), systemImage: "xmark")
                    }
                    .buttonStyle(HubButtonStyle())
                    .disabled(tools.translateInput.isEmpty && tools.translateOutput.isEmpty)

                    Button {
                        tools.translateNow()
                    } label: {
                        Label(tools.isTranslating ? tr("Traduction…") : tr("Traduire"), systemImage: "sparkles")
                    }
                    .buttonStyle(HubButtonStyle(primary: true))
                    .disabled(tools.isTranslating || tools.translateInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(tr("TEXTE SOURCE"))
                            .font(.system(size: 11, weight: .bold))
                            .tracking(0.6)
                            .foregroundColor(HubTheme.secondary)
                        TextEditor(text: $tools.translateInput)
                            .font(.system(size: 14))
                            .scrollContentBackground(.hidden)
                            .padding(10)
                            .frame(minHeight: 220)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(HubTheme.field))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HubTheme.line))
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(tr("TRADUCTION"))
                                .font(.system(size: 11, weight: .bold))
                                .tracking(0.6)
                                .foregroundColor(HubTheme.secondary)
                            Spacer()
                            if !tools.translateOutput.isEmpty {
                                Button {
                                    NSPasteboard.copyText(tools.translateOutput)
                                    copiedTranslation = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copiedTranslation = false }
                                } label: {
                                    Label(copiedTranslation ? tr("Copié ✓") : tr("Copier"), systemImage: "doc.on.doc")
                                        .font(.system(size: 12, weight: .medium))
                                }
                                .buttonStyle(.plain)
                                .foregroundColor(HubTheme.accent)
                            }
                        }
                        ScrollView {
                            Text(tools.translateOutput.isEmpty
                                 ? tr("La traduction apparaîtra ici…")
                                 : tools.translateOutput)
                                .font(.system(size: 14))
                                .foregroundColor(tools.translateOutput.isEmpty ? HubTheme.muted : HubTheme.text)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                                .padding(12)
                        }
                        .frame(minHeight: 220)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.03)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HubTheme.line))
                    }
                }
            }
        }
    }
}

#endif
