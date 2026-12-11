// Nova - NovaSettingsView.swift
// Einstellungen, entrümpelt: nur, was wirkt. Gruppen: Verbindung, Weckwort, Darstellung, Gast.
// Sprache der Erkennung, Fast-Kamera, Musik und Mitschnitt stehen im Reiter Geräte, die Modelle im Reiter KI.
// Alles Weitere (alte OpenVision-Optionen) liegt eingeklappt unter "Erweitert".

import SwiftUI

struct NovaSettingsView: View {
    @EnvironmentObject var store: NovaStore
    @EnvironmentObject var settingsManager: SettingsManager
    @EnvironmentObject var glassesManager: GlassesManager
    @Environment(\.dismiss) private var dismiss
    @AppStorage("novaAppearance") private var appearance = "system"
    @AppStorage(NovaHaptics.key) private var haptics = true
    @AppStorage(FollowUpLogic.enabledKey) private var followUp = true
    @AppStorage(FollowUpLogic.secondsKey) private var followUpSeconds = FollowUpLogic.defaultSeconds
    @AppStorage(FollowUpLogic.bargeInKey) private var bargeIn = true
    @State private var checking = false

    var body: some View {
        NavigationStack {
            ZStack {
                NovaInk.page.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 12) {
                        NovaScreenTitle(title: "Einstellungen")
                        connectionCard
                        wakeCard
                        talkCard
                        displayCard
                        if store.guestSupported { guestCard }
                        advancedCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 30)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Fertig") { dismiss() } }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: Verbindung

    private var connectionCard: some View {
        NovaGlowCard(glow: store.online ? NovaGlow.mint : NovaGlow.coral, from: .topTrailing,
                     strength: store.api == nil ? 0.35 : 0.45, padding: 18) {
            HStack {
                NovaMonoLabel(text: "Verbindung zum Brain", icon: "link", color: NovaInk.text)
                Spacer()
                NovaStatusPill(text: store.api == nil ? "Fehlt" : (store.online ? "Online" : "Offline"),
                               kind: store.api == nil ? .warn : (store.online ? .ok : .bad))
            }
            Text("Adresse und Token deines Brains. Den Token findest du am PC unter Pairing, er bleibt nur hier auf dem iPhone.")
                .font(.novaSystem(size: 14)).foregroundColor(NovaInk.text.opacity(0.7)).padding(.top, 8)
            NovaField(placeholder: "https://dein-rechner.tailnet.ts.net/v1",
                      text: $settingsManager.settings.openAIBaseURL, icon: "network")
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .padding(.top, 12)
            HStack(spacing: 10) {
                Image(systemName: "key").foregroundColor(NovaInk.text2)
                SecureField("", text: $settingsManager.settings.openAIAPIKey,
                            prompt: Text("Token").foregroundColor(NovaInk.text3))
                    .foregroundColor(NovaInk.text)
                    .font(.novaSystem(size: 16))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(NovaInk.raised))
            .padding(.top, 8)
            NovaPillButton(title: "Verbindung prüfen", icon: "arrow.triangle.2.circlepath", loading: checking) {
                checking = true
                Task {
                    store.api = NovaAPI(settings: settingsManager.settings)
                    await store.refreshCore()
                    checking = false
                }
            }
            .padding(.top, 12)
            if let p = store.problem, !store.online {
                Text(p).font(.novaSystem(size: 13)).foregroundColor(NovaInk.bad).padding(.top, 8)
            }
        }
    }

    // MARK: Weckwort

    private var wakeCard: some View {
        NovaGlowCard(padding: 18) {
            NovaSettingRow(icon: "ear", title: "Auf Zuruf starten",
                           detail: "Nova wartet im Hintergrund auf das Weckwort. Die Frage kommt gleich hinterher.") {
                NovaToggle(isOn: $settingsManager.settings.wakeWordEnabled)
            }
            if settingsManager.settings.wakeWordEnabled {
                NovaField(placeholder: "Weckwort, z. B. Hey Nova", text: $settingsManager.settings.wakeWord, icon: "quote.bubble")
                    .autocorrectionDisabled()
                    .padding(.top, 10)
            }
        }
    }

    // MARK: Gespräch

    private var talkCard: some View {
        NovaGlowCard(padding: 18) {
            NovaSettingRow(icon: "bubble.left.and.bubble.right", title: "Folgefenster",
                           detail: "Nach einer Antwort hört Nova noch kurz zu. Du sprichst einfach weiter, ohne Weckwort. Bei einer Rückfrage wartet Nova länger.") {
                NovaToggle(isOn: $followUp)
            }
            if followUp {
                Text("Folgefenster (Sekunden)")
                    .font(.novaSystem(size: 14)).foregroundColor(NovaInk.text2).padding(.top, 12)
                HStack(spacing: 8) {
                    ForEach([3.0, 5.0, 8.0, 12.0], id: \.self) { s in
                        NovaChip(text: "\(Int(s))", selected: followUpSeconds == s) { followUpSeconds = s }
                            .accessibilityLabel("\(Int(s)) Sekunden")
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 6)
            }
            Divider().background(NovaInk.line).padding(.vertical, 12)
            NovaSettingRow(icon: "hand.raised", title: "Dazwischenreden",
                           detail: "Wenn du redest, während Nova spricht, hört Nova sofort auf und hört dir zu. „Stopp“ geht immer.") {
                NovaToggle(isOn: $bargeIn)
            }
        }
    }

    // MARK: Darstellung

    private var displayCard: some View {
        NovaGlowCard(padding: 18) {
            NovaSettingRow(icon: "circle.lefthalf.filled", title: "Darstellung",
                           detail: "Folgt dem iPhone oder bleibt dunkel oder hell.") { EmptyView() }
            HStack(spacing: 8) {
                NovaChip(text: "System", selected: appearance == "system") { appearance = "system" }
                NovaChip(text: "Dunkel", selected: appearance == "dark") { appearance = "dark" }
                NovaChip(text: "Hell", selected: appearance == "light") { appearance = "light" }
                Spacer(minLength: 0)
            }
            .padding(.top, 10)
            Divider().background(NovaInk.line).padding(.vertical, 12)
            NovaSettingRow(icon: "iphone.radiowaves.left.and.right", title: "Haptik",
                           detail: "Ein leichtes Tippen, wenn Nova zuhört und wenn die Antwort fertig ist.") {
                NovaToggle(isOn: $haptics)
            }
            Divider().background(NovaInk.line).padding(.vertical, 12)
            NovaSettingRow(icon: "text.bubble", title: "Text im Gespräch zeigen",
                           detail: "Zeigt, was du sagst und was Nova antwortet. Aus: nur der Zustand.") {
                NovaToggle(isOn: $settingsManager.settings.showTranscripts)
            }
        }
    }

    // MARK: Gast

    private var guestCard: some View {
        NovaGlowCard(glow: store.guestOn ? NovaGlow.rose : nil, from: .topLeading, strength: 0.45, padding: 18) {
            NovaSettingRow(icon: "person.crop.circle.badge.questionmark", title: "Gastmodus",
                           detail: store.guestOn ? "An: Dein Gedächtnis bleibt zu, nichts wird gespeichert. Auch per Sprache: „Gastmodus aus“."
                                                 : "Wenn jemand anderes die Brille trägt: Dein Gedächtnis bleibt zu.") {
                NovaToggle(isOn: Binding(get: { store.guestOn }, set: { v in Task { await store.setGuest(v) } }))
            }
        }
    }

    // MARK: Erweitert

    private var advancedCard: some View {
        NovaGlowCard(padding: 8) {
            NavigationLink { GlassesSettingsView() } label: {
                row("eyeglasses", "Brille einrichten", glassesManager.isRegistered ? "Verbunden mit Meta AI" : "Noch nicht verbunden")
            }
            Divider().background(NovaInk.line).padding(.horizontal, 12)
            NavigationLink { VoiceSettingsView() } label: {
                row("waveform", "Stimme und Ausgabe", "Wie Nova spricht")
            }
            Divider().background(NovaInk.line).padding(.horizontal, 12)
            NavigationLink { SettingsView().environmentObject(settingsManager).environmentObject(glassesManager) } label: {
                row("slider.horizontal.3", "Erweitert", "Alle Optionen von OpenVision (englisch)")
            }
            Divider().background(NovaInk.line).padding(.horizontal, 12)
            HStack {
                Text("Version").font(.novaSystem(size: 14)).foregroundColor(NovaInk.text2)
                Spacer()
                Text("\(Config.appVersion) (\(Config.buildNumber))").font(.novaSystem(size: 14)).foregroundColor(NovaInk.text2)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    private func row(_ icon: String, _ title: String, _ detail: String) -> some View {
        NovaSettingRow(icon: icon, title: title, detail: detail) {
            Image(systemName: "chevron.right").font(.novaSystem(size: 13, weight: .medium)).foregroundColor(NovaInk.text3)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}
