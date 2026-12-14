import AppKit
import SwiftUI

#if !APPSTORE

/// Unified Coucou Hub page for Multi-AI Chat, Offline Argos Translation, and Ollama / Cloud API Keys.
struct HubAITranslatePage: View {
    enum Tab: String, CaseIterable, HubTabItem {
        case chat      = "Nook IA"
        case usage     = "Usage & Quotas"
        case translate = "Traduction"
        case models    = "IA Locale & Clés"

        var id: String { rawValue }
        var label: String { tr(rawValue) }
        var symbol: String {
            switch self {
            case .chat:      return "bubble.left.and.bubble.right.fill"
            case .usage:     return "gauge.with.dots.needle.67percent"
            case .translate: return "character.book.closed.fill"
            case .models:    return "key.fill"
            }
        }
    }

    @State var tab: Tab = .chat

    @ObservedObject private var state = AppState.shared
    @ObservedObject private var localAI = LocalLLMService.shared
    @ObservedObject private var tools = QuickToolsManager.shared
    @ObservedObject private var argos = ArgosTranslateService.shared

    // Chat state
    @State private var chatText: String = ""
    @State private var showModelPicker = false
    @State private var showHistory = false
    @FocusState private var chatFocused: Bool

    // Translation state
    @State private var copiedTranslation = false
    private let sourceLanguages = ["Auto", "Français", "Anglais", "Espagnol", "Allemand", "Italien", "Portugais", "Arabe"]
    private let targetLanguages = ["Français", "Anglais", "Espagnol", "Allemand", "Italien", "Portugais", "Arabe"]

    // API keys editor state (lazy-loaded only when the tab is opened to avoid boot Keychain prompts)
    @State private var apiKeyDrafts: [String: String] = [:]
    @State private var apiKeysLoaded = false
    @State private var savedBannerKey: String? = nil

    var body: some View {
        HubPageScaffold(
            title: tr("Nook IA & Traduction"),
            subtitle: tr("Discute avec Nook IA en local hors-ligne ou en mode Cloud, traduis instantanément et gère tes clés.")
        ) {
            if tab == .chat {
                HStack(spacing: 8) {
                    Button {
                        showHistory.toggle()
                    } label: {
                        Label(showHistory ? tr("Retour au Chat") : tr("Historique"),
                              systemImage: showHistory ? "bubble.left.and.bubble.right" : "clock.arrow.circlepath")
                    }
                    .buttonStyle(HubButtonStyle())

                    Button {
                        chatText = ""
                        state.chatHistory = []
                        ClaudeService.shared.clearConversation()
                        showHistory = false
                        chatFocused = true
                    } label: {
                        Label(tr("Nouveau chat"), systemImage: "square.and.pencil")
                    }
                    .buttonStyle(HubButtonStyle())
                }
            } else if tab == .translate {
                Button {
                    tools.openQuickTranslateFromPasteboard()
                } label: {
                    Label(tr("Coller & Traduire"), systemImage: "doc.on.clipboard")
                }
                .buttonStyle(HubButtonStyle())
            } else if tab == .usage {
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
            case .chat:      chatSection
            case .usage:     HubAIUsageSection()
            case .translate: translateSection
            case .models:    modelsSection
            }
        }
        .onAppear {
            if tab == .models { loadAPIKeysIfNeeded() }
            if tab == .usage { Task { await AIUsageManager.shared.refreshNow() } }
        }
        .onChange(of: tab) { _, next in
            if next == .models { loadAPIKeysIfNeeded() }
            if next == .usage { Task { await AIUsageManager.shared.refreshNow() } }
        }
    }

    // MARK: - 1. Multi-AI Chat

    @ViewBuilder
    private var chatSection: some View {
        // Provider + Ollama quick switch bar
        HubCard(padding: 14) {
            HStack(spacing: 12) {
                Button {
                    showModelPicker.toggle()
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color(hex: "#F5F6F8"))
                            .frame(width: 7, height: 7)
                        Text(localAI.useLocalAI ? tr("Nook IA Locale") : state.chatChipLabel)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(HubTheme.text)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10))
                            .foregroundColor(HubTheme.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.06))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showModelPicker, arrowEdge: .bottom) {
                    ModelPickerView(state: state, isPresented: $showModelPicker)
                        .frame(width: 320)
                }

                if let ctx = state.promptContext {
                    ContextChip(context: ctx)
                }

                Spacer()


                Toggle(isOn: Binding(
                    get: { localAI.useLocalAI },
                    set: { on in
                        localAI.useLocalAI = on
                        if on && !localAI.isServerRunning {
                            localAI.ensureReadyInBackground()
                        }
                    }
                )) {
                    Text(localAI.isBusy ? tr("Préparation Nook IA…") : tr("Mode Hors-ligne (Nook IA)"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(HubTheme.body)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
            }
        }

        // Messages canvas or History
        if showHistory {
            HubCard(padding: 0) {
                HistoryView()
                    .frame(minHeight: 360)
            }
        } else {
            HubCard(padding: 18) {
                if state.chatHistory.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 24, weight: .light))
                            .foregroundColor(HubTheme.text)
                        VStack(spacing: 4) {
                            Text(tr("Pose n’importe quelle question à ton assistant"))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(HubTheme.text)
                            Text(tr("Passe du mode Cloud à Nook IA hors-ligne en un clic."))
                                .font(.system(size: 12))
                                .foregroundColor(HubTheme.secondary)
                        }
                        HStack(spacing: 10) {
                            quickPromptChip(tr("Résume le texte de mon presse-papier"))
                            quickPromptChip(tr("Corrige et reformule ce mail en français pro"))
                            quickPromptChip(tr("Explique cette commande Terminal"))
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 260)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: true) {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(state.chatHistory) { msg in
                                    ChatBubble(
                                        message: msg,
                                        isStreaming: state.stateOverride != nil
                                            && msg.role == .assistant
                                            && msg.id == state.chatHistory.last?.id
                                    )
                                    .id(msg.id)
                                }
                                if state.stateOverride != nil {
                                    HStack { TypingDotsView(); Spacer() }
                                        .id("typing")
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .frame(minHeight: 280, maxHeight: 420)
                        .onChange(of: state.chatHistory.count) { _, _ in
                            if let last = state.chatHistory.last {
                                withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                            }
                        }
                    }
                }
            }

            // Composer bar
            HubCard(padding: 12) {
                HStack(spacing: 10) {
                    TextField(
                        state.chatHistory.isEmpty ? tr("Demande quelque chose à Nook IA…") : tr("Continuer la conversation…"),
                        text: $chatText,
                        axis: .vertical
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .lineLimit(1...5)
                    .focused($chatFocused)
                    .onSubmit { sendChat() }

                    Button {
                        sendChat()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 11, weight: .bold))
                            Text(tr("Envoyer"))
                        }
                    }
                    .buttonStyle(HubButtonStyle(primary: true))
                    .disabled(chatText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func quickPromptChip(_ prompt: String) -> some View {
        Button {
            chatText = prompt
            chatFocused = true
        } label: {
            Text(prompt)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(HubTheme.body)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HubTheme.line))
        }
        .buttonStyle(.plain)
    }

    private func sendChat() {
        let query = chatText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        chatText = ""
        state.chatHistory.append(ChatMessage(role: .user, content: query))
        state.stateOverride = .thinking
        Task {
            if localAI.useLocalAI {
                let ctxText = state.promptContext.map { String(describing: $0) }
                let reply = await localAI.ask(prompt: query, context: ctxText)
                await MainActor.run {
                    state.chatHistory.append(ChatMessage(role: .assistant, content: reply))
                    state.stateOverride = nil
                    chatFocused = true
                }
            } else {
                await ClaudeService.shared.chat(query: query, context: state.promptContext, state: state)
                await MainActor.run { chatFocused = true }
            }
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

    // MARK: - 3. Ollama & Cloud API Keys

    @ViewBuilder
    private var modelsSection: some View {
        HubCard(padding: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("Nook IA Locale (100 % privé sur ton Mac)"))
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundColor(HubTheme.text)
                    Text(localAI.isServerRunning
                         ? tr("Moteur local actif · %1$@ modèle(s) prêt(s)", localAI.availableModels.count)
                         : (localAI.statusNote.isEmpty ? tr("Démarrage automatique lorsque Nook IA est activée.") : localAI.statusNote))
                        .font(.system(size: 12.5))
                        .foregroundColor(HubTheme.secondary)
                }
                Spacer()
                Button(tr("Actualiser")) { localAI.refreshStatus() }
                    .buttonStyle(HubButtonStyle())
                Button(localAI.isBusy ? tr("Préparation…") : (localAI.isServerRunning ? tr("Mettre à jour") : tr("Préparer maintenant"))) {
                    localAI.installAndStartOllama()
                }
                .buttonStyle(HubButtonStyle(primary: !localAI.isServerRunning))
                .disabled(localAI.isBusy)
            }

            if !localAI.availableModels.isEmpty {
                HubDivider()
                HubRow(title: tr("Modèle local par défaut"), detail: tr("Utilisé lorsque Mode Local est activé dans le Chat.")) {
                    Picker(tr("Modèle"), selection: $localAI.selectedModel) {
                        ForEach(localAI.availableModels, id: \.self) { m in
                            Text(m).tag(m)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 210)
                }
            }
        }

        HubCard(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("Clés API Cloud (Trousseau macOS)"))
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundColor(HubTheme.text)
                        Text(tr("Stockées localement dans le Keychain et lues uniquement à la demande."))
                            .font(.system(size: 12.5))
                            .foregroundColor(HubTheme.secondary)
                    }
                    Spacer()
                }

                let cloudProviders = ChatProvider.allCases.filter { !$0.keychainKey.isEmpty }
                ForEach(Array(cloudProviders.enumerated()), id: \.element.rawValue) { idx, provider in
                    if idx > 0 { HubDivider() }
                    let keyName = provider.keychainKey
                    let current = apiKeyDrafts[keyName] ?? ""
                    HStack(spacing: 12) {
                        Circle()
                            .fill(Color.white.opacity(current.isEmpty ? 0.35 : 0.90))
                            .frame(width: 7, height: 7)
                        Text(provider.displayName)
                            .font(.system(size: 13.5, weight: .semibold))
                            .frame(width: 110, alignment: .leading)

                        SecureField("sk-...", text: Binding(
                            get: { apiKeyDrafts[keyName] ?? "" },
                            set: { apiKeyDrafts[keyName] = $0 }
                        ))
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, design: .monospaced))
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HubTheme.field))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(HubTheme.line))

                        if savedBannerKey == keyName {
                            Text(tr("Enregistré ✓"))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(HubTheme.green)
                        }

                        Button(tr("Sauver")) {
                            let val = (apiKeyDrafts[keyName] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            if val.isEmpty {
                                KeychainStore.shared.remove(keyName)
                            } else {
                                KeychainStore.shared.set(keyName, value: val)
                            }
                            savedBannerKey = keyName
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                if savedBannerKey == keyName { savedBannerKey = nil }
                            }
                        }
                        .buttonStyle(HubButtonStyle(primary: !current.isEmpty))

                        if !current.isEmpty {
                            Button {
                                apiKeyDrafts[keyName] = ""
                                KeychainStore.shared.remove(keyName)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(HubButtonStyle())
                            .help(tr("Supprimer la clé"))
                        }
                    }
                }
            }
        }
    }

    private func loadAPIKeysIfNeeded() {
        guard !apiKeysLoaded else { return }
        apiKeysLoaded = true
        for p in ChatProvider.allCases where !p.keychainKey.isEmpty {
            apiKeyDrafts[p.keychainKey] = KeychainStore.shared.get(p.keychainKey) ?? ""
        }
    }
}

#endif
