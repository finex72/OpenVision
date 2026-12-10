// Nova - NovaLive.swift
// Beobachtbarer Zustand für die Oberfläche: aktuelle Phase (nur bei Änderung neu zeichnen), laufendes Werkzeug
// und die letzte Ergebnis-Karte. Die Sprachsitzung selbst bleibt unberührt; wir lesen nur mit.

import SwiftUI
import Combine

@MainActor
final class NovaToolEvents: ObservableObject {
    static let shared = NovaToolEvents()

    @Published private(set) var runningTool: String?
    @Published private(set) var card: NovaToolCard?

    func began(_ name: String) { runningTool = name }

    func finished(_ name: String, card newCard: NovaToolCard) {
        if runningTool == name { runningTool = nil }
        card = newCard
    }

    /// Karte weg, wenn sie fertig oder zu alt ist (Timer: bis kurz nach dem Klingeln).
    func expire(now: Date = Date()) {
        guard let c = card else { return }
        let limit = c.endsAt?.addingTimeInterval(10) ?? c.createdAt.addingTimeInterval(25)
        if now > limit { card = nil }
    }

    func dismiss() { card = nil }

    // Aufrufe aus dem Werkzeug-Register (läuft nicht auf dem Hauptthread).
    nonisolated static func began(tool name: String) {
        Task { @MainActor in NovaToolEvents.shared.began(name) }
    }

    nonisolated static func finished(tool name: String, args: [String: Any], result: String?) {
        let built = NovaToolCards.make(name: name, args: args, result: result)
        Task { @MainActor in NovaToolEvents.shared.finished(name, card: built) }
    }
}

@MainActor
final class NovaLive: ObservableObject {
    static let shared = NovaLive()

    @Published private(set) var phase: NovaPhase = .standby
    private var bag = Set<AnyCancellable>()

    private init() {
        let vm = VoiceAgentViewModel.shared
        let voice = VoiceCommandService.shared
        let tools = NovaToolEvents.shared
        Publishers.CombineLatest4(vm.$agentState, voice.$state, voice.$isListening, tools.$runningTool)
            .map { agent, voiceState, listening, tool in
                NovaPhaseLogic.phase(agent: agent, capturing: voiceState == .listening, listening: listening,
                                     wakeWordEnabled: SettingsManager.shared.settings.wakeWordEnabled, tool: tool)
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] p in self?.phase = p }
            .store(in: &bag)
    }
}

/// Leichte Rückmeldung, abschaltbar (Einstellungen > Darstellung).
enum NovaHaptics {
    static let key = "novaHaptics"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    static func play(_ e: NovaHapticEvent) {
        guard enabled else { return }
        switch e {
        case .listeningStart: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .replyEnd: UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        }
    }
}
