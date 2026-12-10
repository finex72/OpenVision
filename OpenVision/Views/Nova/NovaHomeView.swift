// Nova - NovaHomeView.swift
// Home: Zustandskarte mit Start/Stopp (an die vorhandene OpenVision-Sprachsitzung gebunden), "Nova hat gelernt",
// Kacheln Brille und Modus, darunter das laufende Gespräch oder Vorschläge zum Ausprobieren.

import SwiftUI

struct NovaHomeView: View {
    @EnvironmentObject var store: NovaStore
    @EnvironmentObject var settingsManager: SettingsManager
    @EnvironmentObject var glassesManager: GlassesManager
    @ObservedObject private var vm = VoiceAgentViewModel.shared
    @ObservedObject private var voice = VoiceCommandService.shared

    let openConversation: () -> Void
    let goTo: (NovaTab) -> Void
    let openSheet: (NovaSheet) -> Void

    private enum Phase { case standby, waiting, starting, listening, thinking, speaking, live }

    private var phase: Phase {
        switch vm.agentState {
        case .connecting: return .starting
        case .listening: return .listening
        case .thinking, .toolRunning: return .thinking
        case .speaking: return .speaking
        case .liveVideo: return .live
        case .idle:
            return (voice.isListening && settingsManager.settings.wakeWordEnabled) ? .waiting : .standby
        }
    }

    private var wakeWord: String { settingsManager.settings.wakeWord }

    private var glowForPhase: NovaGlow {
        switch phase {
        case .listening: return .magenta
        case .speaking, .standby: return .violet
        case .thinking, .waiting, .starting: return .ice
        case .live: return .coral
        }
    }

    private var phaseLabel: String {
        switch phase {
        case .standby: return "Bereit"
        case .waiting: return "Wartet auf den Namen"
        case .starting: return "Startet"
        case .listening: return "Hört zu"
        case .thinking: return "Denkt nach"
        case .speaking: return "Spricht"
        case .live: return "Live-Video"
        }
    }

    private var headline: String {
        switch phase {
        case .standby:
            if let n = store.userName, !n.isEmpty { return "Hallo, \(n)" }
            return "Hallo"
        case .waiting: return "Sag „\(wakeWord)“"
        case .starting: return "Einen Moment"
        case .listening: return "Ich höre zu"
        case .thinking: return "Nova denkt nach"
        case .speaking: return "Nova spricht"
        case .live: return "Live-Video"
        }
    }

    private var subline: String {
        switch phase {
        case .standby: return store.guestOn ? "Gastmodus an. Sag „Gastmodus aus“, um ihn zu beenden."
                                            : "Tippe auf Start oder sag „\(wakeWord)“."
        case .waiting: return "Nova wacht auf, wenn du ihren Namen sagst."
        case .starting: return "Die Stimme wird verbunden."
        case .listening: return glassesConnected ? "Über deine Brille." : "Über das iPhone."
        case .thinking: return vm.currentToolName.map { "Werkzeug: \($0)" } ?? "Einen Augenblick."
        case .speaking: return "Sag „Stopp“, um zu unterbrechen."
        case .live: return "Sag „Stopp Video“, um zu beenden."
        }
    }

    private var glassesConnected: Bool { glassesManager.isRegistered && glassesManager.connectedDeviceCount > 0 }

    var body: some View {
        NovaPage(refresh: { await store.refreshCore() }) {
            if store.api == nil {
                connectCard
            }
            if let e = vm.errorMessage {
                errorCard(e)
            }
            mainCard
            HStack(spacing: 12) {
                glassesTile
                modeTile
            }
            if store.guestSupported { guestCard }
            lowerSection
        }
        // Per Sprache ein-/ausgeschaltet? Nach jedem Gespräch den Zustand neu lesen.
        .onChange(of: vm.agentState) { _, state in
            if state == .listening || state == .idle { Task { await store.refreshGuest() } }
        }
    }

    // MARK: Hauptkarte

    private var mainCard: some View {
        NovaGlowCard(glow: glowForPhase, from: .center,
                     strength: phase == .listening || phase == .speaking ? 1 : (phase == .standby ? 0.5 : 0.75),
                     padding: 22, minHeight: 450, reach: 0.7) {
            HStack {
                NovaMonoLabel(text: phaseLabel, icon: "waveform", color: NovaInk.text)
                Spacer()
                if store.guestOn { NovaStatusPill(text: "Gastmodus an", kind: .warn) }
                NovaStatusPill(text: glassesConnected ? "Brille" : "iPhone", kind: glassesConnected ? .ok : .off)
            }
            Spacer(minLength: 18)
            Text(headline)
                .font(.novaLight(38))
                .tracking(-1.2)
                .foregroundColor(NovaInk.text)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .animation(.easeInOut(duration: 0.25), value: headline)
            Text(subline)
                .font(.system(size: 15))
                .foregroundColor(NovaInk.text.opacity(0.66))
                .padding(.top, 4)
            learnedCard.padding(.top, 22)
            Spacer(minLength: 14)
            NovaVoiceLine(active: phase == .listening || phase == .speaking)
                .frame(height: 52)
            sessionButton.padding(.top, 6)
        }
    }

    private var learnedCard: some View {
        Button { goTo(.memory) } label: {
            VStack(spacing: 12) {
                NovaMonoLabel(text: "Nova hat gelernt · \(store.facts.count)", icon: "brain.head.profile",
                              color: NovaInk.text2)
                if let f = store.facts.first {
                    Text(f.text)
                        .font(.novaLight(24))
                        .tracking(-0.5)
                        .foregroundColor(NovaInk.text)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .minimumScaleFactor(0.75)
                } else {
                    Text("Noch nichts. Sprich einfach mit Nova, sie merkt es sich von selbst.")
                        .font(.system(size: 15))
                        .foregroundColor(NovaInk.text2)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            .padding(.horizontal, 16)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.black.opacity(0.4)))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(NovaInk.line, lineWidth: 1))
        }
        .buttonStyle(NovaPressStyle())
        .accessibilityHint("Öffnet das Gedächtnis")
    }

    private var sessionButton: some View {
        HStack {
            Spacer()
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                if vm.isSessionActive { vm.stopSession() } else { vm.startSession() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: vm.isSessionActive ? "stop.fill" : "play.fill")
                        .font(.system(size: 15, weight: .semibold))
                    Text(vm.isSessionActive ? "Stopp" : "Start")
                        .font(.system(size: 17, weight: .medium))
                }
                .foregroundColor(NovaInk.text)
                .frame(width: 168, height: 56)
                .background(Capsule().fill(Color.black.opacity(0.45)))
                .overlay(Capsule().stroke(NovaInk.text.opacity(0.25), lineWidth: 1))
            }
            .buttonStyle(NovaPressStyle())
            Spacer()
        }
    }

    // MARK: Kacheln

    private var glassesTile: some View {
        Button { goTo(.devices) } label: {
            NovaGlowCard(glow: .mint, from: .bottomLeading, strength: glassesConnected ? 0.75 : 0.3,
                         padding: 18, minHeight: 158) {
                NovaMonoLabel(text: "Brille", icon: "eyeglasses", color: NovaInk.text)
                Spacer(minLength: 10)
                Text(glassesConnected ? "Verbunden" : (glassesManager.isRegistered ? "Nicht verbunden" : "Nicht eingerichtet"))
                    .font(.system(size: 22, weight: .regular))
                    .foregroundColor(NovaInk.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(glassesConnected ? "Mikrofon und Kamera der Brille" : "Nova nutzt das iPhone")
                    .font(.system(size: 13))
                    .foregroundColor(NovaInk.text.opacity(0.6))
                    .lineLimit(2)
            }
        }
        .buttonStyle(NovaPressStyle())
        .accessibilityElement(children: .combine)
    }

    private var modeTile: some View {
        Button { goTo(.modes) } label: {
            NovaGlowCard(glow: .magenta, from: .topTrailing, strength: 0.6, padding: 18, minHeight: 158) {
                HStack {
                    NovaMonoLabel(text: "Modus", icon: "square.grid.2x2", color: NovaInk.text)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .medium))
                        .foregroundColor(NovaInk.text2)
                }
                NovaIconBadge(systemName: NovaModeStyle.of(store.mode).icon, size: 40,
                              background: Color.black.opacity(0.35))
                    .padding(.top, 10)
                Spacer(minLength: 8)
                Text(store.mode)
                    .font(.system(size: 22, weight: .regular))
                    .foregroundColor(NovaInk.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("Tippen oder sag „Wechsle in …“")
                    .font(.system(size: 13))
                    .foregroundColor(NovaInk.text.opacity(0.6))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .buttonStyle(NovaPressStyle())
        .accessibilityElement(children: .combine)
    }

    // MARK: Gespräch oder Vorschläge

    @ViewBuilder
    private var lowerSection: some View {
        let hasTalk = !vm.userTranscript.isEmpty || !vm.aiTranscript.isEmpty
        if hasTalk {
            NovaSectionLabel(text: "Gespräch", action: "Öffnen", onAction: openConversation)
            if !vm.userTranscript.isEmpty { bubble(vm.userTranscript, mine: true) }
            if !vm.aiTranscript.isEmpty { bubble(vm.aiTranscript, mine: false) }
        } else {
            NovaSectionLabel(text: "Probier mal")
            NovaGlowCard(padding: 8) {
                suggestion("eye", "„Was sehe ich?“", "Nutzt das letzte Bild deiner Brille")
                suggestion("tv", "„Mach den Fernseher leiser“", "Steuert deinen Fernseher")
                suggestion("laptopcomputer", "„Spiel Lofi auf dem Laptop“", "Öffnet es im Browser des Laptops")
                suggestion("gamecontroller", "„Was ist mein bester Zug?“", "Liest das Brett vor dir")
                suggestion("globe", "„Wer hat heute das Rennen gewonnen?“", "Sucht im Web und fasst zusammen")
            }
            Button(action: openConversation) {
                Text("Vollständige Sprachansicht öffnen")
                    .font(.system(size: 14))
                    .foregroundColor(NovaInk.text2)
                    .padding(.vertical, 10)
            }
        }
    }

    private func suggestion(_ icon: String, _ prompt: String, _ detail: String) -> some View {
        HStack(spacing: 14) {
            NovaIconBadge(systemName: icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(prompt).font(.system(size: 15, weight: .medium)).foregroundColor(NovaInk.text)
                Text(detail).font(.system(size: 13)).foregroundColor(NovaInk.text2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .frame(minHeight: 60)
    }

    private func bubble(_ text: String, mine: Bool) -> some View {
        HStack {
            if mine { Spacer(minLength: 48) }
            Text(text)
                .font(.system(size: 16))
                .foregroundColor(NovaInk.text)
                .padding(.horizontal, 18)
                .padding(.vertical, 13)
                .background(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(LinearGradient(
                            colors: mine
                                ? [NovaGlow.magenta.core.opacity(0.42), NovaGlow.magenta.edge.opacity(0.32)]
                                : [Color.white.opacity(0.11), Color.white.opacity(0.035)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                )
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 1))
            if !mine { Spacer(minLength: 36) }
        }
    }

    // MARK: Gast-Modus

    private var guestCard: some View {
        NovaGlowCard(glow: store.guestOn ? NovaGlow.rose : nil, from: .topLeading, strength: 0.5, padding: 16) {
            NovaSettingRow(icon: "person.crop.circle.badge.questionmark", title: "Gast-Modus",
                           detail: store.guestOn ? "Gastmodus an: Dein Gedächtnis bleibt zu. Beenden: hier ausschalten oder sagen „Gastmodus aus“."
                                                 : "Wenn jemand anderes die Brille trägt: Dein Gedächtnis bleibt zu.") {
                NovaToggle(isOn: Binding(get: { store.guestOn },
                                         set: { v in Task { await store.setGuest(v) } }))
            }
        }
    }

    // MARK: Hinweise

    private var connectCard: some View {
        NovaGlowCard(glow: .coral, from: .topTrailing, strength: 0.5) {
            NovaMonoLabel(text: "Gehirn verbinden", icon: "link", color: NovaInk.text)
            Text("Nova braucht die Adresse und den Token deines Gehirns.")
                .font(.system(size: 15))
                .foregroundColor(NovaInk.text.opacity(0.8))
                .padding(.top, 8)
            Text("Einstellungen > AI Backend > OpenAI")
                .font(.system(size: 13))
                .foregroundColor(NovaInk.text2)
                .padding(.top, 2)
            NovaPillButton(title: "Einstellungen öffnen", icon: "gearshape", light: true) { openSheet(.settings) }
                .padding(.top, 14)
        }
    }

    private func errorCard(_ message: String) -> some View {
        NovaGlowCard(glow: .coral, from: .topLeading, strength: 0.45, padding: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle").foregroundColor(NovaInk.bad)
                Text(message).font(.system(size: 14)).foregroundColor(NovaInk.text)
                Spacer(minLength: 0)
                Button { vm.errorMessage = nil } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(NovaInk.text2)
                }
                .accessibilityLabel("Meldung schließen")
            }
        }
    }
}
