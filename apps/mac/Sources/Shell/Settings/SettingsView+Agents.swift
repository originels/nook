import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension SettingsView {
    // MARK: - Agents section

    @ViewBuilder var agentsSection: some View {
        if shows("agents.claude") {
        GroupBox(String(localized: "hooks.claude-code.title")) {
            VStack(alignment: .leading, spacing: 10) {
                if hookNeedsUpdate {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                        Text(String(localized: "hooks.outdated"))
                            .font(.system(size: 11))
                            .foregroundColor(.orange)
                    }
                    #if APPSTORE
                    Button(String(localized: "hooks.update")) { installHooksAppStore() }
                    #else
                    Button(String(localized: "hooks.update")) { installHooks() }
                    #endif
                }
                #if APPSTORE
                Text("~/.claude/nook/nb-hook")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                HStack(spacing: 10) {
                    Button(String(localized: "hooks.install")) { installHooksAppStore() }
                        .buttonStyle(.borderedProminent)
                    Button(String(localized: "hooks.uninstall")) { uninstallHooksAppStore() }
                        .buttonStyle(.bordered)
                }
                #else
                Text("nb-hook : \(HookServer.hookScriptPath)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                HStack(spacing: 10) {
                    Button(String(localized: "hooks.install")) { installHooks() }
                        .buttonStyle(.borderedProminent)
                    Button(String(localized: "hooks.uninstall")) { uninstallHooks() }
                        .buttonStyle(.bordered)
                }
                #endif
                Toggle("Answer questions and permissions from terminal sessions in the notch", isOn: $terminalCardsEnabled)
                Text("Off: sessions in Warp, Terminal, iTerm… show in the notch, but their questions and permission requests are asked in the terminal. On: the notch shows them first, and the terminal waits until you answer there or close the island (up to 2 min).")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                #if !APPSTORE
                if showDiff {
                    ScrollView {
                        Text(pendingHookJSON)
                            .font(.system(size: 10, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 140)
                    .background(Color(NSColor.textBackgroundColor))
                    .cornerRadius(6)

                    HStack {
                        Button(String(localized: "hooks.confirm-write")) { confirmInstall() }
                            .buttonStyle(.borderedProminent)
                        Button(String(localized: "Cancel")) { showDiff = false; pendingHookJSON = "" }
                            .buttonStyle(.bordered)
                    }
                }
                #endif
            }
            .padding(6)
        }
            .settingsAnchor("agents.claude")
        }

        #if !APPSTORE
        if shows("agents.claude") {
        ClaudeDesktopChatSettingsSection()
            .settingsAnchor("agents.claude-desktop")
        }

        if shows("agents.gemini") {
        GroupBox(String(localized: "hooks.gemini.title")) {
            VStack(alignment: .leading, spacing: 10) {
                Text(geminiHooksInstalled
                     ? String(localized: "hooks.gemini.installed")
                     : "~/.gemini/settings.json")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                HStack(spacing: 10) {
                    Button(String(localized: "hooks.install")) { triggerGeminiPreview(install: true) }
                        .buttonStyle(.borderedProminent)
                    Button(String(localized: "hooks.uninstall")) { triggerGeminiPreview(install: false) }
                        .buttonStyle(.bordered)
                }
                if showGeminiDiff {
                    ScrollView {
                        Text(pendingGeminiJSON)
                            .font(.system(size: 10, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 140)
                    .background(Color(NSColor.textBackgroundColor))
                    .cornerRadius(6)
                    HStack {
                        Button(String(localized: "hooks.confirm-write")) { confirmGeminiOp() }
                            .buttonStyle(.borderedProminent)
                        Button(String(localized: "Cancel")) { showGeminiDiff = false; pendingGeminiJSON = "" }
                            .buttonStyle(.bordered)
                    }
                }
            }
            .padding(6)
        }
            .settingsAnchor("agents.gemini")
        }

        if shows("agents.antigravity") {
        GroupBox(String(localized: "hooks.antigravity.title")) {
            VStack(alignment: .leading, spacing: 10) {
                Text(agyHooksInstalled
                     ? String(localized: "hooks.antigravity.installed")
                     : "~/.gemini/config/hooks.json")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                HStack(spacing: 10) {
                    Button(String(localized: "hooks.install")) { triggerAgyPreview(install: true) }
                        .buttonStyle(.borderedProminent)
                    Button(String(localized: "hooks.uninstall")) { triggerAgyPreview(install: false) }
                        .buttonStyle(.bordered)
                }
                if showAgyDiff {
                    ScrollView {
                        Text(pendingAgyJSON)
                            .font(.system(size: 10, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 140)
                    .background(Color(NSColor.textBackgroundColor))
                    .cornerRadius(6)
                    HStack {
                        Button(String(localized: "hooks.confirm-write")) { confirmAgyOp() }
                            .buttonStyle(.borderedProminent)
                        Button(String(localized: "Cancel")) { showAgyDiff = false; pendingAgyJSON = "" }
                            .buttonStyle(.bordered)
                    }
                }

                if agyHooksInstalled {
                    Divider()
                    Toggle(String(localized: "hooks.antigravity.approvals"), isOn: $agyApprovalsEnabled)
                    Text(agyApprovalsEnabled
                         ? String(localized: "hooks.antigravity.approvals.on")
                         : String(localized: "hooks.antigravity.approvals.off"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    // Hooks written by an older Coucou give Antigravity 10 s: too short to wait for a click.
                    if agyApprovalsEnabled, (agyHookTimeout ?? 0) < HookServer.agyApprovalHookTimeout {
                        Text(String(localized: "hooks.antigravity.approvals.update"))
                            .font(.caption)
                            .foregroundColor(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider()
                Toggle("Autoriser automatiquement (Bypass Nook)", isOn: $autoAllowAntigravity)
                    .onChange(of: autoAllowAntigravity) { _, val in
                        UserDefaults.standard.set(val, forKey: "auto-allow-antigravity")
                    }
                Text("Valide automatiquement les requêtes Antigravity dans l'encoche sans bloquer.")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            }
            .padding(6)
        }
            .settingsAnchor("agents.antigravity")
        }

        if shows("agents.codex") {
        GroupBox(String(localized: "hooks.codex.title")) {
            VStack(alignment: .leading, spacing: 10) {
                Text(codexHooksInstalled
                     ? String(localized: "hooks.codex.installed")
                     : "~/.codex/hooks.json")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                HStack(spacing: 10) {
                    Button(String(localized: "hooks.install")) { triggerCodexPreview(install: true) }
                        .buttonStyle(.borderedProminent)
                    Button(String(localized: "hooks.uninstall")) { triggerCodexPreview(install: false) }
                        .buttonStyle(.bordered)
                }
                if showCodexDiff {
                    ScrollView {
                        Text(pendingCodexJSON)
                            .font(.system(size: 10, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 140)
                    .background(Color(NSColor.textBackgroundColor))
                    .cornerRadius(6)
                    HStack {
                        Button(String(localized: "hooks.confirm-write")) { confirmCodexOp() }
                            .buttonStyle(.borderedProminent)
                        Button(String(localized: "Cancel")) { showCodexDiff = false; pendingCodexJSON = "" }
                            .buttonStyle(.bordered)
                    }
                }
            }
            .padding(6)
        }
            .settingsAnchor("agents.codex")
        }

        if shows("agents.copilot") {
        GroupBox(String(localized: "hooks.copilot.title")) {
            VStack(alignment: .leading, spacing: 10) {
                Text(copilotHooksInstalled
                     ? String(localized: "hooks.copilot.installed")
                     : "~/.copilot/hooks/coucou.json")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                HStack(spacing: 10) {
                    Button(String(localized: "hooks.install")) { triggerCopilotPreview(install: true) }
                        .buttonStyle(.borderedProminent)
                    Button(String(localized: "hooks.uninstall")) { triggerCopilotPreview(install: false) }
                        .buttonStyle(.bordered)
                }
                if showCopilotDiff {
                    ScrollView {
                        Text(pendingCopilotJSON)
                            .font(.system(size: 10, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 140)
                    .background(Color(NSColor.textBackgroundColor))
                    .cornerRadius(6)
                    HStack {
                        Button(String(localized: "hooks.confirm-write")) { confirmCopilotOp() }
                            .buttonStyle(.borderedProminent)
                        Button(String(localized: "Cancel")) { showCopilotDiff = false; pendingCopilotJSON = "" }
                            .buttonStyle(.bordered)
                    }
                }
            }
            .padding(6)
        }
            .settingsAnchor("agents.copilot")
        }

        if shows("agents.muse") {
        GroupBox(String(localized: "hooks.muse.title")) {
            VStack(alignment: .leading, spacing: 10) {
                Text(museHooksInstalled
                     ? String(localized: "hooks.muse.installed")
                     : "~/.config/muse/settings.json")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                HStack(spacing: 10) {
                    Button(String(localized: "hooks.install")) { triggerMusePreview(install: true) }
                        .buttonStyle(.borderedProminent)
                    Button(String(localized: "hooks.uninstall")) { triggerMusePreview(install: false) }
                        .buttonStyle(.bordered)
                }
                if showMuseDiff {
                    ScrollView {
                        Text(pendingMuseJSON)
                            .font(.system(size: 10, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 140)
                    .background(Color(NSColor.textBackgroundColor))
                    .cornerRadius(6)
                    HStack {
                        Button(String(localized: "hooks.confirm-write")) { confirmMuseOp() }
                            .buttonStyle(.borderedProminent)
                        Button(String(localized: "Cancel")) { showMuseDiff = false; pendingMuseJSON = "" }
                            .buttonStyle(.bordered)
                    }
                }
            }
            .padding(6)
        }
            .settingsAnchor("agents.muse")
        }

        if shows("agents.opencode") {
        GroupBox(String(localized: "plugin.opencode.title")) {
            VStack(alignment: .leading, spacing: 10) {
                Text(openCodePluginInstalled
                     ? String(localized: "plugin.opencode.installed")
                     : "~/.config/opencode/plugins/coucou.js")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                HStack(spacing: 10) {
                    Button(String(localized: "plugin.install")) { triggerOpenCodePreview(install: true) }
                        .buttonStyle(.borderedProminent)
                    Button(String(localized: "hooks.uninstall")) { triggerOpenCodePreview(install: false) }
                        .buttonStyle(.bordered)
                }
                if showOpenCodeDiff {
                    ScrollView {
                        Text(pendingOpenCodeContent)
                            .font(.system(size: 10, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 140)
                    .background(Color(NSColor.textBackgroundColor))
                    .cornerRadius(6)
                    HStack {
                        Button(String(localized: "hooks.confirm-write")) { confirmOpenCodeOp() }
                            .buttonStyle(.borderedProminent)
                        Button(String(localized: "Cancel")) { showOpenCodeDiff = false; pendingOpenCodeContent = "" }
                            .buttonStyle(.bordered)
                    }
                }
            }
            .padding(6)
        }
            .settingsAnchor("agents.opencode")
        }

        if shows("agents.amp") {
        GroupBox(String(localized: "plugin.amp.title")) {
            VStack(alignment: .leading, spacing: 10) {
                Text(ampPluginInstalled
                     ? String(localized: "plugin.amp.installed")
                     : "~/.config/amp/plugins/coucou.ts")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                HStack(spacing: 10) {
                    Button(String(localized: "plugin.install")) { triggerAmpPreview(install: true) }
                        .buttonStyle(.borderedProminent)
                    Button(String(localized: "hooks.uninstall")) { triggerAmpPreview(install: false) }
                        .buttonStyle(.bordered)
                }
                if showAmpDiff {
                    ScrollView {
                        Text(pendingAmpContent)
                            .font(.system(size: 10, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 140)
                    .background(Color(NSColor.textBackgroundColor))
                    .cornerRadius(6)
                    HStack {
                        Button(String(localized: "hooks.confirm-write")) { confirmAmpOp() }
                            .buttonStyle(.borderedProminent)
                        Button(String(localized: "Cancel")) { showAmpDiff = false; pendingAmpContent = "" }
                            .buttonStyle(.bordered)
                    }
                }
            }
            .padding(6)
        }
            .settingsAnchor("agents.amp")
        }

        if shows("agents.hermes") {
        GroupBox(String(localized: "plugin.hermes.title")) {
            VStack(alignment: .leading, spacing: 10) {
                Text(hermesPluginInstalled
                     ? String(localized: "plugin.hermes.installed")
                     : "~/.hermes/plugins/coucou/__init__.py")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                HStack(spacing: 10) {
                    if !hermesPluginInstalled {
                        Button(String(localized: "plugin.install")) { triggerHermesPluginPreview(install: true) }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button(String(localized: "hooks.uninstall")) { triggerHermesPluginPreview(install: false) }
                            .buttonStyle(.bordered)
                    }
                }
                if showHermesPluginDiff {
                    ScrollView {
                        Text(pendingHermesPluginContent)
                            .font(.system(size: 10, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 180)
                    .background(Color(NSColor.textBackgroundColor))
                    .cornerRadius(6)
                    HStack {
                        Button(String(localized: "hooks.confirm-write")) { confirmHermesPluginOp() }
                            .buttonStyle(.borderedProminent)
                        Button(String(localized: "Cancel")) { showHermesPluginDiff = false; pendingHermesPluginContent = "" }
                            .buttonStyle(.bordered)
                    }
                }

                if hermesPluginInstalled {
                    Divider()
                    Toggle(String(localized: "plugin.hermes.approvals"), isOn: $hermesApprovalsEnabled)
                        .onChange(of: hermesApprovalsEnabled) { _, _ in triggerHermesConfigPreview() }
                        .disabled(!hermesSupportsApprovals)
                    if !hermesSupportsApprovals {
                        Text("Requires a newer version of Hermes — run: hermes update")
                            .font(.caption)
                            .foregroundColor(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(hermesApprovalsEnabled
                             ? String(localized: "plugin.hermes.approvals.enabled")
                             : String(localized: "plugin.hermes.approvals.disabled"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if showHermesConfigDiff {
                        ScrollView {
                            Text(pendingHermesConfigContent)
                                .font(.system(size: 10, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: 120)
                        .background(Color(NSColor.textBackgroundColor))
                        .cornerRadius(6)
                        HStack {
                            Button(String(localized: "hooks.confirm-write")) { confirmHermesConfigOp() }
                                .buttonStyle(.borderedProminent)
                            Button(String(localized: "Cancel")) { showHermesConfigDiff = false; pendingHermesConfigContent = "" }
                                .buttonStyle(.bordered)
                        }
                    }
                }
            }
            .padding(6)
        }
            .settingsAnchor("agents.hermes")
        #if !APPSTORE
        .task(id: hermesPluginInstalled) {
            guard hermesPluginInstalled else { hermesSupportsApprovals = false; return }
            let result = await Task.detached(priority: .background) {
                HookServer.hermesSupportsApprovalTransport()
            }.value
            await MainActor.run { hermesSupportsApprovals = result }
        }
        #endif
        }

        if shows("agents.claude") {
        GroupBox(String(localized: "plan.title")) {
            VStack(alignment: .leading, spacing: 10) {
                Text(String(localized: "plan.description"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(String(localized: "plan.show-in-notch"), isOn: Binding(
                    get: { state.showPlanInNotch || planTogglePending },
                    set: { on in
                        if on {
                            if state.planRelayInstalled {
                                state.showPlanInNotch = true
                            } else {
                                planTogglePending = true
                                installStatusLine()
                            }
                        } else {
                            state.showPlanInNotch = false
                            planTogglePending = false
                        }
                    }
                ))
                HStack(spacing: 10) {
                    if state.planRelayInstalled {
                        Text(String(localized: "plan.relay.installed"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        Button(String(localized: "plan.relay.uninstall")) { uninstallStatusLine() }
                            .buttonStyle(.bordered)
                    } else {
                        Text(String(localized: "plan.relay.not-installed"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        Button(String(localized: "plan.relay.install")) { installStatusLine() }
                            .buttonStyle(.borderedProminent)
                    }
                }
                if showStatusLineDiff {
                    ScrollView {
                        Text(pendingStatusLineJSON)
                            .font(.system(size: 10, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 100)
                    .background(Color(NSColor.textBackgroundColor))
                    .cornerRadius(6)
                    HStack {
                        Button(String(localized: "hooks.confirm-write")) { confirmStatusLine() }
                            .buttonStyle(.borderedProminent)
                        Button(String(localized: "Cancel")) {
                            showStatusLineDiff = false
                            pendingStatusLineJSON = ""
                            planTogglePending = false
                        }
                        .buttonStyle(.bordered)
                    }
                }
                Divider()
                Text("Shows your Codex plan usage (weekly limit and free resets left) in the notch header. Coucou asks the Codex CLI (codex app-server) when the pill shows; nothing is installed. Codex must be signed in with ChatGPT.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Show Codex plan in the notch", isOn: Binding(
                    get: { state.showCodexPlanInNotch },
                    set: { state.showCodexPlanInNotch = $0 }
                ))
            }
            .padding(6)
        }
            .settingsAnchor("agents.plan")
        }
        #endif
    }


    // MARK: - App Store: hooks via NSOpenPanel + security-scoped bookmark

    #if APPSTORE
    func pickClaudeFolder(prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.message = "Select your .claude folder (press ⇧⌘. to show hidden files)"
        panel.prompt = prompt
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        let realHomePath = getpwuid(getuid()).flatMap { String(cString: $0.pointee.pw_dir, encoding: .utf8) }
            ?? "/Users/\(NSUserName())"
        panel.directoryURL = URL(fileURLWithPath: realHomePath)
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard url.lastPathComponent == ".claude" else {
            statusMessage = String(localized: "status.select-claude-folder")
            return nil
        }
        return url
    }

    func installHooksAppStore() {
        guard let claudeURL = pickClaudeFolder(prompt: "Select") else { return }
        // Show the settings.json Coucou is about to write, as the GitHub build does.
        let preview: String
        do {
            preview = try HookServer.shared.previewClaudeHooksAppStore(claudeURL: claudeURL)
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
            return
        }
        let alert = NSAlert()
        alert.messageText = String(localized: "alert.hooks.title")
        alert.informativeText = String(localized: "alert.hooks.body")
        alert.accessoryView = Self.hooksPreviewView(preview)
        alert.addButton(withTitle: String(localized: "alert.hooks.button-install"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.alertStyle = .informational
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try HookServer.shared.installAndWriteClaudeHooksAppStore(claudeURL: claudeURL)
            hookNeedsUpdate = false
            statusMessage = String(localized: "status.hooks-installed-claude")
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    /// A read-only, scrollable copy of the settings.json to be written, for the alert.
    static func hooksPreviewView(_ json: String) -> NSView {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 180))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let text = NSTextView(frame: scroll.bounds)
        text.isEditable = false
        text.isSelectable = true
        text.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        text.string = json
        text.autoresizingMask = [.width]
        scroll.documentView = text
        return scroll
    }

    func uninstallHooksAppStore() {
        guard let claudeURL = pickClaudeFolder(prompt: "Select") else { return }
        do {
            try HookServer.shared.uninstallClaudeHooksAppStore(claudeURL: claudeURL)
            statusMessage = String(localized: "status.hooks-removed")
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }
    #endif

    func connectLocal(provider: ChatProvider) async {
        let rawURL = provider == .ollama ? ollamaURL : lmstudioURL
        let candidate = rawURL.isEmpty
            ? (provider == .ollama ? "http://127.0.0.1:11434" : "http://127.0.0.1:1234")
            : rawURL
        let normalised = LocalChat.normaliseURL(candidate)
        guard normalised.hasPrefix("http://") || normalised.hasPrefix("https://") else {
            statusMessage = String(localized: "status.local.url-invalid")
            return
        }
        if provider == .ollama { connectingOllama = true } else { connectingLMStudio = true }
        statusMessage = ""
        let result = await LocalChat.fetchModelsResult(baseURL: normalised)
        if provider == .ollama { connectingOllama = false } else { connectingLMStudio = false }
        let name = provider == .ollama ? "Nook IA (Local)" : "Moteur Local"
        switch result {
        case .success(let models) where models.isEmpty:
            statusMessage = String(format: String(localized: "status.local.no-models %@"), name)
        case .success(let models):
            if provider == .ollama {
                state.ollamaServerURL = normalised
                ollamaURL = normalised
                state.fetchedProviderModels[.ollama] = nil
                state.providerModelFetchError[.ollama] = nil
            } else {
                state.lmstudioServerURL = normalised
                lmstudioURL = normalised
                state.fetchedProviderModels[.lmstudio] = nil
                state.providerModelFetchError[.lmstudio] = nil
            }
            statusMessage = String(localized: "status.local.connected \(models.count)")
        case .failure:
            statusMessage = String(format: String(localized: "status.local.unreachable %1$@ %2$@"), name, normalised)
        }
    }

    func installHooks() {
        do {
            pendingHookJSON = try HookServer.shared.previewClaudeHooks()
            showDiff = true
            statusMessage = String(localized: "hooks.review-json")
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func confirmInstall() {
        do {
            try HookServer.shared.writeClaudeHooks()
            showDiff = false
            statusMessage = String(localized: "status.hooks-installed-settings")
            pendingHookJSON = ""
            hookNeedsUpdate = false
        } catch {
            statusMessage = "❌ Write error: \(error.localizedDescription)"
        }
    }

    func uninstallHooks() {
        do {
            try HookServer.shared.uninstallClaudeHooks()
            statusMessage = String(localized: "status.hooks-removed")
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    #if !APPSTORE
    func triggerGeminiPreview(install: Bool) {
        do {
            geminiPendingInstall = install
            pendingGeminiJSON = try HookServer.shared.previewGeminiHooks(install: install)
            showGeminiDiff = true
            statusMessage = String(localized: "hooks.review-json")
        } catch let e as NSError where e.domain == "CoucouNoop" {
            statusMessage = e.localizedDescription
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func confirmGeminiOp() {
        do {
            try HookServer.shared.writeGeminiHooks()
            showGeminiDiff = false
            pendingGeminiJSON = ""
            geminiHooksInstalled = geminiPendingInstall
            statusMessage = geminiPendingInstall
                ? String(localized: "status.gemini-hooks-installed")
                : String(localized: "status.gemini-hooks-removed")
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func triggerAgyPreview(install: Bool) {
        do {
            agyPendingInstall = install
            pendingAgyJSON = try HookServer.shared.previewAgyHooks(install: install)
            showAgyDiff = true
            statusMessage = String(localized: "hooks.review-json")
        } catch let e as NSError where e.domain == "CoucouNoop" {
            statusMessage = e.localizedDescription
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func confirmAgyOp() {
        do {
            try HookServer.shared.writeAgyHooks()
            showAgyDiff = false
            pendingAgyJSON = ""
            agyHooksInstalled = agyPendingInstall
            agyHookTimeout = HookServer.agyPreToolTimeout()
            statusMessage = agyPendingInstall
                ? String(localized: "status.agy-hooks-installed")
                : String(localized: "status.agy-hooks-removed")
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func triggerCodexPreview(install: Bool) {
        do {
            codexPendingInstall = install
            pendingCodexJSON = try HookServer.shared.previewCodexHooks(install: install)
            showCodexDiff = true
            statusMessage = String(localized: "hooks.review-json")
        } catch let e as NSError where e.domain == "CoucouNoop" {
            statusMessage = e.localizedDescription
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func confirmCodexOp() {
        do {
            try HookServer.shared.writeCodexHooks()
            showCodexDiff = false
            pendingCodexJSON = ""
            codexHooksInstalled = codexPendingInstall
            statusMessage = codexPendingInstall
                ? String(localized: "status.codex-hooks-installed")
                : String(localized: "status.codex-hooks-removed")
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func triggerCopilotPreview(install: Bool) {
        do {
            copilotPendingInstall = install
            pendingCopilotJSON = try HookServer.shared.previewCopilotHooks(install: install)
            showCopilotDiff = true
            statusMessage = String(localized: "hooks.review-json")
        } catch let e as NSError where e.domain == "CoucouNoop" {
            statusMessage = e.localizedDescription
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func confirmCopilotOp() {
        do {
            try HookServer.shared.writeCopilotHooks()
            showCopilotDiff = false
            pendingCopilotJSON = ""
            copilotHooksInstalled = copilotPendingInstall
            statusMessage = copilotPendingInstall
                ? String(localized: "status.copilot-hooks-installed")
                : String(localized: "status.copilot-hooks-removed")
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func triggerMusePreview(install: Bool) {
        do {
            musePendingInstall = install
            pendingMuseJSON = try HookServer.shared.previewMuseHooks(install: install)
            showMuseDiff = true
            statusMessage = String(localized: "hooks.review-json")
        } catch let e as NSError where e.domain == "CoucouNoop" {
            statusMessage = e.localizedDescription
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func confirmMuseOp() {
        do {
            try HookServer.shared.writeMuseHooks()
            showMuseDiff = false
            pendingMuseJSON = ""
            museHooksInstalled = musePendingInstall
            statusMessage = musePendingInstall
                ? String(localized: "status.muse-hooks-installed")
                : String(localized: "status.muse-hooks-removed")
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func triggerOpenCodePreview(install: Bool) {
        do {
            openCodePendingInstall = install
            pendingOpenCodeContent = try HookServer.shared.previewOpenCodePlugin(install: install)
            showOpenCodeDiff = true
            statusMessage = String(localized: "plugin.review-content")
        } catch let e as NSError where e.domain == "CoucouNoop" {
            statusMessage = e.localizedDescription
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func confirmOpenCodeOp() {
        do {
            if openCodePendingInstall {
                try HookServer.shared.writeOpenCodePlugin()
            } else {
                try HookServer.shared.removeOpenCodePlugin()
            }
            showOpenCodeDiff = false
            pendingOpenCodeContent = ""
            openCodePluginInstalled = openCodePendingInstall
            statusMessage = openCodePendingInstall
                ? String(localized: "status.opencode-plugin-installed")
                : String(localized: "status.opencode-plugin-removed")
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func triggerAmpPreview(install: Bool) {
        do {
            ampPendingInstall = install
            pendingAmpContent = try HookServer.shared.previewAmpPlugin(install: install)
            showAmpDiff = true
            statusMessage = String(localized: "plugin.review-content")
        } catch let e as NSError where e.domain == "CoucouNoop" {
            statusMessage = e.localizedDescription
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func confirmAmpOp() {
        do {
            if ampPendingInstall {
                try HookServer.shared.writeAmpPlugin()
            } else {
                try HookServer.shared.removeAmpPlugin()
            }
            showAmpDiff = false
            pendingAmpContent = ""
            ampPluginInstalled = ampPendingInstall
            statusMessage = ampPendingInstall
                ? String(localized: "status.amp-plugin-installed")
                : String(localized: "status.amp-plugin-removed")
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func triggerHermesPluginPreview(install: Bool) {
        do {
            hermesPluginPendingInstall = install
            pendingHermesPluginContent = try HookServer.shared.previewHermesPlugin(install: install)
            showHermesPluginDiff = true
            statusMessage = String(localized: "plugin.review-content")
        } catch let e as NSError where e.domain == "CoucouNoop" {
            statusMessage = e.localizedDescription
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func confirmHermesPluginOp() {
        do {
            if hermesPluginPendingInstall {
                try HookServer.shared.writeHermesPlugin()
            } else {
                try HookServer.shared.removeHermesPlugin()
            }
            showHermesPluginDiff = false
            pendingHermesPluginContent = ""
            hermesPluginInstalled = hermesPluginPendingInstall
            statusMessage = hermesPluginPendingInstall
                ? String(localized: "status.hermes-plugin-installed")
                : String(localized: "status.hermes-plugin-removed")
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func triggerHermesConfigPreview() {
        do {
            pendingHermesConfigContent = try HookServer.shared.previewHermesConfig(
                enableApprovals: hermesApprovalsEnabled,
                supportsTransport: hermesSupportsApprovals)
            showHermesConfigDiff = true
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func confirmHermesConfigOp() {
        do {
            try HookServer.shared.writeHermesConfig()
            showHermesConfigDiff = false
            pendingHermesConfigContent = ""
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func installStatusLine() {
        do {
            pendingStatusLineJSON = try HookServer.shared.previewStatusLine(install: true)
            showStatusLineDiff = true
            statusLinePendingInstall = true
            statusMessage = String(localized: "hooks.review-json")
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func uninstallStatusLine() {
        do {
            pendingStatusLineJSON = try HookServer.shared.previewStatusLine(install: false)
            showStatusLineDiff = true
            statusLinePendingInstall = false
            statusMessage = String(localized: "hooks.review-json")
        } catch {
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }

    func confirmStatusLine() {
        do {
            try HookServer.shared.writeStatusLine()
            showStatusLineDiff = false
            pendingStatusLineJSON = ""
            state.refreshPlanRelayState()
            if planTogglePending {
                state.showPlanInNotch = true
                planTogglePending = false
            }
            if !statusLinePendingInstall {
                state.showPlanInNotch = false
            }
            statusMessage = statusLinePendingInstall
                ? String(localized: "status.statusline-installed")
                : String(localized: "status.statusline-removed")
        } catch {
            planTogglePending = false
            statusMessage = "❌ \(error.localizedDescription)"
        }
    }
    #endif

    /// Pull each length into 1…60 minutes.
    func applyCoucoudoroSettings() {
        let work = CoucoudoroSettings.clampWork(coucoudoroWork)
        let rest = CoucoudoroSettings.clampRest(coucoudoroRest)
        if coucoudoroWork != work { coucoudoroWork = work }
        if coucoudoroRest != rest { coucoudoroRest = rest }
        CoucoudoroController.shared.settingsChanged()
    }

    /// One minute per step, with the current length beside the slider. Same row as the volume slider.
    func coucoudoroMinutes(_ label: String, value: Binding<Int>, bounds: ClosedRange<Int>) -> some View {
        let shown = min(max(value.wrappedValue, bounds.lowerBound), bounds.upperBound)
        let minutes = Binding<Double>(
            get: { Double(min(max(value.wrappedValue, bounds.lowerBound), bounds.upperBound)) },
            set: { value.wrappedValue = Int($0.rounded()) }
        )
        let unit = String(localized: "coucoudoro.unit", defaultValue: "min")
        return HStack(spacing: 8) {
            Text(label)
                .lineLimit(1)
            Slider(value: minutes, in: Double(bounds.lowerBound)...Double(bounds.upperBound), step: 1)
                .accessibilityLabel(Text(label))
                .accessibilityValue(Text("\(shown) \(unit)"))
            Text(verbatim: "\(shown)")
                .monospacedDigit()
                .foregroundColor(.secondary)
                .frame(minWidth: 16, alignment: .trailing)
            Text(unit)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }
        .font(.system(size: 11))
    }

    func saveIntegrations() {
        saveKey("resend-api-key",  value: resendKey)
        saveKey("resend-from",     value: resendFrom)
        saveKey("n8n-url",         value: n8nUrl)
        saveKey("n8n-api-key",     value: n8nKey)
        saveKey("vercel-token",    value: vercelToken)

        // Detect GitHub token changes before writing
        let prevGithubToken = KeychainStore.shared.get("github-token")
        saveKey("github-token", value: githubToken)
        let nextGithubToken = KeychainStore.shared.get("github-token")
        if nextGithubToken != prevGithubToken {
            AppState.shared.githubPulse = nil
            AppState.shared.githubActivity = nil
            if nextGithubToken == nil { AppState.shared.githubStats = nil }
            if nextGithubToken != nil {
                GithubPoller.shared.triggerPulseNow()
                GithubPoller.shared.refreshActivityIfStale()
            }
        }

        saveKey("stripe-api-key",     value: stripeKey)
        saveKey("calcom-api-key",     value: calcomKey)
        saveKey("notion-api-key",     value: notionKey)
        saveKey("cloudflare-api-key", value: cloudflareKey)
        UserDefaults.standard.set(keepassPath, forKey: "keepass-path")
        UserDefaults.standard.set(sshStreamHost, forKey: "ssh-stream-host")
        UserDefaults.standard.set(sshStreamCommand, forKey: "ssh-stream-command")
        UserDefaults.standard.set(sshStreamEnabled, forKey: "ssh-stream-enabled")
        NotificationCenter.default.post(name: Notification.Name("RestartSshStream"), object: nil)
        statusMessage = String(localized: "status.integrations-saved")
    }

    @ViewBuilder var markHotkeysBox: some View {
        GroupBox("Raccourcis Nook (Audio, Mots de passe, Presse-papier…)") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(MarkShortcutAction.allCases) { action in
                    let binding = hotkeys.binding(for: action)
                    HStack(spacing: 8) {
                        Toggle("", isOn: Binding(
                            get: { binding.enabled },
                            set: { hotkeys.setEnabled($0, for: action) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)

                        Image(systemName: action.icon)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .frame(width: 14)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(action.title)
                                .font(.system(size: 12, weight: .medium))
                            Text(action.subtitle)
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                        }

                        Spacer()

                        ShortcutRecorderButton(
                            flags: Binding(
                                get: { binding.modifiers },
                                set: { hotkeys.updateBinding(for: action, modifiers: $0, keyCode: binding.keyCode) }
                            ),
                            code: Binding(
                                get: { binding.keyCode },
                                set: { hotkeys.updateBinding(for: action, modifiers: binding.modifiers, keyCode: $0) }
                            )
                        )
                        .disabled(!binding.enabled)
                        .opacity(binding.enabled ? 1 : 0.45)
                    }
                }
                HStack {
                    Spacer()
                    Button("Réinitialiser Nook") {
                        hotkeys.resetDefaults()
                        statusMessage = "✓ Raccourcis Nook réinitialisés"
                    }
                    .font(.system(size: 11))
                }
            }
            .padding(6)
        }
    }

    func saveKey(_ key: String, value: String) {
        if value.isEmpty {
            KeychainStore.shared.remove(key)
        } else {
            KeychainStore.shared.set(key, value: value)
        }
    }


}
