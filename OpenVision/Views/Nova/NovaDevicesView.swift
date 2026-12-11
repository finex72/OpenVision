// Nova - NovaDevicesView.swift
// Geräte: Brille (mit kleinem Fast-Kamera-Schalter), Fernseher, Laptop, Sprache der Erkennung, Mitschnitt.

import SwiftUI

struct NovaRemoteButton {
    let icon: String
    let label: String
    let tool: String
    let args: [String: Any]
}

struct NovaDevicesView: View {
    private static let tvButtons: [NovaRemoteButton] = [
        NovaRemoteButton(icon: "power", label: "Ein", tool: "tv", args: ["action": "turn_on"]),
        NovaRemoteButton(icon: "poweroff", label: "Aus", tool: "tv", args: ["action": "turn_off"]),
        NovaRemoteButton(icon: "speaker.minus", label: "Leiser", tool: "tv", args: ["action": "volume_down", "times": 3]),
        NovaRemoteButton(icon: "speaker.plus", label: "Lauter", tool: "tv", args: ["action": "volume_up", "times": 3])
    ]
    private static let laptopButtons: [NovaRemoteButton] = [
        NovaRemoteButton(icon: "playpause", label: "Pause", tool: "laptop_control", args: ["action": "play_pause"]),
        NovaRemoteButton(icon: "speaker.minus", label: "Leiser", tool: "laptop_control", args: ["action": "volume_down", "times": 3]),
        NovaRemoteButton(icon: "speaker.plus", label: "Lauter", tool: "laptop_control", args: ["action": "volume_up", "times": 3]),
        NovaRemoteButton(icon: "lock", label: "Sperren", tool: "laptop_control", args: ["action": "lock_screen"])
    ]

    @EnvironmentObject var store: NovaStore
    @EnvironmentObject var settingsManager: SettingsManager
    @EnvironmentObject var glassesManager: GlassesManager
    @AppStorage("speechLocale") private var speechLocale = "de-DE"
    @AppStorage(MusicTool.shortcutKey) private var musicShortcut = ""
    @AppStorage(SpeechTempo.key) private var speechTempo = 1.0

    let openSheet: (NovaSheet) -> Void

    @State private var registering = false
    @State private var registerError: String?
    @State private var showMore = false
    @State private var confirmDeleteAll = false

    private var glassesConnected: Bool { glassesManager.isRegistered && glassesManager.connectedDeviceCount > 0 }

    var body: some View {
        NovaPage(title: "Geräte", subtitle: "Deine Brille, dein Fernseher, dein Laptop und das Gehirn, mit dem sie alle reden.",
                 refresh: { await store.loadDevices() }) {
            wakeCard
            glassesCard
            remoteCard(id: "tv", title: "Fernseher", icon: "tv", glow: .violet, from: .topTrailing,
                       detail: "Android-TV, Apps, Lautstärke und HDMI-Geräte.", controls: Self.tvButtons)
            remoteCard(id: "laptop", title: "Laptop", icon: "laptopcomputer", glow: .rose, from: .bottomLeading,
                       detail: "Läuft auf dem Rechner, auf dem dein Gehirn läuft.", controls: Self.laptopButtons)
            languageCard
            voiceCard
            musicCard
            mitschnittCard
            moreCard
        }
        .task {
            await store.loadDevices()
        }
        .onChange(of: settingsManager.settings.fastCameraEnabled) { _, on in
            Task { await store.syncFastCamera(on, settingsManager.settings.fastCameraInterval) }
        }
        .onChange(of: settingsManager.settings.fastCameraInterval) { _, v in
            Task { await store.syncFastCamera(settingsManager.settings.fastCameraEnabled, v) }
        }
        .confirmationDialog("Den ganzen Mitschnitt löschen?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("Alles löschen", role: .destructive) { Task { await store.deleteMitschnitt("all=true") } }
            Button("Abbrechen", role: .cancel) {}
        }
    }

    // MARK: Start per Zuruf

    private var wakeCard: some View {
        NovaGlowCard(padding: 18) {
            NovaSettingRow(icon: "ear", title: "Auf Zuruf starten",
                           detail: "Brille auf, „\(settingsManager.settings.wakeWord)“ sagen. Kein Tippen nötig.") {
                NovaToggle(isOn: $settingsManager.settings.wakeWordEnabled)
            }
        }
    }

    // MARK: Brille

    private var glassesCard: some View {
        NovaGlowCard(glow: .mint, from: .topLeading, strength: glassesConnected ? 0.7 : 0.3, padding: 20) {
            HStack(alignment: .top) {
                NovaIconBadge(systemName: "eyeglasses", background: NovaInk.veil(0.35))
                Spacer()
                NovaStatusPill(text: glassesConnected ? "Verbunden" : (glassesManager.isRegistered ? "Nicht verbunden" : "Nicht eingerichtet"),
                               kind: glassesConnected ? .ok : (glassesManager.isRegistered ? .warn : .off))
            }
            Text("Brille")
                .font(.novaLight(30))
                .tracking(-0.8)
                .foregroundColor(NovaInk.text)
                .padding(.top, 14)
            Text(glassesConnected ? "Mikrofon und Kamera laufen über die Meta-AI-App."
                                  : "Setze sie auf und öffne die Meta-AI-App, dann verbindet sie sich.")
                .font(.novaSystem(size: 14))
                .foregroundColor(NovaInk.text.opacity(0.66))
                .padding(.top, 2)

            if !glassesManager.isRegistered {
                NovaPillButton(title: "Brille verbinden", icon: "link", light: true, loading: registering) {
                    registering = true
                    registerError = nil
                    Task {
                        do { try await glassesManager.register() }
                        catch { registerError = "Das hat nicht geklappt: \(error.localizedDescription)" }
                        registering = false
                    }
                }
                .padding(.top, 14)
                if let registerError {
                    Text(registerError).font(.novaSystem(size: 13)).foregroundColor(NovaInk.bad).padding(.top, 6)
                }
            }

            Divider().background(NovaInk.text.opacity(0.15)).padding(.top, 16)
            // Fast-Kamera: nur ein kleiner Schalter mit einer Zeile Erklärung
            NovaSettingRow(icon: "timer", title: "Fast-Kamera",
                           detail: "Alle paar Sekunden ein Foto, damit „Was sehe ich?“ sofort klappt.") {
                NovaToggle(isOn: $settingsManager.settings.fastCameraEnabled)
            }
            .padding(.top, 8)
            DisclosureGroup(isExpanded: $showMore) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Abstand: \(String(format: "%.1f", settingsManager.settings.fastCameraInterval)) s")
                            .font(.novaSystem(size: 14)).foregroundColor(NovaInk.text)
                        Spacer()
                        Stepper("", value: $settingsManager.settings.fastCameraInterval, in: 2...10, step: 0.5)
                            .labelsHidden()
                    }
                    NovaSettingRow(icon: "photo.on.rectangle", title: "Sichtgedächtnis",
                                   detail: "Nova merkt sich als Text, was sie gesehen hat. Nie als Bild.") {
                        NovaToggle(isOn: Binding(get: { store.visionMemory },
                                                 set: { v in Task { await store.setVisionMemory(v) } }))
                    }
                }
                .padding(.top, 8)
            } label: {
                Text("Mehr zur Kamera").font(.novaSystem(size: 14)).foregroundColor(NovaInk.text2)
            }
            .tint(NovaInk.text2)
            .padding(.top, 8)
        }
    }

    // MARK: Fernseher und Laptop

    private func remoteCard(id: String, title: String, icon: String, glow: NovaGlow, from: UnitPoint,
                            detail: String, controls: [NovaRemoteButton]) -> some View {
        let cap = store.capabilities[id]
        let ready = cap?.status == "bereit"
        return NovaGlowCard(glow: glow, from: from, strength: ready ? 0.5 : 0.25, padding: 20) {
            HStack(alignment: .top) {
                NovaIconBadge(systemName: icon, background: NovaInk.veil(0.35))
                Spacer()
                if let cap {
                    NovaStatusPill(text: ready ? "Bereit" : (cap.status == "aus" ? "Aus" : "Nicht eingerichtet"),
                                   kind: ready ? .ok : (cap.status == "aus" ? .off : .warn))
                }
            }
            Text(title)
                .font(.novaLight(30))
                .tracking(-0.8)
                .foregroundColor(NovaInk.text)
                .padding(.top, 14)
            Text(detail)
                .font(.novaSystem(size: 14))
                .foregroundColor(NovaInk.text.opacity(0.66))
                .padding(.top, 2)
            if let hint = cap?.hint, !hint.isEmpty, !ready {
                Text(hint).font(.novaSystem(size: 13)).foregroundColor(NovaInk.text2).padding(.top, 6)
            }
            HStack(spacing: 10) {
                ForEach(0..<controls.count, id: \.self) { i in
                    let c = controls[i]
                    NovaRoundIcon(systemName: c.icon, label: c.label, size: 52) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        Task { await store.device(c.tool, c.args) }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 16)
        }
    }

    // MARK: Sprache

    private var languageCard: some View {
        NovaGlowCard(padding: 18) {
            NovaSettingRow(icon: "globe", title: "Sprache der Erkennung",
                           detail: "Nova hört mit Whisper auf deinem Gehirn zu; Apples Erkennung zeigt nur live mit und springt ein, wenn das Gehirn nicht erreichbar ist.") { EmptyView() }
            HStack(spacing: 8) {
                NovaChip(text: "Deutsch", selected: speechLocale == "de-DE") { speechLocale = "de-DE" }
                NovaChip(text: "English", selected: speechLocale == "en-US") { speechLocale = "en-US" }
                NovaChip(text: "हिन्दी", selected: speechLocale == "hi-IN") { speechLocale = "hi-IN" }
                Spacer(minLength: 0)
            }
            .padding(.top, 10)
        }
    }

    // MARK: Stimme

    private var voiceCard: some View {
        NovaGlowCard(padding: 18) {
            NovaSettingRow(icon: "speaker.wave.2", title: "Stimme",
                           detail: "Nova spricht mit der Stimme deines iPhones, standardmäßig mit der besten deutschen, die installiert ist. Bessere Stimmen lädst du in iOS unter Bedienungshilfen, Gesprochene Inhalte, Stimmen.") { EmptyView() }
            let voices = TTSService.availableVoices(for: "de")
            if voices.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        NovaChip(text: "Automatisch", selected: settingsManager.settings.selectedVoiceIdentifier == nil) {
                            settingsManager.settings.selectedVoiceIdentifier = nil
                            TTSService.shared.speak("Hallo, so klinge ich.")
                        }
                        ForEach(voices, id: \.identifier) { v in
                            NovaChip(text: "\(v.name) (\(TTSService.qualityDisplayName(v.quality)))",
                                     selected: settingsManager.settings.selectedVoiceIdentifier == v.identifier) {
                                settingsManager.settings.selectedVoiceIdentifier = v.identifier
                                TTSService.shared.speak("Hallo, so klinge ich.")
                            }
                        }
                    }
                }
                .padding(.top, 10)
            }
            Text("Tempo")
                .font(.novaSystem(size: 14)).foregroundColor(NovaInk.text2).padding(.top, 12)
            HStack(spacing: 8) {
                ForEach([("Langsamer", 0.85), ("Normal", 1.0), ("Schneller", 1.15)], id: \.0) { label, f in
                    NovaChip(text: label, selected: abs(speechTempo - f) < 0.01) {
                        speechTempo = f
                        TTSService.shared.speak("Hallo, so klinge ich.")
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 6)
        }
    }

    // MARK: Musik

    private var musicCard: some View {
        NovaGlowCard(padding: 18) {
            NovaSettingRow(icon: "music.note", title: "Musik",
                           detail: "„Spiele Wonderful Dream“. Das Gehirn findet den Titel, die App spielt ihn selbst ab, auch im Hintergrund über die Brille. Ein Kurzbefehl ist nur der zweite Weg, falls das Gehirn nichts findet.") { EmptyView() }
            NovaField(placeholder: "Kurzbefehl (optional), z. B. NovaMusik", text: $musicShortcut)
                .padding(.top, 10)
            Text("Der Kurzbefehl bekommt den Titel als Text und kann die Wiedergabe selbst starten.")
                .font(.novaSystem(size: 13))
                .foregroundColor(NovaInk.text2)
                .padding(.top, 8)
        }
    }

    // MARK: Mitschnitt

    private var mitschnittCard: some View {
        NovaGlowCard(padding: 18) {
            NovaSettingRow(icon: "text.quote", title: "Mitschnitt",
                           detail: "Schreibt mit, was gesprochen wird. Nur Text, nur wenn du ihn einschaltest. Gespeichert: \(store.mitschnittCount) Zeilen.") {
                NovaToggle(isOn: Binding(get: { store.mitschnittOn },
                                         set: { v in Task { await store.setMitschnitt(v) } }))
            }
            if store.mitschnittCount > 0 {
                HStack(spacing: 8) {
                    NovaGhostPill(title: "Zusammenfassen", icon: "text.alignleft") { Task { await store.summarize() } }
                    NovaGhostPill(title: "Letzte Stunde löschen", destructive: true) {
                        Task { await store.deleteMitschnitt("last_minutes=60") }
                    }
                }
                .padding(.top, 10)
                NovaGhostPill(title: "Alles löschen", icon: "trash", destructive: true) { confirmDeleteAll = true }
                    .padding(.top, 8)
            }
            if !store.summary.isEmpty {
                Text(store.summary)
                    .font(.novaSystem(size: 14))
                    .foregroundColor(NovaInk.text)
                    .padding(.top, 12)
            }
        }
    }

    // MARK: Mehr

    private var moreCard: some View {
        NovaGlowCard(padding: 8) {
            moreRow("gearshape", "Alle Einstellungen", "Gehirn-Adresse, Stimme, Brille, Meta-AI") { openSheet(.settings) }
            Divider().background(NovaInk.line).padding(.horizontal, 12)
            moreRow("clock", "Verlauf", "Frühere Gespräche") { openSheet(.history) }
            Divider().background(NovaInk.line).padding(.horizontal, 12)
            moreRow("note.text", "Meetings", "Notizen und Zusammenfassungen") { openSheet(.meetings) }
        }
    }

    private func moreRow(_ icon: String, _ title: String, _ detail: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            NovaSettingRow(icon: icon, title: title, detail: detail) {
                Image(systemName: "chevron.right").font(.novaSystem(size: 13, weight: .medium)).foregroundColor(NovaInk.text3)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(NovaPressStyle())
    }
}
