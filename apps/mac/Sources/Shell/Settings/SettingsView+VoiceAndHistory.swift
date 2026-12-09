import SwiftUI
import AppKit

extension SettingsView {
    // MARK: - Voice section

    #if !APPSTORE
    func speakVoiceSample() {
        let en = voiceLanguage != "fr"
        let avatar = FeatureConfigManager.shared.displayAvatarName
        VoiceSpeaker.shared.speak(en ? "Hi, I'm \(avatar) on Nook. Say OK Mochi or OK Coucou whenever you need me."
                                     : "Salut, c'est \(avatar) sur Nook. Dis OK Coucou ou OK Mochi quand tu as besoin de moi.",
                                  locale: Locale(identifier: en ? "en-US" : "fr-FR"))
    }

    @ViewBuilder var voiceSection: some View {
        // Flow dictation: hold a key anywhere, speak, the words are pasted where you type.
        FlowSettingsBox()

        // Claude is Coucou's brain: no model, language or feature switches any more,
        // only the wake word, the Anthropic key it needs, and Coucou's voice.
        GroupBox(String(localized: "«\u{202F}OK Coucou\u{202F}» — voice wake word")) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(String(localized: "Enable voice command"), isOn: $voiceEngine.isEnabled)
                    .disabled(!voicePermissionsGranted && !voiceEngine.isEnabled)

                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: webKeySaved ? "checkmark.circle.fill" : "exclamationmark.circle")
                        .foregroundColor(webKeySaved ? .green : .orange)
                    Text(webKeySaved ? String(localized: "voice.setting-web-desc")
                                     : String(localized: "voice.setting-web-nokey"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .onAppear { webKeySaved = !(KeychainStore.shared.get("anthropic-api-key") ?? "").isEmpty }

                if voiceEngine.recognizerUnavailable {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                        Text("No speech recognition model available on this device. Install one in System Settings \u{2192} Keyboard \u{2192} Dictation.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if let err = voiceEngine.audioError {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.red)
                        Text("\(String(localized: "Microphone unavailable")): \(err)")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if !voicePermissionsGranted {
                    Button(String(localized: "Request permissions")) {
                        Task {
                            let ok = await VoiceSettings.requestPermissions()
                            voicePermissionsGranted = ok
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(6)
        }
            .settingsAnchor("voice.wake")
        .onAppear {
            voicePermissionsGranted = VoiceSettings.micStatus == .granted
                && VoiceSettings.speechStatus == .granted
        }

        GroupBox(String(localized: "Language")) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text(String(localized: "voice.listen-language"))
                        .frame(width: 130, alignment: .leading)
                    Picker(String(localized: "voice.listen-language"), selection: $listenLanguage) {
                        Text(String(localized: "voice.lang-auto")).tag("auto")
                        Text(verbatim: "Français").tag("fr")
                        Text(verbatim: "English").tag("en")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 260)
                }
                HStack(spacing: 10) {
                    Text(String(localized: "voice.language"))
                        .frame(width: 130, alignment: .leading)
                    Picker(String(localized: "voice.language"), selection: $voiceLanguage) {
                        Text(verbatim: "Français").tag("fr")
                        Text(verbatim: "English").tag("en")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 180)
                    .onChange(of: voiceLanguage) { _, _ in
                        // Chosen by hand: Coucou no longer offers to switch.
                        VoiceSettings.languageOfferDone = true
                        ElevenLabsTTS.shared.reset()
                    }
                }
            }
            .padding(6)
        }
            .settingsAnchor("voice.language")

        GroupBox(String(localized: "voice.tts-engine")) {
            VStack(alignment: .leading, spacing: 10) {
                Picker(String(localized: "voice.tts-engine"), selection: $ttsEngine) {
                    Text(String(localized: "voice.tts-system")).tag("system")
                    Text(verbatim: "ElevenLabs").tag("elevenlabs")
                }
                .labelsHidden()   // the box is already titled "Voice"
                .frame(maxWidth: 260)

                if ttsEngine == "elevenlabs" {
                    HStack(spacing: 6) {
                        SecureField(elevenKeySaved ? String(localized: "voice.tts-key-saved")
                                                   : String(localized: "voice.tts-key"),
                                    text: $elevenKeyDraft)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 220)
                        Button(String(localized: "Save")) {
                            let k = elevenKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            if k.isEmpty { KeychainStore.shared.remove(ElevenLabsTTS.keyName) }
                            else { KeychainStore.shared.set(ElevenLabsTTS.keyName, value: k) }
                            elevenKeyDraft = ""
                            elevenKeySaved = !k.isEmpty
                            ElevenLabsTTS.shared.reset()
                        }
                    }
                }

                Picker(String(localized: "voice.tts-gender"), selection: $elevenGender) {
                    Text(String(localized: "voice.tts-female")).tag("female")
                    Text(String(localized: "voice.tts-male")).tag("male")
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 220)
                .onChange(of: elevenGender) { _, _ in ElevenLabsTTS.shared.reset() }

                if ttsEngine == "system" {
                    HStack(spacing: 8) {
                        Text(String(localized: "voice.tts-pitch"))
                        Slider(value: elevenGender == "male" ? $pitchMale : $pitchFemale,
                               in: 0.8...1.6, step: 0.05,
                               onEditingChanged: { editing in
                                   // Released: hear the new pitch right away.
                                   if !editing { speakVoiceSample() }
                               })
                        .frame(maxWidth: 180)
                    }
                    HStack(spacing: 8) {
                        Text(String(localized: "voice.tts-speed"))
                        Slider(value: $speechRate, in: 0.7...1.5, step: 0.05,
                               onEditingChanged: { editing in
                                   // Released: hear the new speed right away.
                                   if !editing { speakVoiceSample() }
                               })
                        .frame(maxWidth: 180)
                    }
                    let current = VoiceSpeaker.macVoiceName(for: Locale(identifier: voiceLanguage == "fr" ? "fr-FR" : "en-US"),
                                                            gender: elevenGender)
                    Text(String(format: String(localized: "voice.mac-voice-current %@"), current))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Text(String(localized: "voice.mac-voices-help"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(String(localized: "voice.mac-voices-open")) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }

                Button(String(localized: "voice.tts-test")) { speakVoiceSample() }
            }
            .padding(6)
        }
            .settingsAnchor("voice.tts")
    }

    #if !APPSTORE
    func localModelStatusLabel(_ status: LocalModelStatus) -> String {
        switch status {
        case .available:            return String(localized: "voice.model-available")
        case .notMacOS26:           return String(localized: "voice.model-not-macos26")
        case .appleIntelligenceOff: return String(localized: "voice.model-ai-off")
        }
    }
    #endif

    // MARK: - Transcript history debug view (in-memory, cleared on close)

    private struct VoiceTranscriptHistoryView: View {
        @ObservedObject private var history = VoiceTranscriptHistory.shared

        var body: some View {
            if !history.entries.isEmpty {
                GroupBox(String(localized: "voice.history-title")) {
                    VStack(alignment: .leading, spacing: 8) {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 4) {
                                ForEach(history.entries) { entry in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(verbatim: entry.transcript)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundColor(.primary)
                                        Text(verbatim: "→ \(entry.intent)  [\(entry.origin.rawValue)]")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundColor(.secondary)
                                    }
                                    .padding(.vertical, 2)
                                    Divider()
                                }
                            }
                            .padding(.horizontal, 4)
                        }
                        .frame(maxHeight: 200)

                        HStack {
                            Button(String(localized: "Copy")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(history.plainText, forType: .string)
                            }
                            Button(String(localized: "Clear")) {
                                history.clear()
                            }
                            .foregroundColor(.red)
                        }
                        .padding(.top, 4)
                    }
                    .padding(6)
                }
                    .settingsAnchor("voice.history")
            }
        }
    }

    var micStatusIcon:  String { VoiceSettings.micStatus    == .granted ? "checkmark.circle.fill" : "xmark.circle.fill" }
    var micStatusColor: Color  { VoiceSettings.micStatus    == .granted ? .green : .red }
    var micStatusLabel: String {
        switch VoiceSettings.micStatus {
        case .granted:      return String(localized: "Granted")
        case .denied:       return String(localized: "Denied")
        case .undetermined: return String(localized: "Not requested")
        }
    }
    var speechStatusIcon:  String { VoiceSettings.speechStatus == .granted ? "checkmark.circle.fill" : "xmark.circle.fill" }
    var speechStatusColor: Color  { VoiceSettings.speechStatus == .granted ? .green : .red }
    var speechStatusLabel: String {
        switch VoiceSettings.speechStatus {
        case .granted:      return String(localized: "Granted")
        case .denied:       return String(localized: "Denied")
        case .undetermined: return String(localized: "Not requested")
        }
    }
    #endif


}
