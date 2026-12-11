// Nova - NovaHomeView.swift
// Home: ruhig und groß, ein Blick. Oben der Zustand mit Start/Stopp, darunter Brille, Brain und Weckwort,
// die letzten drei Dinge und sechs Sätze, die Nova wirklich versteht.

import SwiftUI

struct NovaHomeView: View {
    @EnvironmentObject var store: NovaStore
    @EnvironmentObject var settingsManager: SettingsManager
    @EnvironmentObject var glassesManager: GlassesManager
    @EnvironmentObject var conversationManager: ConversationManager
    @ObservedObject private var vm = VoiceAgentViewModel.shared
    @ObservedObject private var live = NovaLive.shared

    let openConversation: () -> Void
    let goTo: (NovaTab) -> Void
    let openSheet: (NovaSheet) -> Void

    private var phase: NovaPhase { live.phase }
    private var wakeWord: String { settingsManager.settings.wakeWord }
    private var glassesConnected: Bool { glassesManager.isRegistered && glassesManager.connectedDeviceCount > 0 }

    private var glow: NovaGlow {
        switch phase {
        case .listening: return .magenta
        case .speaking, .standby: return .violet
        case .thinking, .tool, .waiting, .starting: return .ice
        case .live: return .coral
        }
    }

    private var headline: String {
        switch phase {
        case .standby:
            if let n = store.userName, !n.isEmpty { return "Hallo, \(n)" }
            return "Hallo"
        case .waiting: return "Sag „\(wakeWord)“"
        default: return NovaPhaseLogic.label(phase)
        }
    }

    private var subline: String {
        switch phase {
        case .standby: return "Tippe auf Start oder sag „\(wakeWord)“."
        case .waiting: return "Frage direkt hinterher, in einem Satz."
        case .starting: return "Die Stimme wird verbunden."
        case .listening: return glassesConnected ? "Über deine Brille." : "Über das iPhone."
        case .thinking, .tool: return "Einen Augenblick."
        case .speaking: return "Tippe, um das Gespräch zu öffnen."
        case .live: return "Sag „Stopp Video“, um zu beenden."
        }
    }

    var body: some View {
        NovaPage(refresh: { await store.refreshCore() }) {
            if store.api == nil { connectCard }
            if let e = vm.errorMessage { errorCard(NovaProblems.from(e)) }
            hero
            statusRow
            NovaJobsSection()
            recentSection
            examplesSection
        }
        // Per Sprache ein-/ausgeschaltet? Nach jedem Gespräch den Zustand neu lesen.
        .onChange(of: live.phase) { _, p in
            if p == .listening || p == .standby || p == .waiting { Task { await store.refreshGuest() } }
        }
    }

    // MARK: Hauptkarte

    private var hero: some View {
        NovaGlowCard(glow: glow, from: .center, strength: phase.isBusy ? 0.9 : 0.5,
                     padding: 22, minHeight: 300, reach: 0.7) {
            HStack {
                NovaMonoLabel(text: NovaPhaseLogic.label(phase), icon: NovaPhaseLogic.icon(phase), color: NovaInk.text)
                Spacer()
                if store.guestOn { NovaStatusPill(text: "Gastmodus", kind: .warn) }
            }
            Spacer(minLength: 24)
            Text(headline)
                .font(.novaLight(40))
                .tracking(-1.2)
                .foregroundColor(NovaInk.text)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            Text(subline)
                .font(.novaSystem(size: 16))
                .foregroundColor(NovaInk.text.opacity(0.7))
                .padding(.top, 6)
            if phase == .listening { NovaFollowUpIndicator().padding(.top, 10) }
            Spacer(minLength: 24)
            HStack(spacing: 10) {
                Button {
                    if vm.isSessionActive {
                        vm.stopSession()
                    } else {
                        vm.startSession()
                        openConversation()
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: vm.isSessionActive ? "stop.fill" : "play.fill").font(.novaSystem(size: 16, weight: .semibold))
                        Text(vm.isSessionActive ? "Stopp" : "Start").font(.novaSystem(size: 18, weight: .medium))
                    }
                    .foregroundColor(NovaInk.onText)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Capsule().fill(NovaInk.text))
                }
                .buttonStyle(NovaPressStyle())
                .accessibilityLabel(vm.isSessionActive ? "Stopp" : "Gespräch starten")
                if phase.isBusy {
                    Button(action: openConversation) {
                        Image(systemName: "text.bubble")
                            .font(.novaSystem(size: 20, weight: .regular))
                            .foregroundColor(NovaInk.text)
                            .frame(width: 56, height: 56)
                            .background(Circle().fill(NovaInk.veil(0.35)))
                            .overlay(Circle().stroke(NovaInk.line, lineWidth: 1))
                    }
                    .buttonStyle(NovaPressStyle())
                    .accessibilityLabel("Gespräch öffnen")
                }
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    // MARK: Status: Brille, Brain, Weckwort

    private var statusRow: some View {
        HStack(spacing: 10) {
            statusTile(icon: "eyeglasses", title: "Brille",
                       value: glassesConnected ? "Verbunden" : (glassesManager.isRegistered ? "Nicht da" : "iPhone"),
                       kind: glassesConnected ? .ok : .off) { goTo(.devices) }
            statusTile(icon: "brain.head.profile", title: "Brain",
                       value: store.api == nil ? "Fehlt" : (store.online ? "Online" : "Offline"),
                       kind: store.api == nil ? .warn : (store.online ? .ok : .bad)) {
                store.api == nil ? openSheet(.settings) : goTo(.ai)
            }
            statusTile(icon: "ear", title: "Weckwort",
                       value: settingsManager.settings.wakeWordEnabled ? "An" : "Aus",
                       kind: settingsManager.settings.wakeWordEnabled ? .ok : .off) { openSheet(.settings) }
        }
    }

    private func statusTile(icon: String, title: String, value: String, kind: NovaStatusPill.Kind,
                            action: @escaping () -> Void) -> some View {
        let color: Color
        switch kind {
        case .ok: color = NovaInk.ok
        case .warn: color = NovaInk.warn
        case .bad: color = NovaInk.bad
        case .off: color = NovaInk.text3
        }
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon).font(.novaSystem(size: 18)).foregroundColor(NovaInk.text2)
                Spacer(minLength: 4)
                Text(title).font(.novaSystem(size: 13)).foregroundColor(NovaInk.text2)
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 7, height: 7)
                    Text(value).font(.novaSystem(size: 16, weight: .medium)).foregroundColor(NovaInk.text)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(NovaInk.card))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(NovaInk.line.opacity(0.6), lineWidth: 1))
        }
        .buttonStyle(NovaPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value)")
    }

    // MARK: Zuletzt

    @ViewBuilder
    private var recentSection: some View {
        let items = NovaRecent.latest(conversationManager.conversations, limit: 3)
        NovaSectionLabel(text: "Zuletzt", action: items.isEmpty ? nil : "Verlauf") { openSheet(.history) }
        NovaGlowCard(padding: 6) {
            if items.isEmpty {
                Text("Noch nichts. Sag „\(wakeWord)“ und stell deine erste Frage.")
                    .font(.novaSystem(size: 15))
                    .foregroundColor(NovaInk.text2)
                    .padding(14)
            } else {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.question)
                            .font(.novaSystem(size: 16, weight: .medium)).foregroundColor(NovaInk.text).lineLimit(2)
                        if !item.answer.isEmpty {
                            Text(item.answer).font(.novaSystem(size: 14)).foregroundColor(NovaInk.text2).lineLimit(2)
                        }
                        Text(Self.ago(item.date)).font(.novaMono).foregroundColor(NovaInk.text3)
                            .padding(.top, 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .accessibilityElement(children: .combine)
                    if item.id != items.last?.id { Divider().background(NovaInk.line).padding(.horizontal, 14) }
                }
            }
        }
    }

    private static func ago(_ date: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.unitsStyle = .short
        return f.localizedString(for: date, relativeTo: Date())
    }

    // MARK: Was kann ich sagen?

    private var examplesSection: some View {
        VStack(spacing: 12) {
            NovaSectionLabel(text: "Was kann ich sagen?")
            NovaGlowCard(padding: 6) {
                ForEach(NovaExamples.all) { ex in
                    HStack(spacing: 14) {
                        NovaIconBadge(systemName: ex.icon)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("„\(ex.phrase)“").font(.novaSystem(size: 16, weight: .medium)).foregroundColor(NovaInk.text)
                            Text(ex.detail).font(.novaSystem(size: 13)).foregroundColor(NovaInk.text2)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(minHeight: 60)
                    .accessibilityElement(children: .combine)
                    if ex.id != NovaExamples.all.last?.id { Divider().background(NovaInk.line).padding(.horizontal, 14) }
                }
            }
            Text("Beginne mit „\(wakeWord)“, die Frage gleich hinterher.")
                .font(.novaSystem(size: 13)).foregroundColor(NovaInk.text3)
        }
    }

    // MARK: Hinweise

    private var connectCard: some View {
        NovaGlowCard(glow: .coral, from: .topTrailing, strength: 0.5) {
            NovaMonoLabel(text: "Brain verbinden", icon: "link", color: NovaInk.text)
            Text("Nova braucht die Adresse und den Token deines Brains.")
                .font(.novaSystem(size: 15))
                .foregroundColor(NovaInk.text.opacity(0.8))
                .padding(.top, 8)
            NovaPillButton(title: "Einstellungen öffnen", icon: "gearshape", light: true) { openSheet(.settings) }
                .padding(.top, 14)
        }
    }

    private func errorCard(_ p: NovaProblem) -> some View {
        NovaGlowCard(glow: .coral, from: .topLeading, strength: 0.45, padding: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle").foregroundColor(NovaInk.bad)
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.title).font(.novaSystem(size: 15, weight: .medium)).foregroundColor(NovaInk.text)
                    if !p.hint.isEmpty {
                        Text(p.hint).font(.novaSystem(size: 14)).foregroundColor(NovaInk.text.opacity(0.75))
                    }
                }
                Spacer(minLength: 0)
                Button { vm.errorMessage = nil } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(NovaInk.text2).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Meldung schließen")
            }
        }
    }
}
