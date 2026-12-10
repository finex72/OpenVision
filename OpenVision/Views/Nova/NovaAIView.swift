// Nova - NovaAIView.swift
// KI: aktives Modell, Antwortstil, die eingerichteten Anbieter mit Verbrauch und Pausen.
// Nur Echtes: Anbieter erscheinen nur, wenn das Gehirn sie eingerichtet hat.

import SwiftUI

struct NovaAIView: View {
    @EnvironmentObject var store: NovaStore
    let openSheet: (NovaSheet) -> Void

    private let lengths: [(String, String, String)] = [
        ("kurz", "Kurz", "Ein bis zwei Sätze."),
        ("normal", "Normal", "So viel wie nötig, so wenig wie möglich."),
        ("ausführlich", "Ausführlich", "Mit Hintergrund und Beispielen.")
    ]

    /// Eingerichtet: bereit oder gerade pausiert (Limit erreicht).
    private var configured: [NovaProvider] {
        store.providers.filter { $0.available || $0.limitedUntil != nil }
    }

    var body: some View {
        NovaPage(title: "KI",
                 subtitle: "Die Modelle, die Nova nutzen kann. Schlüssel bleiben auf deinem Server und werden nie angezeigt.",
                 refresh: { await store.loadAI() }) {
            if store.api == nil {
                NovaGlowCard(glow: .coral, from: .topTrailing, strength: 0.5) {
                    NovaMonoLabel(text: "Gehirn verbinden", icon: "link", color: NovaInk.text)
                    Text("Ohne Adresse und Token kann die App dein Gehirn nicht fragen.")
                        .font(.system(size: 15)).foregroundColor(NovaInk.text.opacity(0.8)).padding(.top, 8)
                    NovaPillButton(title: "Einstellungen öffnen", icon: "gearshape", light: true) { openSheet(.settings) }
                        .padding(.top, 14)
                }
            }
            activeCard
            styleCard
            NovaSectionLabel(text: "Anbieter", action: "Aktualisieren") { Task { await store.loadAI() } }
            providersCard
            lockCard
        }
        .task { await store.loadAI() }
    }

    // MARK: Aktives Modell

    private var activeCard: some View {
        let name = store.defaultModel ?? ""
        let ready = !name.isEmpty
        return NovaGlowCard(glow: .violet, from: .topTrailing, strength: ready ? 0.9 : 0.35, padding: 22, minHeight: 190) {
            HStack {
                NovaMonoLabel(text: "Aktives Modell", icon: "waveform", color: NovaInk.text)
                Spacer()
                NovaStatusPill(text: ready ? "Aktiv" : "Kein Modell", kind: ready ? .ok : .bad)
            }
            Spacer(minLength: 24)
            Text(ready ? name : "Nichts bereit")
                .font(.novaLight(30))
                .tracking(-0.8)
                .foregroundColor(NovaInk.text)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
            Text(ready ? "Anbieter: \(NovaNames.provider(store.defaultProvider ?? ""))"
                       : "Das Gehirn meldet gerade keinen bereiten Anbieter.")
                .font(.system(size: 14))
                .foregroundColor(NovaInk.text.opacity(0.66))
                .padding(.top, 4)
        }
    }

    // MARK: Antwortstil

    private var styleCard: some View {
        NovaGlowCard(padding: 18) {
            NovaSettingRow(icon: "text.alignleft", title: "Antwortstil",
                           detail: lengths.first(where: { $0.0 == store.answerLength })?.2) { EmptyView() }
            HStack(spacing: 8) {
                ForEach(0..<lengths.count, id: \.self) { i in
                    let l = lengths[i]
                    NovaChip(text: l.1, selected: store.answerLength == l.0) {
                        Task { await store.setAnswerLength(l.0) }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 10)
        }
    }

    // MARK: Anbieter

    @ViewBuilder
    private var providersCard: some View {
        if configured.isEmpty {
            NovaGlowCard {
                Text(store.api == nil ? "Verbinde zuerst dein Gehirn." : "Noch keine Anbieter geladen. Zieh zum Aktualisieren nach unten.")
                    .font(.system(size: 15)).foregroundColor(NovaInk.text2)
            }
        } else {
            NovaGlowCard(padding: 6) {
                ForEach(Array(configured.enumerated()), id: \.element.id) { index, p in
                    if index > 0 { Divider().background(NovaInk.line).padding(.horizontal, 14) }
                    providerRow(p)
                }
            }
        }
    }

    private func providerRow(_ p: NovaProvider) -> some View {
        let paused = p.limitedUntil != nil
        let first = p.id == store.defaultProvider
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(NovaNames.provider(p.id))
                    .font(.system(size: 18, weight: .medium))
                    .foregroundColor(NovaInk.text)
                Spacer()
                if paused, let until = p.limitedUntil {
                    NovaStatusPill(text: "Pause bis \(Self.clock(until))", kind: .warn)
                } else {
                    NovaStatusPill(text: first ? "Aktiv" : "Bereit", kind: .ok)
                }
            }
            Text(p.paid ? "Bezahlt" : "Im Abo oder kostenlos")
                .font(.system(size: 14))
                .foregroundColor(NovaInk.text2)
            Text(usageLine(p))
                .font(.novaMono)
                .tracking(0.8)
                .foregroundColor(NovaInk.text3)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func usageLine(_ p: NovaProvider) -> String {
        var parts = ["Heute \(p.requestsToday) Anfragen", "\(Self.compact(p.tokensToday)) Tokens"]
        if p.requestsTotal > 0 { parts.append("Gesamt \(p.requestsTotal)") }
        if let ms = p.lastMs { parts.append(String(format: "Zuletzt %.1f s", Double(ms) / 1000)) }
        if let cap = p.cap, cap > 0, let spent = p.spent {
            parts.append(String(format: "%.2f von %.2f $", spent, cap))
        }
        return parts.joined(separator: " · ").uppercased()
    }

    private static func compact(_ n: Int) -> String {
        n >= 1000 ? String(format: "%.1fk", Double(n) / 1000) : "\(n)"
    }

    private static func clock(_ ts: Double) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "HH:mm"
        return f.string(from: Date(timeIntervalSince1970: ts))
    }

    // MARK: Hinweis

    private var lockCard: some View {
        NovaGlowCard(padding: 18) {
            NovaSettingRow(icon: "lock", title: "Schlüssel bleiben auf deinem Server",
                           detail: "Die App sieht nie einen Schlüssel. Weitere Anbieter richtest du am Gehirn selbst ein.") { EmptyView() }
        }
    }
}
