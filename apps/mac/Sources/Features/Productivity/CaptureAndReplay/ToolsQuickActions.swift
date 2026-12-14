import AppKit
import NaturalLanguage
import SwiftUI

// MARK: - Color Picker (NSColorSampler → HEX)

@MainActor
final class QuickToolsManager: ObservableObject {
    static let shared = QuickToolsManager()

    @Published var lastPickedHex: String? = nil
    @Published var translateInput: String = ""
    @Published var translateOutput: String = ""
    @Published var sourceLanguage: String = "Auto"
    @Published var targetLanguage: String = "Français"
    @Published var isTranslating: Bool = false
    @Published var translationEngineLabel: String = tr("Traduction Nook")

    // Push-to-Talk
    @Published var pushToTalkEnabled: Bool = UserDefaults.standard.bool(forKey: "mark.pushToTalkEnabled") {
        didSet {
            UserDefaults.standard.set(pushToTalkEnabled, forKey: "mark.pushToTalkEnabled")
            syncPushToTalkMonitor()
        }
    }
    @Published private(set) var isTalking: Bool = false

    private var pttFlagsMonitor: Any?
    private var pttLocalMonitor: Any?

    private init() {
        syncPushToTalkMonitor()
    }

    // MARK: - Color Picker

    func pickScreenColor() {
        let shouldCollapse = (AppState.shared.mode == .expanded && !AppState.shared.isPinned)
        if shouldCollapse {
            NotificationCenter.default.post(name: .islandCollapse, object: nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (shouldCollapse ? 0.16 : 0.02)) { [weak self] in
            NSColorSampler().show { [weak self] selected in
                guard let selected, let rgb = selected.usingColorSpace(.sRGB) else { return }
                let r = Int(round(rgb.redComponent * 255))
                let g = Int(round(rgb.greenComponent * 255))
                let b = Int(round(rgb.blueComponent * 255))
                let hex = String(format: "#%02X%02X%02X", r, g, b)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(hex, forType: .string)
                Task { @MainActor in
                    self?.lastPickedHex = hex
                    AudioManager.shared.showHUD(
                        icon: "eyedropper.halffull",
                        title: tr("Couleur copiée"),
                        subtitle: hex,
                        level: 1.0,
                        isMuted: false
                    )
                }
            }
        }
    }

    // MARK: - Quick Translate

    func openQuickTranslateFromPasteboard() {
        if let txt = NSPasteboard.general.string(forType: .string), !txt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            translateInput = txt
            translateNow()
        }
    }

    func translateNow() {
        let text = translateInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isTranslating = true
        let src = sourceLanguage
        let dst = targetLanguage
        let targetCode = languageCode(for: dst)
        let sourceCode = (src == "Auto") ? detectLanguageCode(for: text, targetCode: targetCode) : languageCode(for: src)

        if ArgosTranslateService.shared.isRuntimeInstalled {
            translationEngineLabel = "Nook Hors-ligne"
            Task {
                let result = await ArgosTranslateService.shared.translate(text: text, from: sourceCode, to: targetCode)
                switch result {
                case .success(let translated):
                    self.translateOutput = translated
                    self.isTranslating = false
                case .failure(let err):
                    if let apiKey = KeychainStore.shared.get("anthropic-api-key"), !apiKey.isEmpty {
                        self.translationEngineLabel = tr("Nook IA")
                        self.translateWithClaude(text: text, from: src, to: dst, apiKey: apiKey)
                    } else {
                        self.translateOutput = "Traduction : \(err.localizedDescription)"
                        self.isTranslating = false
                    }
                }
            }
            return
        }

        if let apiKey = KeychainStore.shared.get("anthropic-api-key"), !apiKey.isEmpty {
            translationEngineLabel = tr("Nook IA")
            translateWithClaude(text: text, from: src, to: dst, apiKey: apiKey)
        } else {
            translationEngineLabel = "Nook En ligne"
            translateWithMyMemory(text: text, from: src, to: dst)
        }
    }

    func swapLanguages() {
        guard sourceLanguage != "Auto" else {
            let oldTarget = targetLanguage
            targetLanguage = (oldTarget == "Français") ? "Anglais" : "Français"
            sourceLanguage = oldTarget
            return
        }
        let tmp = sourceLanguage
        sourceLanguage = targetLanguage
        targetLanguage = tmp
        if !translateOutput.isEmpty {
            translateInput = translateOutput
            translateNow()
        }
    }

    private func languageCode(for name: String) -> String {
        switch name {
        case "Français":  return "fr"
        case "Anglais":   return "en"
        case "Espagnol":  return "es"
        case "Allemand":  return "de"
        case "Italien":   return "it"
        case "Portugais": return "pt"
        case "Arabe":     return "ar"
        default:          return "en"
        }
    }

    private func detectLanguageCode(for text: String, targetCode: String) -> String {
        let rec = NLLanguageRecognizer()
        rec.processString(text)
        if let lang = rec.dominantLanguage?.rawValue {
            let short = String(lang.prefix(2))
            if short != targetCode { return short }
        }
        return (targetCode == "fr") ? "en" : "fr"
    }

    private func translateWithClaude(text: String, from src: String, to dst: String, apiKey: String) {
        guard let url = URL(string: "https://api.anthropic.com/v1/messages") else { isTranslating = false; return }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")

        let sourceHint = (src == "Auto") ? "détecte automatiquement la langue source et" : "depuis le \(src),"
        let body: [String: Any] = [
            "model": "claude-3-5-haiku-latest",
            "max_tokens": 500,
            "messages": [[
                "role": "user",
                "content": "\(sourceHint) traduis uniquement le texte suivant en \(dst) sans explication :\n\n\(text)"
            ]]
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            var out = tr("Erreur de traduction.")
            if let data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let content = (json["content"] as? [[String: Any]])?.first,
               let txt = content["text"] as? String {
                out = txt.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            Task { @MainActor in
                self?.translateOutput = out
                self?.isTranslating = false
            }
        }.resume()
    }

    private func translateWithMyMemory(text: String, from src: String, to dst: String) {
        let targetCode = languageCode(for: dst)
        let sourceCode = (src == "Auto") ? detectLanguageCode(for: text, targetCode: targetCode) : languageCode(for: src)

        var comps = URLComponents(string: "https://api.mymemory.translated.net/get")
        comps?.queryItems = [
            URLQueryItem(name: "q", value: text),
            URLQueryItem(name: "langpair", value: "\(sourceCode)|\(targetCode)")
        ]
        guard let url = comps?.url else { isTranslating = false; return }

        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            var out = "Traduction indisponible."
            if let data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let resp = json["responseData"] as? [String: Any],
               let translated = resp["translatedText"] as? String {
                out = translated.removingPercentEncoding ?? translated
            }
            Task { @MainActor in
                self?.translateOutput = out
                self?.isTranslating = false
            }
        }.resume()
    }

    // MARK: - Push-to-Talk (Hold Option+Control or Fn)

    private func syncPushToTalkMonitor() {
        if let m = pttFlagsMonitor { NSEvent.removeMonitor(m); pttFlagsMonitor = nil }
        if let m = pttLocalMonitor { NSEvent.removeMonitor(m); pttLocalMonitor = nil }
        guard pushToTalkEnabled else {
            isTalking = false
            return
        }
        // Mute mic by default when Push-to-Talk turns on
        if let mic = AudioManager.shared.defaultInputDevice, !mic.isMuted {
            AudioManager.shared.toggleDeviceMute(mic)
        }

        let handler: (NSEvent) -> Void = { [weak self] event in
            let held = event.modifierFlags.contains([.control, .option])
            Task { @MainActor in
                guard let self, self.pushToTalkEnabled else { return }
                if held != self.isTalking {
                    self.isTalking = held
                    if let mic = AudioManager.shared.defaultInputDevice {
                        if held && mic.isMuted {
                            AudioManager.shared.toggleDeviceMute(mic)
                        } else if !held && !mic.isMuted {
                            AudioManager.shared.toggleDeviceMute(mic)
                        }
                    }
                }
            }
        }
        pttFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handler)
        pttLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { ev in
            handler(ev)
            return ev
        }
    }
}

// MARK: - Quick Translate View

struct QuickTranslateView: View {
    @Environment(\.notchSize) private var notchSize
    private var narrow: Bool { notchSize != .large }
    @ObservedObject private var tools = QuickToolsManager.shared
    @ObservedObject private var argos = ArgosTranslateService.shared
    private let sourceLanguages = ["Auto", "Français", "Anglais", "Espagnol", "Allemand", "Italien", "Portugais", "Arabe"]
    private let targetLanguages = ["Français", "Anglais", "Espagnol", "Allemand", "Italien", "Portugais", "Arabe"]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if !narrow {
                Label(tr("Traduction"), systemImage: "character.book.closed.fill")
                    .font(.system(size: 13.5, weight: .bold))

                Text(argos.isRuntimeInstalled ? tr("Hors-ligne") : tr("En ligne"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(argos.isRuntimeInstalled ? Color(hex: "#22C55E") : .orange)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background((argos.isRuntimeInstalled ? Color(hex: "#22C55E") : Color.orange).opacity(0.16))
                    .clipShape(Capsule())

                Spacer()
                }

                languageSelectorMenu(selection: $tools.sourceLanguage, options: sourceLanguages)

                Button(action: { tools.swapLanguages() }) {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.secondary)
                        .frame(width: 28, height: 26)
                        .background(Color.white.opacity(0.06))
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)
                .help(tr("Inverser les langues"))

                languageSelectorMenu(selection: $tools.targetLanguage, options: targetLanguages)

                if narrow { Spacer(minLength: 0) }

                Button(action: { tools.translateNow() }) {
                    Group {
                        if narrow && !tools.isTranslating { Image(systemName: "arrow.right") } else { Text(tools.isTranslating ? "…" : tr("Traduire")) }
                    }
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Color.accentColor)
                        .foregroundColor(.white)
                        .cornerRadius(8)
                }
                .buttonStyle(.plain)
                .help(tr("Traduire"))
                .disabled(tools.isTranslating)
            }

            // One above the other when there is no room side by side.
            (narrow ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))) {
                TextEditor(text: $tools.translateInput)
                    .font(.system(size: 11.5))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(8)

                (narrow ? AnyLayout(HStackLayout(alignment: .top, spacing: 6)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))) {
                    ScrollView {
                        Text(tools.translateOutput.isEmpty ? tr("La traduction apparaîtra ici…") : tools.translateOutput)
                            .font(.system(size: 11.5))
                            .foregroundColor(tools.translateOutput.isEmpty ? .secondary : .primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    if !narrow || !tools.translateOutput.isEmpty { HStack {
                        if !narrow { Spacer() }
                        Button(action: {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(tools.translateOutput, forType: .string)
                        }) {
                            Label { if !narrow { Text(tr("Copier")) } } icon: { Image(systemName: "doc.on.doc") }
                                .font(.system(size: 10.5))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.white.opacity(0.08))
                                .cornerRadius(6)
                        }
                        .buttonStyle(.plain)
                        .disabled(tools.translateOutput.isEmpty)
                    } }
                }
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white.opacity(0.05))
                .cornerRadius(8)
            }

            // Background status strip (auto-installs silently when Translation is enabled)
            HStack(spacing: 8) {
                if argos.isInstalling {
                    ProgressView(value: argos.installProgress)
                        .frame(width: 90)
                    Text(argos.statusText)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                } else if argos.isRuntimeInstalled {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#22C55E"))
                    Text(narrow ? tr("Hors-ligne") : tr("Traduction Nook hors-ligne prête (%1$@ packs)", argos.installedPairs.count))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    Spacer()
                } else {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 11))
                        .foregroundColor(.orange)
                    Text(narrow ? tr("Préparation…") : tr("Préparation de la traduction hors-ligne…"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    Spacer()
                }
                #if !APPSTORE
                Button {
                    NotificationCenter.default.post(name: .islandCollapse, object: nil)
                    FlowHubController.shared.show(.markTranslate)
                } label: {
                    Text(tr("Ouvrir dans Hub ↗"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(MarkTheme.accent)
                }
                .buttonStyle(.plain)
                #endif
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.04))
            .cornerRadius(8)
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .onAppear {
            argos.refreshStatus()
            if FeatureConfigManager.shared.isEnabled(.translate),
               !argos.isRuntimeInstalled && !argos.isInstalling {
                argos.installRuntimeAndCorePacks(includeAllLanguages: false)
            }
            if tools.translateInput.isEmpty {
                tools.openQuickTranslateFromPasteboard()
            }
        }
    }

    private func languageSelectorMenu(selection: Binding<String>, options: [String]) -> some View {
        Menu {
            ForEach(options, id: \.self) { lang in
                Button {
                    selection.wrappedValue = lang
                } label: {
                    if selection.wrappedValue == lang {
                        Label(languageName(lang), systemImage: "checkmark")
                    } else {
                        Text(languageName(lang))
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(languageName(selection.wrappedValue))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(MarkTheme.textPrimary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundColor(MarkTheme.textSecondary)
            }
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(MarkTheme.controlSurface)
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(MarkTheme.hairline, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }
}
