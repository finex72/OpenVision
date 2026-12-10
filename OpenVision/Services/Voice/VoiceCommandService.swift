// OpenVision - VoiceCommandService.swift
// Wake word detection and voice command capture using Apple Speech Recognition

import Foundation
import Speech
import AVFoundation

/// Voice command service with wake word detection
///
/// Features:
/// - Wake word detection ("Ok Vision")
/// - Command capture after wake word
/// - Silence detection to end command
/// - Conversation mode (follow-ups without wake word)
/// - Barge-in support
@MainActor
final class VoiceCommandService: ObservableObject {
    // MARK: - Singleton

    static let shared = VoiceCommandService()

    // MARK: - Published State

    @Published var state: ListeningState = .idle
    @Published var isListening: Bool = false
    @Published var currentTranscription: String = ""
    @Published var authorizationStatus: SFSpeechRecognizerAuthorizationStatus = .notDetermined

    // MARK: - Listening State

    enum ListeningState: Equatable {
        /// Waiting for wake word
        case idle

        /// Wake word detected, capturing command
        case listening

        /// In conversation mode, waiting for follow-up
        case conversationMode

        /// Processing captured command
        case processing
    }

    // MARK: - Configuration

    var wakeWord: String {
        SettingsManager.shared.settings.wakeWord
    }

    var isWakeWordEnabled: Bool {
        SettingsManager.shared.settings.wakeWordEnabled
    }

    var playActivationSound: Bool {
        SettingsManager.shared.settings.playActivationSound
    }

    // MARK: - Callbacks

    /// Called when wake word is detected
    var onWakeWordDetected: (() -> Void)?

    /// Called when the user says a stop phrase ("stop", "ok vision stop") during TTS/processing.
    /// The app should halt everything and go quiet; the recognizer is reset to wake-word idle here.
    var onStopCommand: (() -> Void)?

    /// Called when a command is captured
    var onCommandCaptured: ((String) -> Void)?

    /// Called when user interrupts (barge-in)
    var onInterruption: (() -> Void)?

    /// Called when conversation mode times out (no speech detected)
    var onConversationTimeout: (() -> Void)?

    // MARK: - Barge-in Control

    /// When true, barge-in detection is paused (e.g., during TTS playback)
    var isBargeInPaused: Bool = false

    /// Returns true if TTS is currently playing (allows wake word to interrupt)
    var shouldAllowInterrupt: (() -> Bool)?

    // MARK: - Speech Recognition

    /// Recognition language chosen in the Nova tab (UserDefaults "speechLocale", default de-DE).
    private var storedRecognizer: SFSpeechRecognizer?
    private var storedRecognizerID = ""
    private var speechRecognizer: SFSpeechRecognizer? {
        let id = UserDefaults.standard.string(forKey: "speechLocale") ?? "de-DE"
        if storedRecognizer == nil || storedRecognizerID != id {
            // hi-IN etc. may be unsupported on a device: fall back to German instead of a dead mic.
            storedRecognizer = SFSpeechRecognizer(locale: Locale(identifier: id))
                ?? SFSpeechRecognizer(locale: Locale(identifier: "de-DE"))
            storedRecognizerID = id
        }
        return storedRecognizer
    }
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    /// Identity of the CURRENT recognition task. A canceled SFSpeechRecognitionTask still delivers
    /// dying callbacks (stale partials, an empty final, a "canceled" error). Without this guard
    /// those zombie callbacks are indistinguishable from the live recognizer ending — each
    /// restart's own corpse then scheduled the next restart, tearing the recognizer down every
    /// second and chopping user speech into unrecognizable fragments (commands never transcribed).
    /// Every (re)start bumps the generation; callbacks from older generations are dropped.
    private var recognitionGeneration = 0

    // MARK: - Audio Engine

    private var audioEngine: AVAudioEngine?

    /// Throttle for the wake-word auto-restart. On some audio routes (notably the glasses'
    /// Bluetooth HFP mic) the recognizer finalizes immediately, and restarting with no delay
    /// spins a tight infinite loop that freezes the app. We coalesce restarts to at most one
    /// every `minRestartInterval`.
    private var lastRecognizerRestart = Date.distantPast
    private var wakeWordRestartScheduled = false
    private let minRestartInterval: TimeInterval = 0.6

    // MARK: - Timers

    private var silenceTimer: Timer?
    private var commandTimeoutTimer: Timer?
    private var conversationTimeoutTimer: Timer?
    private var wakeWordCooldownActive: Bool = false

    // MARK: - Voice activity detection

    /// Acoustic end-of-speech detection. When available it replaces the transcript-timing silence
    /// timer, which could never tell "still talking" from "done" — see SpeechActivityDetector.
    private let speechDetector = SpeechActivityDetector()

    /// True while VAD currently hears speech (so a wake word that arrives AFTER the user already
    /// finished the sentence can commit at once instead of waiting for the 10 s command timeout).
    private var vadSpeaking = false

    /// Audio of the current turn (16 kHz mono) for the Brain-Whisper transcription.
    private let recorder = UtteranceRecorder()

    /// True while a Brain-Whisper request for this turn is in flight.
    private var brainBusy = false

    /// Set when the wake word started a turn; the view model consumes it in `startSession` so it
    /// neither restarts the recognizer nor drops the rest of the sentence ("Hey Nova, wie ist das Wetter?").
    private var wakeCarry = false
    /// True when the wake word arrived together with (part of) the question; no chime then.
    private(set) var wakeHadCommand = false

    func consumeWakeCarry() -> Bool {
        defer { wakeCarry = false }
        return wakeCarry
    }

    /// True once VAD has told us speech stopped and we're waiting out `Constants.Voice
    /// .vadCommitGrace` before committing the turn. Cleared if speech resumes.
    private var vadCommitPending = false

    /// Tracks if user has started speaking in this turn
    private var hasSpokenThisTurn: Bool = false

    // MARK: - Audio Feedback

    private var activationSound: AVAudioPlayer?

    // MARK: - Initialization

    private init() {
        setupActivationSound()
        setupSpeechDetector()
    }

    /// Wire VAD events and load the model. The model load is async and may fail (no assets, older
    /// device); until/unless it succeeds `speechDetector.isAvailable` stays false and end-of-turn
    /// silently keeps using the transcript-timing timer.
    private func setupSpeechDetector() {
        speechDetector.onSpeechStart = { [weak self] in
            guard let self else { return }
            // Speech resumed — whatever pause we were counting out was mid-sentence, not the end.
            self.vadSpeaking = true
            self.vadCommitPending = false
            self.silenceTimer?.invalidate()
            self.silenceTimer = nil
        }
        speechDetector.onSpeechEnd = { [weak self] in
            self?.vadSpeaking = false
            self?.handleSpeechEnded()
        }
        Task { await speechDetector.start() }
    }

    /// VAD says the mic went quiet. This is the signal the old timer was only ever approximating,
    /// so the wait after it can be short: Silero has already absorbed ~0.75s of hysteresis, and
    /// speech resuming cancels this via `onSpeechStart`.
    private func handleSpeechEnded(grace: TimeInterval = Constants.Voice.vadCommitGrace) {
        // Only the command-capture states commit a turn; idle/processing ignore end-of-speech.
        guard state == .listening || state == .conversationMode else { return }
        guard hasSpokenThisTurn, !currentTranscription.isEmpty else {
            // VAD heard speech but Apple produced (almost) nothing: ask the Brain's Whisper.
            if currentTranscription.count < 3, recorder.liveSeconds >= 1.0 {
                transcribeWithBrain(apple: "", fromIdleSilence: true)
            }
            return
        }

        print("[VoiceCommand] VAD end-of-speech → committing in \(grace)s: '\(currentTranscription)'")
        // Turn latency starts counting from the moment the user actually stopped talking.
        MetricsCollector.shared.markSpeechEnd()
        vadCommitPending = true
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(
            withTimeInterval: grace, repeats: false
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.vadCommitPending else { return }
                self.vadCommitPending = false
                self.handleSilenceTimeout()
            }
        }
    }

    // MARK: - Authorization

    /// Request speech recognition authorization
    func requestAuthorization() async -> Bool {
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                Task { @MainActor in
                    self.authorizationStatus = status
                    continuation.resume(returning: status == .authorized)
                }
            }
        }
    }

    // MARK: - Start/Stop

    /// While true, the mic belongs to something else (meeting notes) and `startListening` does
    /// nothing. Every other restart path already requires `isListening`, so this one guard keeps
    /// the wake-word listener off until whoever suspended it calls `resume`.
    private(set) var isSuspended = false

    /// Stop listening and keep it stopped, whoever asks to start it, until `resume()`.
    func suspend() {
        isSuspended = true
        stopListening()
    }

    func resume() {
        isSuspended = false
    }

    /// Start listening for wake word or commands
    func startListening() throws {
        guard authorizationStatus == .authorized else {
            throw VoiceCommandError.notAuthorized
        }

        guard !isListening else { return }
        guard !isSuspended else {
            print("[VoiceCommand] Suspended (meeting notes own the mic) — not starting")
            return
        }

        // Setup audio engine
        audioEngine = AVAudioEngine()

        guard let audioEngine = audioEngine else {
            throw VoiceCommandError.audioEngineUnavailable
        }

        // Create recognition request
        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()

        guard let recognitionRequest = recognitionRequest else {
            throw VoiceCommandError.requestCreationFailed
        }

        configureRecognitionRequest(recognitionRequest)

        // Get input node
        let inputNode = audioEngine.inputNode
        inputNode.removeTap(onBus: 0) // defensive: never install over an existing tap
        let recordingFormat = inputNode.outputFormat(forBus: 0)

        // Guard against an invalid input format. This happens when the mic is unavailable —
        // most commonly while the user is on a phone/FaceTime call, where the input route
        // reports 0 Hz / 0 channels. Installing a tap with that format throws (SIGABRT),
        // so bail gracefully instead of crashing.
        guard recordingFormat.sampleRate > 0, recordingFormat.channelCount > 0 else {
            print("[VoiceCommand] Input unavailable (format \(recordingFormat.sampleRate)Hz/\(recordingFormat.channelCount)ch) — mic likely in use by a call. Skipping listen.")
            self.recognitionRequest = nil
            self.audioEngine = nil
            throw VoiceCommandError.audioEngineUnavailable
        }

        // Install tap — wrapped so an AVAudioEngine NSException (mic busy / bad route, e.g.
        // during a phone call) fails gracefully instead of aborting the process.
        //
        // The block runs on the Core Audio render thread, so it must stay allocation-light and
        // must not touch main-actor state. `feed` only converts + buffers, handing full chunks to
        // the detector's own consumer (see SpeechActivityDetector's threading note).
        let detector = speechDetector
        let recorder = self.recorder
        if let reason = OVCatchException({
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { buffer, _ in
                recognitionRequest.append(buffer)
                detector.feed(buffer)
                recorder.feed(buffer)
            }
        }) {
            print("[VoiceCommand] installTap failed: \(reason)")
            self.recognitionRequest = nil
            self.audioEngine = nil
            throw VoiceCommandError.audioEngineUnavailable
        }

        // Start audio engine first (before recognition task)
        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            print("[VoiceCommand] Failed to start audio engine: \(error)")
            // Clean up
            audioEngine.inputNode.removeTap(onBus: 0)
            self.recognitionRequest = nil
            self.audioEngine = nil
            throw VoiceCommandError.audioEngineUnavailable
        }

        // Start recognition task after audio engine is running
        recognitionGeneration += 1
        let generation = recognitionGeneration
        recognitionTask = speechRecognizer?.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            Task { @MainActor in
                guard let self, generation == self.recognitionGeneration else { return }  // zombie task
                self.handleRecognitionResult(result: result, error: error)
                self.restartIfRecognizerEnded(result: result, error: error)
            }
        }

        isListening = true
        state = isWakeWordEnabled ? .idle : .listening
        print("[VoiceCommand] Started listening - audio engine running")
    }

    /// Prime the recognizer for the wake phrase and short-phrase detection. `contextualStrings`
    /// biases recognition toward "Hey Nova" (plus names from Nova's memory), which is the single
    /// biggest factor in reliably hearing the wake word over the low-quality glasses
    /// Bluetooth-HFP mic (8 kHz). `.search` (short phrase) beats `.dictation` for a quick wake
    /// word + command. On-device only when the recognizer supports it for the chosen language.
    private func configureRecognitionRequest(_ request: SFSpeechAudioBufferRecognitionRequest) {
        request.shouldReportPartialResults = true
        if speechRecognizer?.supportsOnDeviceRecognition == true { request.requiresOnDeviceRecognition = true }
        request.taskHint = .search
        request.contextualStrings = WakeWordLogic.contextualStrings(
            wakeWord: wakeWord,
            memoryWords: UserDefaults.standard.stringArray(forKey: "novaContextWords") ?? [])
    }

    /// SFSpeechRecognizer stops after ~1 minute or when it emits a final result / errors. While
    /// idling for the wake word that would silently kill listening ("responds once in a while"),
    /// so restart a fresh recognizer whenever the task ends and we're still meant to be listening.
    private func restartIfRecognizerEnded(result: SFSpeechRecognitionResult?, error: Error?) {
        let ended = (error != nil) || (result?.isFinal ?? false)
        // Idle (wake-word) AND conversation mode both rely on an always-running recognizer with no
        // other flow to revive it. Restricting this to `.idle` caused a deaf-mic race: an empty
        // final result arriving while still in conversationMode skipped the restart here, then the
        // conversation timeout returned to idle with a dead recognizer — and every "Ok Vision"
        // after that hit silence. (`.listening`/`.processing` are excluded on purpose: their
        // restarts are owned by handleCommandComplete / the TTS flow.)
        let needsAlwaysOnRecognizer = (state == .idle && isWakeWordEnabled) || state == .conversationMode
        guard ended, isListening, needsAlwaysOnRecognizer else { return }
        if let error { print("[VoiceCommand] Recognizer ended (\(error.localizedDescription)) — will relaunch listener") }
        scheduleWakeWordRestart()
    }

    /// Relaunch the wake-word recognizer, but never more than once per `minRestartInterval`.
    /// If the recognizer keeps ending immediately (e.g. a flaky Bluetooth HFP mic), this makes it
    /// retry ~1×/second instead of spinning thousands of times a second and freezing the app.
    private func scheduleWakeWordRestart() {
        guard !wakeWordRestartScheduled else { return }   // coalesce a burst of "ended" callbacks
        wakeWordRestartScheduled = true
        let delay = max(0, minRestartInterval - Date().timeIntervalSince(lastRecognizerRestart))
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.wakeWordRestartScheduled = false
            // Same states as restartIfRecognizerEnded: idle wake-word listening or conversation
            // mode. The state may legitimately have flipped between scheduling and firing (e.g.
            // conversationMode → timeout → idle); both still need a live recognizer.
            let stillNeedsRecognizer = (self.state == .idle && self.isWakeWordEnabled)
                || self.state == .conversationMode
            guard self.isListening, stillNeedsRecognizer else { return }
            self.lastRecognizerRestart = Date()
            self.restartRecognition()
        }
    }

    /// Stop listening
    func stopListening() {
        recognitionGeneration += 1   // orphan any in-flight callbacks from the dying task
        recognitionTask?.cancel()
        recognitionTask = nil

        recognitionRequest?.endAudio()
        recognitionRequest = nil

        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil

        // The tap is gone, so no more audio reaches VAD; drop buffered samples and any pending
        // commit so a restart begins clean.
        speechDetector.reset()
        recorder.clear()
        vadCommitPending = false

        silenceTimer?.invalidate()
        silenceTimer = nil
        commandTimeoutTimer?.invalidate()
        commandTimeoutTimer = nil
        conversationTimeoutTimer?.invalidate()
        conversationTimeoutTimer = nil

        isListening = false
        state = .idle
        currentTranscription = ""
        hasSpokenThisTurn = false
        print("[VoiceCommand] Stopped listening")
    }

    /// Enter conversation mode (no wake word needed for follow-ups)
    func enterConversationMode() {
        // Restart recognition to clear accumulated transcription
        restartRecognition()
        recorder.markTurnStart(preroll: 0)

        state = .conversationMode
        hasSpokenThisTurn = false
        currentTranscription = ""

        // Start conversation timeout (exits if no speech for 4 seconds)
        startConversationTimeout()

        print("[VoiceCommand] Entered conversation mode")
    }

    /// Restart speech recognition to clear buffer
    private func restartRecognition() {
        guard isListening else { return }

        // Stop current recognition. Bump the generation FIRST so the canceled task's dying
        // callbacks (delivered async) are orphaned immediately, not just once the new task exists.
        recognitionGeneration += 1
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil

        // Remove tap and stop engine briefly
        audioEngine?.inputNode.removeTap(onBus: 0)

        // Create new recognition request
        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let recognitionRequest = recognitionRequest else { return }

        configureRecognitionRequest(recognitionRequest)

        // Reinstall tap
        guard let audioEngine = audioEngine else { return }

        // The glasses camera's Bluetooth route change can silently STOP the running engine (the
        // recognizer then looks alive but hears nothing). Revive the same engine instead of tearing
        // it down — a rebuild would force a fresh HFP/SCO negotiation the glasses can't service
        // right after streaming, leaving the mic deaf. This mirrors OpenGlasses' persistent engine.
        if !audioEngine.isRunning {
            audioEngine.prepare()
            do {
                try audioEngine.start()
                print("[VoiceCommand] Engine had stopped (route change) — restarted in place")
            } catch {
                print("[VoiceCommand] Engine restart failed: \(error)")
            }
        }

        let inputNode = audioEngine.inputNode
        inputNode.removeTap(onBus: 0) // defensive: never install over an existing tap
        let recordingFormat = inputNode.outputFormat(forBus: 0)

        // Skip if the mic is unavailable (e.g. on a call) — installing a tap with a
        // 0 Hz / 0 channel format throws.
        guard recordingFormat.sampleRate > 0, recordingFormat.channelCount > 0 else {
            print("[VoiceCommand] Input unavailable on reinstall — skipping tap")
            self.recognitionRequest = nil
            return
        }

        // Reinstall may follow a route change (phone mic <-> glasses HFP), so the detector's
        // cached converter is built for the OLD format and would emit garbage — drop it.
        speechDetector.reset()
        self.recorder.resetConverter()
        let detector = speechDetector
        let recorder = self.recorder
        if let reason = OVCatchException({
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { buffer, _ in
                recognitionRequest.append(buffer)
                detector.feed(buffer)
                recorder.feed(buffer)
            }
        }) {
            print("[VoiceCommand] installTap (reinstall) failed: \(reason)")
            self.recognitionRequest = nil
            return
        }

        // Start new recognition task
        recognitionGeneration += 1
        let generation = recognitionGeneration
        recognitionTask = speechRecognizer?.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            Task { @MainActor in
                guard let self, generation == self.recognitionGeneration else { return }  // zombie task
                self.handleRecognitionResult(result: result, error: error)
                self.restartIfRecognizerEnded(result: result, error: error)
            }
        }

        print("[VoiceCommand] Restarted recognition (cleared buffer)")
        // Restart churn is the proxy for recognizer health: a high rate here is what shreds
        // transcripts into fragments like "53258 Okay Vision".
        MetricsCollector.shared.count("recognition_restart")
    }

    /// Exit conversation mode
    func exitConversationMode() {
        state = isWakeWordEnabled ? .idle : .listening
        vadCommitPending = false
        silenceTimer?.invalidate()
        silenceTimer = nil
        conversationTimeoutTimer?.invalidate()
        conversationTimeoutTimer = nil
        hasSpokenThisTurn = false
        // Don't trust the recognizer to still be alive here: if it emitted its final result while
        // we were still in conversationMode, no restart fired and idle would sit deaf to the wake
        // word. Relaunch unconditionally — this also clears any stale transcript buffer.
        restartRecognition()
        print("[VoiceCommand] Exited conversation mode")
    }

    /// Start conversation timeout (auto-exit after silence)
    private func startConversationTimeout() {
        conversationTimeoutTimer?.invalidate()
        conversationTimeoutTimer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.handleConversationTimeout()
            }
        }
    }

    /// Handle conversation timeout - exit if user hasn't spoken
    private func handleConversationTimeout() {
        guard state == .conversationMode else { return }

        if hasSpokenThisTurn {
            // User spoke, wait for them to finish (silence timer handles this)
            print("[VoiceCommand] User is speaking, extending conversation")
        } else {
            // No speech detected, exit conversation mode
            print("[VoiceCommand] Conversation timeout - no speech detected")
            exitConversationMode()
            onConversationTimeout?()
        }
    }

    // MARK: - Recognition Handling

    /// Handle recognition result
    private func handleRecognitionResult(result: SFSpeechRecognitionResult?, error: Error?) {
        // Guard: must be actively listening
        guard isListening else {
            print("[VoiceCommand] Ignoring result - not listening")
            return
        }

        guard let result = result else {
            if let error = error {
                let errorMsg = error.localizedDescription
                // Ignore common non-critical errors
                if !errorMsg.contains("No speech detected") && !errorMsg.contains("canceled") {
                    print("[VoiceCommand] Recognition error: \(error)")
                }
            }
            return
        }

        let transcription = result.bestTranscription.formattedString
        print("[VoiceCommand] 🎤 heard(\(state)): \"\(transcription)\"")

        switch state {
        case .idle:
            currentTranscription = transcription
            // Check for wake word. Whatever follows it in the SAME transcript is the question:
            // it is carried over, the recognizer is NOT restarted.
            if let match = wakeMatch(in: transcription) {
                handleWakeWordDetected(carried: match.rest)
                if result.isFinal {
                    if !match.rest.isEmpty {
                        handleCommandComplete(match.rest)
                    } else {
                        restartRecognition()   // this task just ended; keep capturing the question
                    }
                }
            }

        case .listening, .conversationMode:
            // Strip a leading wake word ("Hey Nova, ..."), keep the rest of the sentence.
            let command = WakeWordLogic.strippingWakeWord(
                transcription, extraPhrases: legacyWakePhrases)
            currentTranscription = command

            // Local stop while Nova talks or thinks: no Brain round trip, no wake word needed.
            if (shouldAllowInterrupt?() ?? false), WakeWordLogic.isStopCommand(transcription) {
                fireStop()
                return
            }

            // Mark that user has started speaking
            if command.count > 3 {
                hasSpokenThisTurn = true
                // Cancel conversation timeout since user is speaking
                conversationTimeoutTimer?.invalidate()
            }

            // Reset silence timer on new speech
            resetSilenceTimer()

            // Check for command completion
            if result.isFinal && !command.isEmpty {
                handleCommandComplete(command)
            }

        case .processing:
            // Check for wake word to interrupt TTS (e.g., "ok vision stop")
            let allowInterrupt = shouldAllowInterrupt?() ?? false

            // "Stopp" / "Nova stopp" during TTS or thinking → FULL STOP, handled locally. Reset
            // recognition to clear the buffer, or the stale transcript would re-match on every
            // partial result and churn listening/processing forever.
            if allowInterrupt && isStopPhrase(transcription) {
                fireStop()
                return
            }

            // The at-start requirement is ECHO defense: while a reply plays, the mic transcribes
            // the reply's own audio, and a wake word mid-buffer is suspect. But during THINKING
            // no reply audio exists — everything in the buffer is the user — and requiring the
            // wake word first discarded genuine interrupts whenever the user led with natural
            // preamble ("hey, ...ok vision, new question"): the log showed eight detections, all
            // dropped. isBargeInPaused is true exactly while either engine is audible, so it is
            // the precise boundary between the two regimes.
            if allowInterrupt && detectWakeWord(in: transcription, bypassCooldown: true)
                && (wakeWordAtStart(transcription) || !isBargeInPaused) {
                // A BARE "Ok Vision" with nothing after it, mid-reply, is almost always the mic
                // hallucinating the wake word from the reply audio the speaker is playing (echo) —
                // NOT a deliberate interrupt. Real interrupts carry a follow-up ("Ok Vision, what
                // about Mars?"). Require that command; otherwise ignore and let the reply finish.
                // (To simply silence a reply, "Ok Vision stop" is handled by the stop-phrase branch
                // above.)
                let command = extractCommandAfterWakeWord(transcription)
                guard !command.isEmpty else { return }

                print("[VoiceCommand] Wake word + command during TTS - interrupting: '\(command)'")

                // Notify to stop TTS immediately
                wakeHadCommand = true   // no chime over a question that is already being said
                recorder.markTurnStart(preroll: 2.5)
                onWakeWordDetected?()

                // Switch to listening mode - like xmeta's isCapturingCommand = true
                state = .listening
                currentTranscription = command
                hasSpokenThisTurn = true

                // Start silence timer to wait for user to finish speaking
                resetSilenceTimer()

                // If result is already final, process it
                if result.isFinal {
                    print("[VoiceCommand] Result is final, processing command immediately")
                    handleCommandComplete(command)
                }
                return
            }

            // NOTE: no naive "any speech" barge-in here. detectSpeechStart is just `count > 3`, so
            // during the processing→speaking window it fired on our OWN audio — the command echo
            // (before TTS starts, when isBargeInPaused is still false) and the reply the mic hears
            // back — flipping the UI to "Listening" mid-reply and tearing the session down. Deliberate
            // interruption is handled above: "Ok Vision …" (wake word at start) or a stop phrase.
        }
    }

    /// Stop phrase ("Stopp", "Halt", "Ruhe", "Nova stopp", "Ok Vision stop"). While Nova speaks the mic
    /// also hears the reply, so a stop word at the very end of the transcript counts too.
    private func isStopPhrase(_ text: String) -> Bool {
        WakeWordLogic.isStopCommand(text, tailMode: true)
    }

    /// Halt output and go quiet; clears the recognizer buffer.
    private func fireStop() {
        print("[VoiceCommand] Stop phrase — halting locally")
        MetricsCollector.shared.count("stop_local")
        onStopCommand?()
        currentTranscription = ""
        hasSpokenThisTurn = false
        vadCommitPending = false
        silenceTimer?.invalidate(); silenceTimer = nil
        state = isWakeWordEnabled ? .idle : .listening
        restartRecognition()
    }

    /// Phrases besides the Nova forms that wake the assistant: the configured phrase and the old name.
    private var legacyWakePhrases: [String] {
        [wakeWord, "ok vision", "okay vision", "hey vision"].filter { !$0.isEmpty }
    }

    private func wakeMatch(in text: String, bypassCooldown: Bool = false) -> WakeWordLogic.Match? {
        guard bypassCooldown || !wakeWordCooldownActive else { return nil }
        let match = WakeWordLogic.match(text, extraPhrases: legacyWakePhrases)
        if match != nil { print("[VoiceCommand] Detected wake word in: '\(text)'") }
        return match
    }

    /// True when a wake-word variation sits at (or very near) the START of the transcript — i.e. a
    /// deliberate "Hey Nova …" barge-in. During TTS the mic also hears the reply itself, so a
    /// wake word buried mid-sentence is treated as echo.
    private func wakeWordAtStart(_ text: String) -> Bool {
        (WakeWordLogic.match(text, extraPhrases: legacyWakePhrases)?.tokenStart ?? 99) <= 2
    }

    /// Detect wake word in transcription
    private func detectWakeWord(in text: String, bypassCooldown: Bool = false) -> Bool {
        wakeMatch(in: text, bypassCooldown: bypassCooldown) != nil
    }

    /// Extract command text after wake word
    private func extractCommandAfterWakeWord(_ text: String) -> String {
        WakeWordLogic.match(text, extraPhrases: legacyWakePhrases)?.rest ?? ""
    }

    /// Handle wake word detection. `carried` is whatever was said after the wake word in the same
    /// transcript; it becomes the start of the command so the question needs no second attempt.
    private func handleWakeWordDetected(carried: String = "") {
        print("[VoiceCommand] Wake word detected! carried: '\(carried)'")
        MetricsCollector.shared.count("wake_word_detected")

        // Activate cooldown
        wakeWordCooldownActive = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Constants.Voice.wakeWordCooldown) { [weak self] in
            self?.wakeWordCooldownActive = false
        }

        wakeCarry = true
        wakeHadCommand = !carried.isEmpty

        // Play activation sound (not over a question that is already being spoken)
        if playActivationSound && carried.isEmpty {
            playActivation()
        }

        // Transition to listening; keep the audio since "Hey Nova" for Brain-Whisper.
        state = .listening
        currentTranscription = carried
        hasSpokenThisTurn = carried.count > 3
        recorder.markTurnStart(preroll: 2.5)

        // Start command timeout
        startCommandTimeout()

        if hasSpokenThisTurn {
            conversationTimeoutTimer?.invalidate()
            if speechDetector.isAvailable {
                // The user may have finished the sentence before the partial result arrived.
                if !vadSpeaking { handleSpeechEnded(grace: Constants.Voice.vadCommitGrace + 0.4) }
            } else {
                resetSilenceTimer()
            }
        }

        onWakeWordDetected?()
    }

    /// Handle command complete
    private func handleCommandComplete(_ text: String) {
        // Remove wake word from beginning
        let command = WakeWordLogic.strippingWakeWord(text, extraPhrases: legacyWakePhrases)
        let engineIsBrain = UserDefaults.standard.string(forKey: "speechEngine") == "brain"

        // Brain-Whisper: chosen in settings, or automatic when Apple's result is (nearly) empty.
        if (engineIsBrain || command.count < 3), recorder.liveSeconds >= 0.7, NovaAPI(settings: SettingsManager.shared.settings) != nil {
            transcribeWithBrain(apple: command, fromIdleSilence: false)
            return
        }

        finishCommand(command, restart: true)
    }

    /// Send the turn's audio to the Brain (`/nova/api/transcribe`). With `fromIdleSilence` Apple heard
    /// nothing, so the state is left untouched unless Whisper returns text. Falls back to Apple's text.
    private func transcribeWithBrain(apple: String, fromIdleSilence: Bool) {
        guard !brainBusy, let api = NovaAPI(settings: SettingsManager.shared.settings) else {
            if !fromIdleSilence { finishCommand(apple, restart: true) }
            return
        }
        let before = state
        let wav = recorder.wavData()
        guard wav.count > 44 else {
            if !fromIdleSilence { finishCommand(apple, restart: true) }
            return
        }
        brainBusy = true
        let language = WakeWordLogic.whisperLanguage(UserDefaults.standard.string(forKey: "speechLocale") ?? "de-DE")
        let hint = WakeWordLogic.contextualStrings(
            wakeWord: wakeWord, memoryWords: UserDefaults.standard.stringArray(forKey: "novaContextWords") ?? [])
            .joined(separator: ", ")

        if !fromIdleSilence {
            // Committed: hold the turn and clear Apple's buffer so the stale words can't re-trigger.
            state = .processing
            silenceTimer?.invalidate()
            commandTimeoutTimer?.invalidate()
            vadCommitPending = false
            currentTranscription = ""
            restartRecognition()
        }

        Task { @MainActor [weak self] in
            let heard = await api.transcribe(wav: wav, language: language, hint: hint)
            guard let self else { return }
            self.brainBusy = false
            let text = WakeWordLogic.strippingWakeWord(heard ?? "", extraPhrases: self.legacyWakePhrases)
            if fromIdleSilence {
                guard self.state == before, text.count >= 2 else {
                    self.recorder.markTurnStart(preroll: 0)
                    return
                }
                print("[VoiceCommand] Brain-Whisper filled in for Apple: '\(text)'")
                MetricsCollector.shared.count("brain_transcribe_fallback")
                self.finishCommand(text, restart: true)
            } else {
                // A stop phrase (or anything else) may have left .processing meanwhile: drop it then.
                guard self.state == .processing else { return }
                MetricsCollector.shared.count("brain_transcribe")
                self.finishCommand(text.isEmpty ? apple : text, restart: false)
            }
        }
    }

    /// Hand a finished command to the app.
    private func finishCommand(_ command: String, restart: Bool) {
        guard !command.isEmpty else {
            if state == .processing { state = isWakeWordEnabled ? .idle : .listening }
            return
        }

        print("[VoiceCommand] Command captured: \(command)")
        MetricsCollector.shared.count("command_captured")

        state = .processing
        silenceTimer?.invalidate()
        commandTimeoutTimer?.invalidate()
        // Turn is committed; a late VAD speech-end must not fire a second commit.
        vadCommitPending = false

        // Clear transcription to prevent re-sending the same command
        currentTranscription = ""

        // Reset the recognizer's OWN buffer too. `currentTranscription = ""` only clears our copy;
        // the live SFSpeechRecognitionResult keeps accumulating the whole utterance. Without this,
        // the captured command lingers in the buffer during TTS, and a single misheard wake word
        // from the reply audio / ambient would false-fire the wake-word interrupt.
        if restart { restartRecognition() }

        onCommandCaptured?(command)
    }

    /// Handle barge-in (user interrupts AI)
    private func handleBargeIn() {
        print("[VoiceCommand] Barge-in detected")
        state = .listening
        onInterruption?()
    }

    /// Detect if user started speaking
    private func detectSpeechStart(in text: String) -> Bool {
        return text.count > 3 // Simple heuristic
    }

    // MARK: - Timers

    /// Reset the transcript-timing silence timer — the FALLBACK end-of-turn path.
    ///
    /// When VAD is available the turn is committed from `onSpeechEnd` instead, and this does
    /// nothing: re-arming here on every partial result would fight the VAD commit, and the long
    /// timeout would silently win whenever a partial happened to land during the grace window.
    ///
    /// Without VAD we keep the historical behaviour. The timeout stays deliberately long because
    /// this signal measures "no new transcript for N seconds", NOT silence — SFSpeechRecognizer
    /// emits partials in bursts with ~1s gaps mid-sentence, so anything short cuts the user off.
    private func resetSilenceTimer() {
        guard !speechDetector.isAvailable else { return }
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: Constants.Voice.silenceTimeout, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.handleSilenceTimeout()
            }
        }
    }

    /// Handle silence timeout
    private func handleSilenceTimeout() {
        guard state == .listening || state == .conversationMode else { return }

        // Covers the no-VAD fallback path; idempotent, so it's a no-op when VAD already marked it.
        MetricsCollector.shared.markSpeechEnd()

        if !currentTranscription.isEmpty {
            handleCommandComplete(currentTranscription)
        } else if state == .conversationMode {
            exitConversationMode()
        }
    }

    /// Start command timeout
    private func startCommandTimeout() {
        commandTimeoutTimer?.invalidate()
        commandTimeoutTimer = Timer.scheduledTimer(withTimeInterval: Constants.Voice.commandTimeout, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.handleCommandTimeout()
            }
        }
    }

    /// Handle command timeout
    private func handleCommandTimeout() {
        guard state == .listening else { return }

        print("[VoiceCommand] Command timeout")

        if !currentTranscription.isEmpty {
            handleCommandComplete(currentTranscription)
        } else {
            state = .idle
            currentTranscription = ""
        }
    }

    // MARK: - Audio Feedback

    /// Setup activation sound
    private func setupActivationSound() {
        if let soundURL = Bundle.main.url(forResource: "activation_chime", withExtension: "wav") {
            activationSound = try? AVAudioPlayer(contentsOf: soundURL)
            activationSound?.prepareToPlay()
        }
    }

    /// Play activation sound
    private func playActivation() {
        activationSound?.currentTime = 0
        activationSound?.play()
    }
}

// MARK: - Errors

enum VoiceCommandError: LocalizedError {
    case notAuthorized
    case audioEngineUnavailable
    case requestCreationFailed

    var errorDescription: String? {
        switch self {
        case .notAuthorized: return "Speech recognition not authorized"
        case .audioEngineUnavailable: return "Audio engine unavailable"
        case .requestCreationFailed: return "Failed to create speech recognition request"
        }
    }
}


// MARK: - Wake word logic (pure, unit-tested in WakeWordLogicTests)

enum WakeWordLogic {

    struct Match: Equatable {
        /// Index of the first token of the wake phrase in the transcript.
        let tokenStart: Int
        /// Everything said after the wake phrase, leading punctuation removed ("" if nothing).
        let rest: String
    }

    private struct Token {
        let text: String            // lowercased, diacritics folded
        let range: Range<String.Index>
    }

    /// Words that may precede the name ("Hey Nova", "Hallo Nova", "Ok Nova").
    static let prefixes: Set<String> = ["hey", "hallo", "hi", "hej", "ey", "ok", "okay", "okey", "hello", "yo", "hallochen"]

    /// The name and the ways Apple's recognizer tends to mishear it. A whitelist, not fuzzy
    /// matching: close words like "Nora" or "Nova" in other languages must not wake Nova.
    static let nameForms: Set<String> = ["nova", "noba", "nowa", "nofa", "novo", "nove", "nuva", "noffa", "novva", "nowah", "novah", "nover"]

    /// Two-token mishearings ("no va", "no wa").
    private static let splitNameForms: Set<String> = ["no va", "no wa", "no ba", "know va", "no fa"]

    private static let stopWords: Set<String> = ["stopp", "stop", "halt", "ruhe", "genug", "abbrechen",
                                                  "still", "silence", "quiet", "enough", "cancel"]
    private static let strongStopWords: Set<String> = ["stopp", "stop"]
    private static let stopPhrases = ["sei still", "sei ruhig", "be quiet", "shut up", "das reicht", "hor auf",
                                      "stop talking", "stop it", "halt den mund", "nicht mehr reden"]

    // MARK: Tokens

    static func fold(_ s: String) -> String {
        s.folding(options: .diacriticInsensitive, locale: nil).lowercased()
    }

    private static func tokenize(_ s: String) -> [Token] {
        var tokens: [Token] = []
        var start: String.Index?
        var i = s.startIndex
        while i < s.endIndex {
            if s[i].isLetter || s[i].isNumber {
                if start == nil { start = i }
            } else if let st = start {
                tokens.append(Token(text: fold(String(s[st..<i])), range: st..<i))
                start = nil
            }
            i = s.index(after: i)
        }
        if let st = start { tokens.append(Token(text: fold(String(s[st..<s.endIndex])), range: st..<s.endIndex)) }
        return tokens
    }

    /// "heynova" as one token.
    private static func isAttachedForm(_ t: String) -> Bool {
        prefixes.contains { p in t.hasPrefix(p) && nameForms.contains(String(t.dropFirst(p.count))) }
    }

    // MARK: Wake word

    /// Finds the wake phrase ("Hey Nova", "Hallo Nova", a bare "Nova" in the first words, Nova
    /// mishearings, plus `extraPhrases`) and returns the rest of the sentence after it.
    static func match(_ text: String, extraPhrases: [String] = []) -> Match? {
        let tokens = tokenize(text)
        guard !tokens.isEmpty else { return nil }
        let extras = extraPhrases.map { tokenize($0).map(\.text) }.filter { !$0.isEmpty }
        var best: (start: Int, end: Int)?
        func consider(_ s: Int, _ e: Int) {
            if best == nil || s < best!.start { best = (s, e) }
        }
        for i in tokens.indices {
            let t = tokens[i].text
            let prefixBefore = i > 0 && prefixes.contains(tokens[i - 1].text)
            if nameForms.contains(t), prefixBefore || i < 3 {
                consider(prefixBefore ? i - 1 : i, i + 1)
            } else if isAttachedForm(t) {
                consider(i, i + 1)
            } else if i + 1 < tokens.count, splitNameForms.contains(t + " " + tokens[i + 1].text), prefixBefore || i < 3 {
                consider(prefixBefore ? i - 1 : i, i + 2)
            }
            for p in extras where i + p.count <= tokens.count {
                if (0..<p.count).allSatisfy({ tokens[i + $0].text == p[$0] }) { consider(i, i + p.count) }
            }
        }
        guard let hit = best else { return nil }
        let tail = String(text[tokens[hit.end - 1].range.upperBound...])
        let rest = String(tail.drop(while: { $0.isWhitespace || ",.:;!-–—…".contains($0) }))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Match(tokenStart: hit.start, rest: rest)
    }

    /// The command without a wake phrase at the start of the transcript. A name in the middle of a
    /// sentence ("wie ist Nova gestern") is left alone.
    static func strippingWakeWord(_ text: String, extraPhrases: [String] = []) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let m = match(trimmed, extraPhrases: extraPhrases), m.tokenStart <= 1 { return m.rest }
        return trimmed
    }

    // MARK: Stop

    /// "Stopp", "Halt", "Ruhe", "Stop" (alone, at most two words), "Nova stopp", "Sei still".
    /// `tailMode`: while Nova speaks the mic also hears the reply, so a final "Stopp" after a
    /// long transcript counts too. "Stop video/stream" is a live-video command, not this.
    static func isStopCommand(_ text: String, tailMode: Bool = false) -> Bool {
        let words = tokenize(text).map(\.text)
        guard !words.isEmpty, !words.contains("video"), !words.contains("stream") else { return false }
        if words.count <= 2, words.contains(where: stopWords.contains) { return true }
        if words.count <= 4, stopPhraseHit(words.joined(separator: " ")) { return true }
        if let m = match(text) {
            let rest = tokenize(m.rest).map(\.text)
            if rest.count <= 2, rest.contains(where: stopWords.contains) { return true }
            if rest.count <= 4, stopPhraseHit(rest.joined(separator: " ")) { return true }
        }
        if tailMode, let last = words.last, strongStopWords.contains(last) { return true }
        return false
    }

    private static func stopPhraseHit(_ joined: String) -> Bool {
        stopPhrases.contains { joined.contains($0) }
    }

    // MARK: Recognizer hints

    /// Phrases that bias Apple's recognizer: the name, the wake phrase, names from Nova's memory.
    static func contextualStrings(wakeWord: String, memoryWords: [String]) -> [String] {
        var phrases = ["Nova", "Hey Nova", "Hallo Nova", "Ok Nova", "Stopp Nova"]
        if !wakeWord.isEmpty { phrases.insert(wakeWord, at: 0) }
        phrases += memoryWords.prefix(60)
        var seen = Set<String>()
        return phrases.filter { seen.insert($0.lowercased()).inserted }
    }

    /// Capitalised words (names, places) from memory facts, for `contextualStrings`.
    static func contextWords(fromFacts facts: [String]) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for fact in facts {
            let words = fact.split(whereSeparator: { !$0.isLetter && $0 != "-" }).map(String.init)
            for (i, w) in words.enumerated() where i > 0 && w.count >= 3 && w.first?.isUppercase == true {
                if seen.insert(w.lowercased()).inserted { out.append(w) }
            }
        }
        return out
    }

    /// "de-DE" → "de", "hi-IN" → "hi"; "" lets Whisper detect the language.
    static func whisperLanguage(_ locale: String) -> String {
        let code = locale.split(separator: "-").first.map { String($0).lowercased() } ?? ""
        return ["de", "en", "hi"].contains(code) ? code : ""
    }
}

// MARK: - Utterance recorder (for Brain-Whisper)

/// Keeps the last 30 s of mic audio as 16 kHz mono Int16, so a turn can be sent to the Brain's
/// Whisper. `feed` runs on the Core Audio render thread: everything is behind one lock.
final class UtteranceRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Int16] = []
    private var turnStart = 0      // first sample of the turn (incl. pre-roll)
    private var liveStart = 0      // first sample after the turn began (no pre-roll)
    private var converter: AVAudioConverter?
    private var converterInput: AVAudioFormat?
    private let maxSamples = 16_000 * 30
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)

    /// Seconds recorded since the turn began, without the pre-roll.
    var liveSeconds: Double {
        lock.lock(); defer { lock.unlock() }
        return Double(max(0, samples.count - liveStart)) / 16_000
    }

    func markTurnStart(preroll: Double) {
        lock.lock(); defer { lock.unlock() }
        liveStart = samples.count
        turnStart = max(0, samples.count - Int(preroll * 16_000))
    }

    func resetConverter() {
        lock.lock(); converter = nil; converterInput = nil; lock.unlock()
    }

    func clear() {
        lock.lock(); samples.removeAll(); turnStart = 0; liveStart = 0; lock.unlock()
    }

    func feed(_ buffer: AVAudioPCMBuffer) {
        guard let target, buffer.frameLength > 0 else { return }
        lock.lock()
        if converterInput != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
            converterInput = buffer.format
        }
        let conv = converter
        lock.unlock()
        guard let conv else { return }

        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var consumed = false
        var error: NSError?
        conv.convert(to: out, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, out.frameLength > 0, let channel = out.floatChannelData?[0] else { return }
        let ints = (0..<Int(out.frameLength)).map { i -> Int16 in
            Int16(max(-1, min(1, channel[i])) * Float(Int16.max))
        }

        lock.lock()
        samples.append(contentsOf: ints)
        if samples.count > maxSamples {
            let drop = samples.count - maxSamples
            samples.removeFirst(drop)
            turnStart = max(0, turnStart - drop)
            liveStart = max(0, liveStart - drop)
        }
        lock.unlock()
    }

    /// The turn as a WAV file (16 kHz, mono, 16 bit); header only when nothing was recorded.
    func wavData() -> Data {
        lock.lock()
        let slice = Array(samples[min(turnStart, samples.count)...])
        lock.unlock()
        return Self.wav(from: slice)
    }

    static func wav(from pcm: [Int16], sampleRate: Int = 16_000) -> Data {
        func le32(_ v: Int) -> [UInt8] { (0..<4).map { UInt8((v >> ($0 * 8)) & 0xFF) } }
        func le16(_ v: Int) -> [UInt8] { (0..<2).map { UInt8((v >> ($0 * 8)) & 0xFF) } }
        let dataSize = pcm.count * 2
        var d = Data()
        d.append(contentsOf: Array("RIFF".utf8)); d.append(contentsOf: le32(36 + dataSize))
        d.append(contentsOf: Array("WAVEfmt ".utf8)); d.append(contentsOf: le32(16))
        d.append(contentsOf: le16(1)); d.append(contentsOf: le16(1))
        d.append(contentsOf: le32(sampleRate)); d.append(contentsOf: le32(sampleRate * 2))
        d.append(contentsOf: le16(2)); d.append(contentsOf: le16(16))
        d.append(contentsOf: Array("data".utf8)); d.append(contentsOf: le32(dataSize))
        pcm.withUnsafeBytes { d.append(contentsOf: $0) }   // iOS is little-endian, like WAV
        return d
    }
}
