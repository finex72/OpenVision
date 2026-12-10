// Nova - VoiceAgentViewModel+Shared.swift
// Eine gemeinsame Instanz, damit Nova-Home die vorhandene Sprachsitzung starten und stoppen kann.
// VoiceAgentView benutzt dieselbe Instanz und bleibt die einzige Stelle, die die Dienste verdrahtet.

import Foundation

extension VoiceAgentViewModel {
    static let shared = VoiceAgentViewModel()
}
