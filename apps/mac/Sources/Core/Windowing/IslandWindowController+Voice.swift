import AppKit
import SwiftUI

// MARK: - Voice command handling

#if !APPSTORE
extension IslandWindowController {

    /// Run the intent derived from `transcript`, show VoiceResultView, then continue conversation or collapse.
    @MainActor
    func handleVoiceCommand(_ transcript: String) async {
        let t0     = Date()
        let pills  = PillCatalog.available
        let runner = VoiceActionRunner.shared

        // Propagate recognition locale so responses are in the spoken language.
        // Answers in the answer language, whatever language I spoke.
        runner.commandLocale = VoiceSettings.answerLocale

        // ── Conversation end phrase ────────────────────────────────────────────────
        let normTranscript = WakePhrase.normalise(transcript)
        if isInConversation && TurnEndPolicy.conversationEndPhrases.contains(normTranscript) {
            VoiceTranscriptHistory.shared.record(transcript: transcript, note: "end", origin: .end)
            closeVoiceTurn()
            return
        }

        // Mochi transitions to "thinking" while we process
        AppState.shared.voiceSubState = .thinking

        // ── Claude as the brain (Settings → Voice, the user's Anthropic key) ───────
        // Every phrase goes to Claude, which acts with Coucou's tools. Only when Claude
        // can't be reached does the phrase parser below take over.
        if runner.pendingQuestion == nil, ClaudeVoiceBrain.isActive {
            if await handleWithClaude(transcript) { return }
            appendAppLog("nb.log", "[Voice] Claude unreachable, phrase parser used")
        }

        // ── Short noise / spurious activation guard (conversation mode only) ────────
        // A transcript shorter than 2 words that isn't a pill name or known command
        // is almost certainly a false activation. Silently re-listen without feedback.
        // A one-word reply to Coucou's own question ("Tana", "non", "yes" after "want the
        // details?") is expected, not noise.
        if isInConversation && runner.pendingQuestion == nil && !runner.hasWebThread {
            let normWords = normTranscript.split(separator: " ").map(String.init)
            if normWords.count < 2 {
                let isPillName = pills.contains { IntentParser.normalise($0.name) == normTranscript }
                let isKnown    = IntentParser.parse(normTranscript, pills: pills) != .unknown
                if !isPillName && !isKnown {
                    // Never log the words themselves (VOICE.md: no transcript on disk).
                    appendAppLog("nb.log", "[Voice] ignoring short spurious transcript")
                    VoiceTranscriptHistory.shared.record(transcript: transcript, note: "—", origin: .ignored)
                    closeVoiceTurn()
                    return
                }
            }
        }

        // ── Follow-up answer to a pending question ─────────────────────────────────
        if runner.pendingQuestion != nil {
            let result = await runner.handleAnswer(transcript, availablePills: pills)
            VoiceTranscriptHistory.shared.record(transcript: transcript, note: result.message, origin: .answer)
            // A question back ("What's the subject?") is not a miss: no reaction.
            if result.outcome == .failure { voiceMissReaction() }
            VoiceCaptionManager.shared.setUserLine(transcript)
            VoiceCaptionManager.shared.appendResponse(result.message)
            AppState.shared.voiceResult = result
            speakAndContinueConversation(result)
            return
        }

        // ── Multi-action: removals before additions ───────────────────────────────
        if var intents = IntentParser.parseMultiAction(transcript, pills: pills), intents.count >= 2 {
            // Sort: removals first
            intents.sort { a, b in
                let isRemoveA: Bool
                switch a {
                case .pillRemove, .pillRemoveMultiple: isRemoveA = true
                default: isRemoveA = false
                }
                let isRemoveB: Bool
                switch b {
                case .pillRemove, .pillRemoveMultiple: isRemoveB = true
                default: isRemoveB = false
                }
                return isRemoveA && !isRemoveB
            }
            VoiceTranscriptHistory.shared.record(
                transcript: transcript,
                note: intents.map { String(describing: $0) }.joined(separator: " + "),
                origin: .multi)
            var parts: [String] = []
            var anyFailure = false
            var lastSuccess: VoiceIntent? = nil
            for intent in intents {
                let r = await runner.run(intent, availablePills: pills, rawTranscript: transcript)
                parts.append(r.message)
                if case .failure = r.outcome { anyFailure = true }
                // .question in multi-action: treat as failure (no re-listen in combined flow).
                if case .question = r.outcome { anyFailure = true }
                if case .success = r.outcome { lastSuccess = intent }
            }
            if let last = lastSuccess { conversationContext.update(last) }
            let combined = VoiceActionResult(
                outcome: anyFailure ? .failure : .success,
                message: parts.joined(separator: " · ")
            )
            if anyFailure { voiceMissReaction() }
            VoiceCaptionManager.shared.setUserLine(transcript)
            VoiceCaptionManager.shared.appendResponse(combined.message)
            AppState.shared.voiceResult = combined
            speakAndContinueConversation(combined)
            return
        }

        // ── Relative context resolution ────────────────────────────────────────────
        var intent: VoiceIntent
        let transcriptOrigin: TranscriptOrigin
        if conversationContext.lastIntent != nil,
           let resolved = conversationContext.resolveRelative(transcript, pills: pills) {
            intent = resolved
            transcriptOrigin = .context
        } else {
            intent = IntentParser.parse(transcript, pills: pills)
            transcriptOrigin = .parser
        }

        // Web search on (Settings → Voice): a question no pill or service answers goes to
        // Claude with web search, and so does the reply to its own follow-up question.
        if case .unknown = intent, runner.info.webSearchEnabled, runner.info.hasWebKey,
           VoiceQuery.looksLikeQuestion(transcript) || (isInConversation && runner.hasWebThread) {
            intent = .webSearch(query: transcript)
        }
        if case .webSearch(let q) = intent, !q.isEmpty,
           runner.info.webSearchEnabled, runner.info.hasWebKey, VoiceSettings.speakEnabled {
            // A web search takes a few seconds: say so instead of going quiet.
            VoiceSpeaker.shared.onDidFinish = nil
            let wait = VoiceSettings.language == "fr" ? "Je regarde." : "Let me check."
            VoiceSpeaker.shared.speak(wait, locale: VoiceSettings.answerLocale)
        }

        // ── Single command ─────────────────────────────────────────────────────────
        let locale = VoiceSettings.answerLocale
        let tParseEnd = Date()
        let parseMs   = Int(tParseEnd.timeIntervalSince(t0) * 1000)

        // Update caption user line immediately
        VoiceCaptionManager.shared.setUserLine(transcript)

        var result = await runner.run(intent, availablePills: pills, rawTranscript: transcript)
        var effectiveIntent = intent
        VoiceTranscriptHistory.shared.record(transcript: transcript, intent: intent, origin: transcriptOrigin)

        let tActionEnd = Date()
        let actionMs   = Int(tActionEnd.timeIntervalSince(tParseEnd) * 1000)

        // Incomplete phrase ("je veux que tu ajoutes…", nothing named): ask which pill
        // and listen for it, instead of guessing or saying "pas compris".
        var askedBack = false
        if case .unknown = intent, let ask = runner.askIfIncomplete(transcript) {
            result = ask
            askedBack = true
        }

        // If unknown, try VoiceBrain (macOS 26 + Apple Intelligence) with streaming TTS.
        // (Not when Claude is the brain and just couldn't be reached: no local model then.)
        if case .unknown = intent, !askedBack, !ClaudeVoiceBrain.isActive {
            let tBrain0  = Date()
            let brainWarm = VoiceBrain.shared.isSessionReady
            var brainUsed = false

            // A stale "finished speaking" handler from the previous turn would re-open
            // the mic between two streamed sentences: drop it before streaming.
            VoiceSpeaker.shared.onDidFinish = nil

            let brain = await VoiceBrain.shared.resolveWithStreaming(
                transcript, pills: pills
            ) { sentence, hasActions in
                // When the model is acting (tool call), its text is not spoken: the real
                // outcome comes from VoiceActionRunner below ("C'est fait" must not be
                // said before the action ran, or when it failed / needs a question).
                if !hasActions { VoiceSpeaker.shared.enqueue(sentence, locale: locale) }
                VoiceCaptionManager.shared.appendResponse(sentence)
            }

            let brainMs = Int(Date().timeIntervalSince(tBrain0) * 1000)
            appendAppLog("nb.log",
                "[Voice] turn: parse=\(parseMs)ms action=\(actionMs)ms brain=\(brainMs)ms (\(brainWarm ? "warm" : "cold"))")

            if let brain {
                if !brain.intents.isEmpty {
                    // Run the actions the model asked for: removals before additions.
                    var sorted = brain.intents
                    sorted.sort { a, b in
                        let ra: Bool = { switch a { case .pillRemove, .pillRemoveMultiple: return true; default: return false } }()
                        let rb: Bool = { switch b { case .pillRemove, .pillRemoveMultiple: return true; default: return false } }()
                        return ra && !rb
                    }
                    effectiveIntent = sorted[0]
                    var parts: [String] = []
                    var anyFailure = false
                    var questionResult: VoiceActionResult? = nil
                    for bi in sorted {
                        let r = await runner.run(bi, availablePills: pills, rawTranscript: transcript)
                        parts.append(r.message)
                        switch r.outcome {
                        case .success:
                            effectiveIntent = bi
                            VoiceTranscriptHistory.shared.record(transcript: transcript, intent: bi, origin: .brain)
                        case .failure:
                            anyFailure = true
                        case .question:
                            questionResult = r
                        }
                    }
                    // Same path as a parser command below: short spoken confirmation,
                    // or the question ("laquelle j'enlève ?") with its re-listen.
                    VoiceCaptionManager.shared.clearResponse()
                    result = questionResult ?? VoiceActionResult(
                        outcome: anyFailure ? .failure : .success,
                        message: parts.joined(separator: " · "))
                } else if !brain.text.isEmpty {
                    result = VoiceActionResult(outcome: .success, message: brain.text)
                    brainUsed = true
                }
            }

            if brainUsed {
                // TTS sentences already enqueued via streaming. Enter conversation and
                // continue once the speaker queue drains.
                conversationContext.update(effectiveIntent)
                consecutiveFailures = 0
                AppState.shared.voiceResult = result
                _enterConversationAfterStreamedSpeech()
                return
            }

            appendAppLog("nb.log", "[Voice] turn: parse=\(parseMs)ms action=\(actionMs)ms brain=\(brainMs)ms (\(brainWarm ? "warm" : "cold")) — no result")
        } else {
            appendAppLog("nb.log", "[Voice] turn: parse=\(parseMs)ms action=\(actionMs)ms (parser)")
        }

        // Mid-conversation, a phrase with no command in it (talking to someone else,
        // "on s'en fout c'est"…) is dropped silently: no dizzy Mochi, no "pas compris".
        // Two in a row end the conversation.
        if case .unknown = effectiveIntent, result.outcome == .failure {
            if isInConversation {
                // Second miss (or noise while waiting for an answer): stop there.
                appendAppLog("nb.log", "[Voice] answer had no command in it, ignored")
                closeVoiceTurn()
                return
            }
            // First miss right after "OK Coucou": ask once, like a person would
            // ("Pardon, tu peux répéter ?"), then listen for the repeat.
            let again = VoiceActionResult(
                outcome: .success,
                message: VoiceActionRunner.localizedString("voice.ask-repeat", locale: runner.commandLocale))
            VoiceCaptionManager.shared.appendResponse(again.message)
            AppState.shared.voiceResult = again
            speakAndContinueConversation(again)
            return
        }

        // Mochi reaction + consecutive failure tracking
        switch result.outcome {
        case .success:
            conversationContext.update(effectiveIntent)
            consecutiveFailures = 0
        case .failure:
            voiceMissReaction()
            if isInConversation { consecutiveFailures += 1 }
        case .question:
            break   // Mochi will show listening after re-open
        }

        // After 2 consecutive failures in conversation mode: end without speaking
        if isInConversation && consecutiveFailures >= 2 {
            consecutiveFailures = 0
            endConversation(speaking: false)
            return
        }

        // Update caption with result; island stays compact (no expand).
        VoiceCaptionManager.shared.appendResponse(result.message)
        AppState.shared.voiceResult = result

        if case .question = result.outcome {
            // Speak the question aloud, then re-listen once speech finishes.
            // Give 5 s initial silence so the user has time to read/hear the question.
            let speaker = VoiceSpeaker.shared
            if VoiceSettings.speakEnabled {
                speaker.speak(result.message, locale: locale)
                speaker.onDidFinish = { [weak self] in
                    Task { @MainActor in
                        guard self != nil else { return }
                        VoiceEngine.shared.startListeningDirectly(firstWordTimeout: Self.answerWait(5.0))
                    }
                }
            } else {
                voiceResultWork?.cancel()
                voiceResultWork = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    guard self != nil else { return }
                    VoiceEngine.shared.startListeningDirectly(firstWordTimeout: Self.answerWait(5.0))
                }
            }
        } else {
            speakAndContinueConversation(result)
        }
    }

    @MainActor
    func showVoiceResult(_ result: VoiceActionResult, emote: BotEmote? = nil) {
        if let emote = emote {
            NotificationCenter.default.post(name: .triggerEmote, object: emote)
        } else if result.outcome == .failure {
            voiceMissReaction()
        }
        AppState.shared.voiceResult = result
        expand(to: .voiceResult)
        scheduleVoiceDismiss(delay: 2.0)
    }

    /// Speak the result, then stop listening — unless the answer is a question, in which
    /// case listen once for the reply. Coucou cannot tell whether I am talking to it or
    /// to someone else, so it only keeps the mic open when it asked something.
    @MainActor
    func speakAndContinueConversation(_ result: VoiceActionResult) {
        let asks = Self.isQuestion(result)
        let speaker = VoiceSpeaker.shared
        if VoiceSettings.speakEnabled {
            AppState.shared.voiceSubState = .speaking
            speaker.speak(result.message, locale: VoiceSettings.answerLocale)
            speaker.onDidFinish = { [weak self] in
                Task { @MainActor in self?.finishVoiceTurn(expectAnswer: asks) }
            }
        } else {
            // No speech: leave the caption up a moment, then finish.
            voiceResultWork?.cancel()
            let item = DispatchWorkItem { [weak self] in
                Task { @MainActor in self?.finishVoiceTurn(expectAnswer: asks) }
            }
            voiceResultWork = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
        }
    }

    /// After the on-device model's streamed answer: same rule once the speech drains.
    @MainActor
    func _enterConversationAfterStreamedSpeech() {
        let asks = Self.isQuestion(AppState.shared.voiceResult)
        let speaker = VoiceSpeaker.shared
        if speaker.isSpeaking {
            speaker.onDidFinish = { [weak self] in
                Task { @MainActor in self?.finishVoiceTurn(expectAnswer: asks) }
            }
        } else {
            finishVoiceTurn(expectAnswer: asks)
        }
    }

    /// A question Coucou asked: an explicit follow-up, or an answer ending with "?".
    static func isQuestion(_ result: VoiceActionResult?) -> Bool {
        guard let result else { return false }
        if case .question = result.outcome { return true }
        let t = result.message.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.hasSuffix("?") || t.hasSuffix("？") || t.hasSuffix("؟")
    }

    /// Listen once for the reply to Coucou's question, or close the turn.
    @MainActor
    func finishVoiceTurn(expectAnswer: Bool) {
        // First time I speak one language and Coucou answers in another: offer once to
        // answer in mine ("You're speaking French. Want me to answer in French?").
        if !expectAnswer, !ClaudeVoiceBrain.isActive, !VoiceSettings.languageOfferDone,
           let spoken = VoiceEngine.shared.speechLocale?.language.languageCode?.identifier,
           ["fr", "en"].contains(spoken), spoken != VoiceSettings.language,
           VoiceEngine.shared.isEnabled {
            VoiceSettings.languageOfferDone = true
            let offer = VoiceActionRunner.shared.offerLanguageSwitch(to: spoken)
            VoiceCaptionManager.shared.appendResponse(offer)
            let speaker = VoiceSpeaker.shared
            if VoiceSettings.speakEnabled {
                speaker.speak(offer, locale: VoiceSettings.answerLocale)
                speaker.onDidFinish = {
                    Task { @MainActor in VoiceEngine.shared.startListeningDirectly(firstWordTimeout: 5.0) }
                }
            } else {
                VoiceEngine.shared.startListeningDirectly(firstWordTimeout: 5.0)
            }
            return
        }
        // One follow-up only: the reply to a question closes the turn after it is handled
        // (unless that reply leads to another question, e.g. "which one do I remove?").
        if expectAnswer && VoiceEngine.shared.isEnabled {
            isInConversation = true
            if !ClaudeVoiceBrain.isActive { VoiceBrain.shared.beginConversation() }
            if AppState.shared.soundEnabled { SoundEngine.shared.play("tick") }
            AppState.shared.voiceSubState = .listening
            VoiceEngine.shared.startConversationTurn(firstWordTimeout: Self.answerWait(8.0))
        } else {
            closeVoiceTurn()
        }
    }

    /// One turn with Claude: caption, spoken answer, and a re-listen when Claude asked
    /// something (its answer ends with "?"). False when Claude couldn't be reached.
    @MainActor
    func handleWithClaude(_ transcript: String) async -> Bool {
        VoiceCaptionManager.shared.setUserLine(transcript)
        // A stale "finished speaking" handler must not reopen the mic during the wait.
        VoiceSpeaker.shared.onDidFinish = nil
        let t0 = Date()
        guard let reply = await ClaudeVoiceBrain.shared.respond(to: transcript), !reply.failed else {
            return false
        }
        appendAppLog("nb.log", "[Voice] Claude turn \(Int(Date().timeIntervalSince(t0) * 1000)) ms\(reply.acted ? ", acted" : "")")
        let fr = VoiceSettings.language == "fr"
        let text = reply.text.isEmpty ? (fr ? "C'est fait." : "Done.") : reply.text
        VoiceTranscriptHistory.shared.record(transcript: transcript, note: text, origin: .brain)
        consecutiveFailures = 0
        if reply.acted { NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.happy) }
        VoiceCaptionManager.shared.appendResponse(text)
        let result = VoiceActionResult(outcome: .success, message: text)
        AppState.shared.voiceResult = result
        speakAndContinueConversation(result)
        return true
    }

    /// A file dropped on the notch while the voice email card is open: it becomes the
    /// attachment, and Coucou says so.
    @MainActor
    func attachToVoiceMailCard(_ url: URL) {
        // Not listening any more: Coucou's own "attached" must not come back as a turn.
        VoiceEngine.shared.cancelListening()
        if isInConversation || AppState.shared.voiceActive { closeVoiceTurn() }
        let state = AppState.shared
        state.fileDragOver = false
        state.droppedFile = DroppedFile(url: url, name: url.lastPathComponent)
        NotificationCenter.default.post(name: .botGulp, object: nil)
        NotificationCenter.default.post(name: .botMorphTo, object: CGFloat(0))
        NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.happy)
        if state.soundEnabled { SoundEngine.shared.play("approve") }
        fsm.openedExternally()
        expand(to: .mail)
        let fr = VoiceSettings.language == "fr"
        let text = fr ? "\(url.lastPathComponent) est en pièce jointe. Tu n'as plus qu'à cliquer sur Envoyer."
                      : "\(url.lastPathComponent) is attached. Just click Send."
        if VoiceSettings.speakEnabled {
            VoiceSpeaker.shared.onDidFinish = nil
            VoiceSpeaker.shared.speak(text, locale: VoiceSettings.answerLocale)
        }
    }

    /// A voice command that failed: a small "huh?" from Mochi. Not .botDizzy, which is the
    /// slap reaction and opened the "Too many hits at once" card in the middle of a mail.
    @MainActor
    func voiceMissReaction() {
        NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.surprised)
    }

    /// Seconds to wait for the first word of a reply: longer while Coucou waits for a
    /// file, since finding it in Finder and dragging it takes a moment.
    @MainActor
    static func answerWait(_ normal: TimeInterval) -> TimeInterval {
        VoiceActionRunner.shared.isWaitingForAttachment ? 20.0 : normal
    }

    /// A file dropped on the notch while Coucou asked for an attachment: stop listening,
    /// a little gulp, then the filled-in mail card and Coucou says so.
    @MainActor
    func attachVoiceMailFile(_ url: URL) async {
        VoiceEngine.shared.cancelListening()
        let state = AppState.shared
        state.fileDragOver = false
        NotificationCenter.default.post(name: .botGulp, object: nil)
        NotificationCenter.default.post(name: .botMorphTo, object: CGFloat(0))
        NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.happy)
        if state.soundEnabled { SoundEngine.shared.play("approve") }
        let result = await VoiceActionRunner.shared.attachDroppedFile(url)
        VoiceCaptionManager.shared.appendResponse(result.message)
        state.voiceResult = result
        speakAndContinueConversation(result)
    }

    /// Stop listening and let the island settle. The context (last action, model session)
    /// stays 90 s so a new "OK Coucou, et Stripe aussi" still understands "aussi".
    @MainActor
    func closeVoiceTurn() {
        isInConversation = false
        consecutiveFailures = 0
        hasSpokenPasCompris = false
        VoiceEngine.shared.endConversation()
        VoiceCaptionManager.shared.endConversation()
        scheduleVoiceDismiss(delay: 0.3)
        voiceContextExpiry?.cancel()
        let expiry = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.conversationContext.reset()
                VoiceActionRunner.shared.resetWebThread()
                ClaudeVoiceBrain.shared.reset()
                VoiceBrain.shared.endConversation()
            }
        }
        voiceContextExpiry = expiry
        DispatchQueue.main.asyncAfter(deadline: .now() + 90, execute: expiry)
    }

    /// Kept for the paths that still call it (collapse, end phrase): close and forget.
    @MainActor
    func endConversation(speaking: Bool) {
        closeVoiceTurn()
    }

    @MainActor
    func scheduleVoiceDismiss(delay: TimeInterval) {
        voiceResultWork?.cancel()
        VoiceCaptionManager.shared.hide(after: delay)
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // Mochi winks as the exchange ends — but only when the sub-state is still .speaking
            // (not if voiceActive was already cleared by a collapse).
            if AppState.shared.voiceActive {
                NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.wink)
            }
            AppState.shared.voiceSubState = .none
            AppState.shared.voiceResult = nil
            AppState.shared.voiceActive = false
            if AppState.shared.voiceMailDraft != nil {
                // The voice email card stays open until I click Send or Cancel.
                self.fsm.openedExternally()
                self.expand(to: .mail)
                return
            }
            // If the island is already expanded (user opened it during voice): stay open.
            guard self.fsm.state != .home else { return }
            // Reset view before collapsing so shouldIgnoreWake never sees a stale .voiceResult.
            AppState.shared.view = self.defaultView()
            self.fsm.voiceFinished()
        }
        voiceResultWork = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
}
#endif
