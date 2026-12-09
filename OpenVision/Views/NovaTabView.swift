// Nova - NovaTabView.swift
// Nova-Reiter für OpenVision: Modi, Gedächtnis (Mitte, nur lesend), Einstellungen (Kamera, Antwortstil, Sprache).
// Spricht mit dem Gehirn über /nova/api/* (gleiche Adresse und gleicher Token wie unter Settings > AI Backend > OpenAI).

import SwiftUI

// MARK: - API

struct NovaAPI {
    let base: String   // z. B. https://pc.tailnet.ts.net  (ohne /v1)
    let token: String

    init?(settings: AppSettings) {
        var url = settings.openAIBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if url.hasSuffix("/") { url.removeLast() }
        if url.hasSuffix("/v1") { url.removeLast(3) }
        guard !url.isEmpty, !settings.openAIAPIKey.isEmpty else { return nil }
        base = url
        token = settings.openAIAPIKey
    }

    func call(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> [String: Any] {
        guard let url = URL(string: base + "/nova/api" + path) else { throw URLError(.badURL) }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
}

struct NovaFact: Identifiable {
    let id: Int
    let text: String
    let category: String
    let ts: Double
}

struct NovaGroup: Identifiable {
    let id: String
    let facts: [NovaFact]
}

@MainActor
final class NovaModel: ObservableObject {
    @Published var status: [String: Any] = [:]
    @Published var modes: [String] = []
    @Published var mode = "Assistent"
    @Published var categories: [NovaGroup] = []
    @Published var recent: [NovaFact] = []
    @Published var factCount = 0
    @Published var answerLength = "normal"
    @Published var visionMemory = false
    @Published var mitschnitt: [String: Any] = [:]
    @Published var error: String?
    @Published var summary = ""

    var api: NovaAPI?

    func refresh() async {
        guard let api else { error = "Adresse und Token fehlen: Settings > AI Backend > OpenAI"; return }
        do {
            status = try await api.call("GET", "/status")
            let m = try await api.call("GET", "/mode")
            modes = m["modes"] as? [String] ?? []
            mode = m["mode"] as? String ?? "Assistent"
            let s = try await api.call("GET", "/settings")
            answerLength = s["answer_length"] as? String ?? "normal"
            visionMemory = (s["vision_memory"] as? [String: Any])?["on"] as? Bool ?? false
            try await loadProfile(api)
            mitschnitt = try await api.call("GET", "/mitschnitt")
            error = nil
        } catch { self.error = "Gehirn nicht erreichbar (läuft Tailscale?)" }
    }

    private func loadProfile(_ api: NovaAPI) async throws {
        let p = try await api.call("GET", "/profile")
        let raw = p["categories"] as? [String: Any] ?? [:]
        var all: [NovaFact] = []
        var groups: [NovaGroup] = []
        for name in raw.keys.sorted() {
            let items = raw[name] as? [[String: Any]] ?? []
            let facts: [NovaFact] = items.compactMap { d in
                guard let id = d["id"] as? Int, let text = d["text"] as? String else { return nil }
                return NovaFact(id: id, text: text, category: name, ts: d["ts"] as? Double ?? 0)
            }
            if !facts.isEmpty { groups.append(NovaGroup(id: name, facts: facts)) }
            all += facts
        }
        categories = groups
        recent = Array(all.sorted { $0.ts > $1.ts }.prefix(8))
        factCount = all.count
    }

    func setMode(_ m: String) async {
        mode = m
        _ = try? await api?.call("PUT", "/mode", body: ["mode": m])
        await refresh()
    }

    func setAnswerLength(_ v: String) async {
        answerLength = v
        _ = try? await api?.call("PUT", "/settings", body: ["answer_length": v])
    }

    func setVisionMemory(_ on: Bool) async {
        visionMemory = on
        _ = try? await api?.call("PUT", "/settings", body: ["vision_memory": ["on": on]])
    }

    func syncFastCamera(_ on: Bool, _ interval: Double) async {
        _ = try? await api?.call("PUT", "/settings", body: ["fast_camera": ["on": on, "interval_s": interval]])
    }

    func editFact(_ id: Int, _ text: String) async {
        _ = try? await api?.call("PUT", "/memory/facts/\(id)", body: ["text": text])
        await refresh()
    }

    func deleteFact(_ id: Int) async {
        _ = try? await api?.call("DELETE", "/memory/facts/\(id)")
        await refresh()
    }

    func device(_ tool: String, _ args: [String: Any]) async {
        _ = try? await api?.call("POST", "/device", body: ["tool": tool, "args": args])
    }

    func setMitschnitt(_ on: Bool) async {
        _ = try? await api?.call("PUT", "/mitschnitt/state", body: ["on": on])
        await refresh()
    }

    func deleteMitschnitt(_ query: String) async {
        _ = try? await api?.call("DELETE", "/mitschnitt?" + query)
        await refresh()
    }

    func summarize() async {
        let r = try? await api?.call("POST", "/mitschnitt/summary", body: ["minutes": 60])
        summary = r?["summary"] as? String ?? "Keine Zusammenfassung möglich."
    }
}

// MARK: - Views

struct NovaTabView: View {
    @EnvironmentObject var settingsManager: SettingsManager
    @StateObject private var model = NovaModel()
    @State private var page = 1   // Gedächtnis in der Mitte, zuerst sichtbar
    @State private var editing: NovaFact?
    @State private var editText = ""
    @AppStorage("speechLocale") private var speechLocale = "de-DE"

    var body: some View {
        NavigationStack {
            List {
                if let e = model.error { Section { Text(e).foregroundColor(.red) } }
                Section {
                    Picker("Bereich", selection: $page) {
                        Text("Modi").tag(0)
                        Text("Gedächtnis").tag(1)
                        Text("Einstellungen").tag(2)
                    }.pickerStyle(.segmented)
                }
                if page == 0 {
                    modeSection
                    statusSection
                    deviceSection
                } else if page == 1 {
                    memorySections
                } else {
                    cameraSection
                    answerSection
                    languageSection
                    mitschnittSection
                }
            }
            .navigationTitle("Nova")
            .refreshable { await model.refresh() }
            .task {
                UIDevice.current.isBatteryMonitoringEnabled = true
                model.api = NovaAPI(settings: settingsManager.settings)
                await model.refresh()
            }
            .onChange(of: settingsManager.settings.fastCameraEnabled) { _, on in
                Task { await model.syncFastCamera(on, settingsManager.settings.fastCameraInterval) }
            }
            .onChange(of: settingsManager.settings.fastCameraInterval) { _, v in
                Task { await model.syncFastCamera(settingsManager.settings.fastCameraEnabled, v) }
            }
            .alert("Korrigieren", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
                TextField("Text", text: $editText)
                Button("Speichern") {
                    if let f = editing { let t = editText; Task { await model.editFact(f.id, t) } }
                    editing = nil
                }
                Button("Abbrechen", role: .cancel) { editing = nil }
            }
        }
    }

    // MARK: Modi / Start

    private func modeIcon(_ m: String) -> String {
        switch m {
        case "Interview-Übung": return "person.2.wave.2"
        case "Coding": return "chevron.left.forwardslash.chevron.right"
        case "Übersetzer": return "character.bubble"
        case "Spiel": return "gamecontroller"
        case "Fokus": return "scope"
        case "Kochen": return "frying.pan"
        default: return "sparkles"
        }
    }

    private var modeSection: some View {
        Section("Modus") {
            ForEach(model.modes, id: \.self) { m in
                let active = m == model.mode
                Button {
                    Task { await model.setMode(m) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: modeIcon(m)).frame(width: 28)
                        Text(m).font(.headline)
                        Spacer()
                        if active { Image(systemName: "checkmark.circle.fill") }
                    }
                    .foregroundColor(active ? .black : .primary)
                    .padding(.vertical, 6)
                }
                .listRowBackground(active ? Theme.accent : Color(.secondarySystemGroupedBackground))
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    private var statusSection: some View {
        Section("Status") {
            LabeledContent("Gehirn", value: model.status["brain"] as? String ?? "?")
            LabeledContent("Claude", value: (model.status["claude"] as? Bool ?? false) ? "bereit" : "nicht bereit")
            LabeledContent("Gedächtnis", value: "\(model.status["memory_facts"] as? Int ?? 0) Einträge")
            LabeledContent("Akku iPhone", value: "\(Int(UIDevice.current.batteryLevel * 100)) %")
        }
    }

    private var deviceSection: some View {
        Section("Geräte") {
            Text("Fernseher").font(.caption).foregroundColor(.secondary)
            HStack {
                deviceButton("Ein", "power.circle") { await model.device("tv", ["action": "turn_on"]) }
                deviceButton("Aus", "poweroff") { await model.device("tv", ["action": "turn_off"]) }
                deviceButton("Leiser", "speaker.minus") { await model.device("tv", ["action": "volume_down", "times": 3]) }
                deviceButton("Lauter", "speaker.plus") { await model.device("tv", ["action": "volume_up", "times": 3]) }
            }
            Text("PC").font(.caption).foregroundColor(.secondary)
            HStack {
                deviceButton("Pause", "playpause") { await model.device("laptop_control", ["action": "play_pause"]) }
                deviceButton("Leiser", "speaker.minus") { await model.device("laptop_control", ["action": "volume_down", "times": 3]) }
                deviceButton("Lauter", "speaker.plus") { await model.device("laptop_control", ["action": "volume_up", "times": 3]) }
                deviceButton("Sperren", "lock") { await model.device("laptop_control", ["action": "lock_screen"]) }
            }
        }
    }

    private func deviceButton(_ title: String, _ icon: String, _ action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: { Label(title, systemImage: icon).labelStyle(.iconOnly) }
            .buttonStyle(.bordered)
            .accessibilityLabel(title)
    }

    // MARK: Einstellungen

    private var cameraSection: some View {
        Section {
            Toggle("Fast-Kamera", isOn: $settingsManager.settings.fastCameraEnabled)
            Stepper(value: $settingsManager.settings.fastCameraInterval, in: 2...10, step: 0.5) {
                Text("Intervall: \(String(format: "%.1f", settingsManager.settings.fastCameraInterval)) s")
            }
            Toggle("Sichtgedächtnis", isOn: Binding(
                get: { model.visionMemory },
                set: { v in Task { await model.setVisionMemory(v) } }))
        } header: {
            Text("Kamera")
        } footer: {
            Text("Schickt alle paar Sekunden ein kleines Bild der Brille an dein Gehirn, solange die App offen ist und die Brillenkamera läuft. Das Sichtgedächtnis merkt sich, was du gesehen hast. Kostet Akku und Datenvolumen.")
        }
    }

    private var answerSection: some View {
        Section("Antwortstil") {
            Picker("Antwortstil", selection: Binding(
                get: { model.answerLength },
                set: { v in Task { await model.setAnswerLength(v) } })) {
                Text("Kurz").tag("kurz")
                Text("Normal").tag("normal")
                Text("Ausführlich").tag("ausführlich")
            }.pickerStyle(.segmented)
        }
    }

    private var languageSection: some View {
        Section {
            Picker("Spracherkennung", selection: $speechLocale) {
                Text("Deutsch").tag("de-DE")
                Text("English").tag("en-US")
                Text("हिन्दी").tag("hi-IN")
            }.pickerStyle(.segmented)
        } header: {
            Text("Sprache")
        } footer: {
            Text("Gilt ab der nächsten Aufnahme.")
        }
    }

    private var mitschnittSection: some View {
        Section("Mitschnitt (nur Text, nur wenn du ihn einschaltest)") {
            Toggle("Mitschnitt läuft", isOn: Binding(
                get: { model.mitschnitt["on"] as? Bool ?? false },
                set: { v in Task { await model.setMitschnitt(v) } }))
            LabeledContent("Gespeicherte Zeilen", value: "\(model.mitschnitt["count"] as? Int ?? 0)")
            Button("Letzte Stunde zusammenfassen") { Task { await model.summarize() } }
            if !model.summary.isEmpty { Text(model.summary) }
            Button("Letzte Stunde löschen", role: .destructive) { Task { await model.deleteMitschnitt("last_minutes=60") } }
            Button("Alles löschen", role: .destructive) { Task { await model.deleteMitschnitt("all=true") } }
        }
    }

    // MARK: Gedächtnis (nur lesend)

    @ViewBuilder
    private var memorySections: some View {
        if model.recent.isEmpty {
            Section("Gedächtnis") {
                Text("Noch nichts gelernt. Nova merkt sich Dinge, die du im Gespräch erwähnst, von selbst.")
                    .foregroundColor(.secondary)
            }
        } else {
            Section("Zuletzt gelernt") {
                ForEach(model.recent) { factRow($0, showCategory: true) }
            }
            ForEach(model.categories) { group in
                Section("\(group.id) (\(group.facts.count))") {
                    ForEach(group.facts) { factRow($0, showCategory: false) }
                }
            }
        }
    }

    private func factRow(_ f: NovaFact, showCategory: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(f.text)
            if showCategory { Text(f.category).font(.caption).foregroundColor(.secondary) }
        }
        .swipeActions {
            Button("Vergessen", role: .destructive) { Task { await model.deleteFact(f.id) } }
            Button("Korrigieren") { editText = f.text; editing = f }.tint(.blue)
        }
    }
}
