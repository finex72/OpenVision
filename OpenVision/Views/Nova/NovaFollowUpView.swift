// Nova - NovaFollowUpView.swift
// Dezente Anzeige des Folgefensters: nach einer Antwort hört Nova noch kurz zu, ein Weckwort ist dort nicht nötig.

import SwiftUI

struct NovaFollowUpIndicator: View {
    @ObservedObject private var voice = VoiceCommandService.shared

    var body: some View {
        if let end = voice.followUpEndsAt, voice.followUpTotal > 0 {
            let total = voice.followUpTotal
            TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                let left = FollowUpLogic.remaining(endsAt: end, now: ctx.date)
                HStack(spacing: 10) {
                    Capsule().fill(NovaInk.line).frame(height: 3)
                        .overlay(alignment: .leading) {
                            GeometryReader { g in
                                Capsule().fill(NovaInk.text.opacity(0.55))
                                    .frame(width: g.size.width * CGFloat(min(1, left / total)))
                            }
                        }
                    Text("noch \(Int(left.rounded(.up))) s")
                        .font(.novaSystem(size: 13)).foregroundColor(NovaInk.text2).monospacedDigit()
                }
            }
            // Kein ständiges Vorlesen der Restzeit: eine ruhige Beschreibung genügt.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Nova hört noch kurz zu. Du brauchst kein Weckwort.")
        }
    }
}
