// Nova - NovaVoiceHost.swift
// Unsichtbarer Anschluss der Sprachsitzung: dieselben Verbindungen wie in VoiceAgentView (Start, Sprachfreigabe,
// TTS-/Zustandswechsel), aber ohne die alte Oberfläche. Die alte Ansicht lief unsichtbar mit Dauer-Animationen
// (Hintergrund, Partikel, Kugel) und kostete Akku. Neue Verbindungen in VoiceAgentView bitte hier spiegeln.

import SwiftUI

struct NovaVoiceHost: View {
    @ObservedObject private var viewModel = VoiceAgentViewModel.shared
    @ObservedObject private var voiceCommandService = VoiceCommandService.shared
    @ObservedObject private var ttsService = TTSService.shared
    @ObservedObject private var kokoroTTS = KokoroTTSService.shared
    @ObservedObject private var grokTTS = CloudTTSService.grok
    @ObservedObject private var openAITTS = CloudTTSService.openAI
    @ObservedObject private var brainTTS = CloudTTSService.brain

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .onAppear { viewModel.onAppear() }
            .onDisappear { viewModel.onDisappear() }
            .task { await viewModel.requestSpeechAuthorization() }
            .onChange(of: ttsService.isSpeaking) { isSpeaking in
                viewModel.ttsSpeakingChanged(isSpeaking)
            }
            .onChange(of: kokoroTTS.isSpeaking) { speaking in
                viewModel.neuralSpeakingChanged(speaking)
            }
            .onChange(of: grokTTS.isSpeaking) { _, speaking in
                viewModel.neuralSpeakingChanged(speaking)
            }
            .onChange(of: openAITTS.isSpeaking) { _, speaking in
                viewModel.neuralSpeakingChanged(speaking)
            }
            .onChange(of: brainTTS.isSpeaking) { _, speaking in
                viewModel.neuralSpeakingChanged(speaking)
            }
            .onChange(of: viewModel.agentState) { newState in
                viewModel.agentStateChanged(newState)
            }
            .onChange(of: voiceCommandService.state) { newState in
                viewModel.voiceStateChanged(newState)
            }
    }
}
