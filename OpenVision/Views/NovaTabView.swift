// Nova - NovaTabView.swift
// Nova-Reiter für OpenVision: Status, Modi, Gedächtnis, Geräte, Mitschnitt.
// Spricht mit dem Gehirn über /nova/api/* (gleiche Adresse und gleicher Token wie unter Settings > AI Backend > OpenAI).
// ACHTUNG: auf Linux geschrieben, noch nie kompiliert. Fehlermeldungen von Xcode an Claude weitergeben.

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

@MainActor
final class NovaModel: ObservableObject {
    @Published var status: [String: Any] = [:]
    @Published var modes: [String] = []
    @Published var mode = "Assistent"
    @Published var facts: [[String: Any]] = []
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
            facts = (try await api.call("GET", "/memory"))["facts"] as? [[String: Any]] ?? []
            mitschnitt = try await api.call("GET", "/mitschnitt")
            error = nil
        } catch { self.error = "Gehirn nicht erreichbar (läuft Tailscale?)" }
    }

    func setMode(_ m: String) async {
        _ = try? await api?.call("PUT", "/mode", body: ["mode": m])
        await refresh()
    }

    func addFact(_ text: String) async {
        _ = try? await api?.call("POST", "/memory/facts", body: ["text": text])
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

    var body: some View {
        NavigationStack {
            List {
                if let e = model.error { Section { Text(e).foregroundColor(.red) } }
                statusSection
                modeSection
                deviceSection
                mitschnittSection
                memorySection
            }
            .navigationTitle("Nova")
            .refreshable { await model.refresh() }
            .task {
                UIDevice.current.isBatteryMonitoringEnabled = true
                model.api = NovaAPI(settings: settingsManager.settings)
                await model.refresh()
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

    private var modeSection: some View {
        Section("Modus") {
            ForEach(model.modes, id: \.self) { m in
                Button {
                    Task { await model.setMode(m) }
                } label: {
                    HStack { Text(m); Spacer(); if m == model.mode { Image(systemName: "checkmark") } }
                }
            }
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

    @State private var newFact = ""

    private var memorySection: some View {
        Section("Gedächtnis") {
            HStack {
                TextField("Neu merken …", text: $newFact)
                Button("Speichern") {
                    let t = newFact; newFact = ""
                    Task { await model.addFact(t) }
                }.disabled(newFact.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            ForEach(model.facts.indices, id: \.self) { i in
                Text(model.facts[i]["text"] as? String ?? "")
                    .swipeActions {
                        Button("Löschen", role: .destructive) {
                            if let id = model.facts[i]["id"] as? Int { Task { await model.deleteFact(id) } }
                        }
                    }
            }
        }
    }
}
