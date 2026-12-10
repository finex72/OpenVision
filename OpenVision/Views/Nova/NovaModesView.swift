// Nova - NovaModesView.swift
// Karten-Raster der Modi (GET/PUT /nova/api/mode). Der aktive Modus hat ein Häkchen und einen hellen Rahmen.

import SwiftUI

struct NovaModeStyle {
    let icon: String
    let text: String
    let glow: NovaGlow

    static func of(_ mode: String) -> NovaModeStyle {
        switch mode {
        case "Assistent":
            return NovaModeStyle(icon: "sparkles", text: "Antworten, Websuche, dein Fernseher und Laptop", glow: .magenta)
        case "Interview-Übung":
            return NovaModeStyle(icon: "person.2.wave.2", text: "Probegespräche mit gesprochenem Feedback", glow: .violet)
        case "Coding":
            return NovaModeStyle(icon: "chevron.left.forwardslash.chevron.right", text: "Ein freihändiger Denkpartner für Code", glow: .mint)
        case "Übersetzer":
            return NovaModeStyle(icon: "character.bubble", text: "Übersetzt alles, was du sagst", glow: .rose)
        case "Spiel":
            return NovaModeStyle(icon: "gamecontroller", text: "Schachzug, Pokerchancen, Regelschiedsrichter", glow: .ice)
        case "Fokus":
            return NovaModeStyle(icon: "scope", text: "Antwortet nur auf Fragen, in einem Satz", glow: .violet)
        case "Kochen":
            return NovaModeStyle(icon: "frying.pan", text: "Schritt für Schritt, mit Mengen und Zeiten", glow: .coral)
        default:
            return NovaModeStyle(icon: "sparkles", text: "", glow: .magenta)
        }
    }
}

struct NovaModesView: View {
    @EnvironmentObject var store: NovaStore

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NovaPage(title: "Modi",
                 subtitle: "Wobei Nova dir hilft. Oder sag einfach „Wechsle in den Kochen-Modus“.",
                 refresh: { await store.refreshCore() }) {
            if store.modes.isEmpty {
                NovaGlowCard {
                    Text(store.problem ?? "Die Modi erscheinen, sobald Nova erreichbar ist.")
                        .font(.system(size: 15))
                        .foregroundColor(NovaInk.text2)
                }
            } else {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(store.modes, id: \.self) { m in
                        modeCard(m)
                    }
                }
            }
        }
    }

    private func modeCard(_ m: String) -> some View {
        let active = m == store.mode
        let style = NovaModeStyle.of(m)
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            Task { await store.setMode(m) }
        } label: {
            NovaGlowCard(glow: style.glow, from: active ? .topLeading : .topTrailing,
                         strength: active ? 0.85 : 0.35, selected: active, padding: 18, minHeight: 176) {
                HStack(alignment: .top) {
                    NovaIconBadge(systemName: style.icon, size: 40, background: Color.black.opacity(0.35))
                    Spacer()
                    if active {
                        ZStack {
                            Circle().fill(NovaInk.text)
                            Image(systemName: "checkmark")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(Color(novaHex: 0x0A0A0B))
                        }
                        .frame(width: 28, height: 28)
                    }
                }
                Spacer(minLength: 12)
                Text(m)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundColor(NovaInk.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(style.text)
                    .font(.system(size: 13))
                    .foregroundColor(NovaInk.text.opacity(0.62))
                    .multilineTextAlignment(.leading)
                    .padding(.top, 2)
            }
        }
        .buttonStyle(NovaPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(active ? "Aktiver Modus" : "Tippen zum Wechseln")
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
