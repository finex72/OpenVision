// Nova - NovaConversationView.swift
// Gesprächsansicht: zeigt, was Nova gerade tut (Hört zu / Denkt nach / Spricht / Führt aus), den Satz, den du
// gerade sagst (live), die Antwort Satz für Satz, Ergebnis-Karten (Timer, Song …), Fehler in Klartext, Stopp
// und Daumen unter der Antwort. Die Sprachsitzung (VoiceAgentView) läuft unsichtbar darunter weiter.

import SwiftUI

struct NovaConversationView: View {
    @EnvironmentObject var store: NovaStore
    @EnvironmentObject var settingsManager: SettingsManager
    @EnvironmentObject var glassesManager: GlassesManager
    @ObservedObject private var vm = VoiceAgentViewModel.shared
    @ObservedObject private var voice = VoiceCommandService.shared
    @ObservedObject private var live = NovaLive.shared
    @ObservedObject private var tools = NovaToolEvents.shared
    @ObservedObject private var meeting = MeetingNotesController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let close: () -> Void
    let openSettings: () -> Void

    /// Antwort, für die schon ein Daumen vergeben wurde.
    @State private var ratedAnswer = ""
    @State private var ratedKind: NovaFeedbackKind?

    private var phase: NovaPhase { live.phase }
    private var glassesConnected: Bool { glassesManager.isRegistered && glassesManager.connectedDeviceCount > 0 }

    /// Während der Aufnahme läuft der Satz live mit, sonst der zuletzt erkannte.
    private var heard: String {
        if phase == .listening, !voice.currentTranscription.isEmpty { return voice.currentTranscription }
        return vm.userTranscript
    }

    /// Beim Sprechen einer neuen Frage verschwindet die alte Antwort.
    private var reply: String {
        (phase == .listening && !voice.currentTranscription.isEmpty) ? "" : vm.aiTranscript
    }

    private var replyFinished: Bool {
        switch phase {
        case .thinking, .tool, .speaking, .starting: return false
        default: return !reply.isEmpty
        }
    }

    private var glow: NovaGlow {
        switch phase {
        case .listening: return .magenta
        case .speaking, .standby: return .violet
        case .thinking, .tool, .waiting, .starting: return .ice
        case .live: return .coral
        }
    }

    var body: some View {
        ZStack {
            NovaInk.page.ignoresSafeArea()
            RadialGradient(colors: [glow.core.opacity(0.28), glow.edge.opacity(0.14), .clear],
                           center: .top, startRadius: 0, endRadius: 520)
                .ignoresSafeArea()
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: phase)

            VStack(spacing: 0) {
                topBar
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            statusBlock
                            NovaJobsWorkingLine()
                            meetingBanner
                            problems
                            if settingsManager.settings.showTranscripts { talk }
                            toolCard
                            if replyFinished { feedback }
                            Color.clear.frame(height: 1).id("end")
                        }
                        .padding(.horizontal, 22)
                        .padding(.top, 8)
                        .padding(.bottom, 24)
                    }
                    .onChange(of: NovaSentences.split(reply).count) { _, _ in
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { proxy.scrollTo("end", anchor: .bottom) }
                    }
                }
                bottomBar
            }
        }
        .onChange(of: live.phase) { _, new in
            if new == .listening { tools.expire() }
        }
        .task(id: tools.card?.id) {
            // Karten verschwinden von selbst (Timer kurz nach dem Klingeln, andere nach 25 s).
            while !Task.isCancelled, tools.card != nil {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                tools.expire()
            }
        }
    }

    // MARK: Kopfzeile

    private var topBar: some View {
        HStack(spacing: 8) {
            Button(action: close) {
                Image(systemName: "chevron.down")
                    .font(.novaSystem(size: 17, weight: .medium))
                    .foregroundColor(NovaInk.text)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(NovaInk.raised))
            }
            .accessibilityLabel("Gespräch schließen")
            Spacer(minLength: 4)
            if store.guestOn { NovaStatusPill(text: "Gastmodus", kind: .warn) }
            if vm.isRecording { NovaStatusPill(text: "Aufnahme", kind: .bad) }
            NovaStatusPill(text: brainText, kind: brainKind)
            NovaStatusPill(text: glassesConnected ? "Brille" : "iPhone", kind: glassesConnected ? .ok : .off)
            Menu {
                Button { vm.toggleMeetingNotes() } label: {
                    Label(meeting.isActive ? "Meeting-Notizen beenden" : "Meeting-Notizen starten", systemImage: "note.text")
                }
                if glassesManager.isRegistered {
                    Button { vm.toggleRecording() } label: {
                        Label(vm.isRecording ? "Aufnahme beenden" : "Aufnahme mit der Brille", systemImage: "record.circle")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.novaSystem(size: 17, weight: .medium))
                    .foregroundColor(NovaInk.text)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(NovaInk.raised))
            }
            .accessibilityLabel("Mehr")
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private var brainText: String {
        if store.api == nil { return "Brain fehlt" }
        return store.online ? "Brain verbunden" : "Brain offline"
    }

    private var brainKind: NovaStatusPill.Kind {
        if store.api == nil { return .warn }
        return store.online ? .ok : .bad
    }

    // MARK: Status

    private var statusBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                NovaIconBadge(systemName: NovaPhaseLogic.icon(phase), size: 44, background: NovaInk.veil(0.3))
                Text(NovaPhaseLogic.label(phase))
                    .font(.novaLight(34))
                    .tracking(-0.9)
                    .foregroundColor(NovaInk.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
            }
            if let hint = statusHint {
                Text(hint).font(.novaSystem(size: 15)).foregroundColor(NovaInk.text2)
            }
            if phase == .listening || phase == .speaking, !reduceMotion {
                NovaVoiceLine(active: true).frame(height: 40)
            }
            if phase == .listening { NovaFollowUpIndicator() }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Nova: \(NovaPhaseLogic.label(phase))")
    }

    private var statusHint: String? {
        switch phase {
        case .waiting: return "Sag „\(settingsManager.settings.wakeWord)“ und deine Frage in einem Satz."
        case .standby: return "Tippe auf Start oder sag „\(settingsManager.settings.wakeWord)“."
        case .starting: return "Die Stimme wird verbunden."
        case .listening: return heard.isEmpty ? "Sprich einfach los." : nil
        case .thinking: return "Einen Augenblick."
        case .speaking: return "Rede einfach dazwischen oder sag „Stopp“, um Nova zu unterbrechen."
        case .live: return "Sag „Stopp Video“, um zu beenden."
        case .tool: return nil
        }
    }

    // MARK: Meeting-Notizen

    @ViewBuilder
    private var meetingBanner: some View {
        if meeting.isActive {
            HStack(spacing: 12) {
                Circle().fill(NovaInk.warn).frame(width: 9, height: 9)
                Text(meeting.statusLine ?? (meeting.liveLine.isEmpty ? "Meeting-Notizen laufen. Sprich, Nova schreibt mit." : meeting.liveLine))
                    .font(.novaSystem(size: 14)).foregroundColor(NovaInk.text).lineLimit(2).truncationMode(.head)
                Spacer(minLength: 0)
                Button("Beenden") { vm.toggleMeetingNotes() }
                    .font(.novaSystem(size: 14, weight: .medium)).foregroundColor(NovaInk.text)
                    .frame(minHeight: 44)
            }
            .padding(.horizontal, 14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(NovaInk.raised))
        }
    }

    // MARK: Fehler und Verbindung

    @ViewBuilder
    private var problems: some View {
        if let raw = vm.errorMessage {
            let p = NovaProblems.from(raw)
            NovaGlowCard(glow: .coral, from: .topLeading, strength: 0.45, padding: 16) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "exclamationmark.triangle").foregroundColor(NovaInk.bad)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(p.title).font(.novaSystem(size: 16, weight: .medium)).foregroundColor(NovaInk.text)
                        if !p.hint.isEmpty {
                            Text(p.hint).font(.novaSystem(size: 14)).foregroundColor(NovaInk.text.opacity(0.75))
                        }
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 10) {
                    if p.retry {
                        NovaGhostPill(title: "Nochmal", icon: "arrow.clockwise") {
                            vm.errorMessage = nil
                            if !vm.isSessionActive { vm.startSession() }
                        }
                    } else {
                        NovaGhostPill(title: "Einstellungen", icon: "gearshape") { openSettings() }
                    }
                    NovaGhostPill(title: "Schließen") { vm.errorMessage = nil }
                }
                .padding(.top, 12)
            }
            .accessibilityElement(children: .contain)
        } else if store.api == nil {
            NovaGlowCard(glow: .coral, from: .topTrailing, strength: 0.4, padding: 16) {
                Text("Nova kennt dein Brain noch nicht.").font(.novaSystem(size: 16, weight: .medium)).foregroundColor(NovaInk.text)
                Text("Ohne Adresse und Token kann sie nicht antworten.").font(.novaSystem(size: 14))
                    .foregroundColor(NovaInk.text.opacity(0.75)).padding(.top, 2)
                NovaGhostPill(title: "Einstellungen öffnen", icon: "gearshape") { openSettings() }.padding(.top, 10)
            }
        } else if !store.online {
            HStack(spacing: 10) {
                Image(systemName: "wifi.exclamationmark").foregroundColor(NovaInk.bad)
                Text("Das Brain ist nicht erreichbar. Läuft der Rechner und ist Tailscale an?")
                    .font(.novaSystem(size: 14)).foregroundColor(NovaInk.text)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(NovaInk.raised))
        }
    }

    // MARK: Gesagt und Antwort

    @ViewBuilder
    private var talk: some View {
        if !heard.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                NovaMonoLabel(text: "Du")
                Text(heard)
                    .font(.novaLight(28))
                    .tracking(-0.5)
                    .foregroundColor(NovaInk.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Du sagst: \(heard)")
        }
        let sentences = NovaSentences.split(reply)
        if !sentences.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                NovaMonoLabel(text: "Nova")
                ForEach(Array(sentences.enumerated()), id: \.offset) { item in
                    Text(item.element)
                        .font(.novaSystem(size: 21))
                        .foregroundColor(NovaInk.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: sentences.count)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Nova antwortet: \(reply)")
        }
    }

    // MARK: Ergebnis-Karte

    @ViewBuilder
    private var toolCard: some View {
        if let card = tools.card { NovaToolCardView(card: card, onClose: { tools.dismiss() }) }
    }

    // MARK: Daumen

    private var rated: Bool { ratedAnswer == vm.aiTranscript && ratedKind != nil }

    private var feedback: some View {
        VStack(alignment: .leading, spacing: 8) {
            if rated, let k = ratedKind {
                Label(k == .great ? "Danke, Nova merkt sich das." : "Danke, das hilft Nova.", systemImage: "checkmark")
                    .font(.novaSystem(size: 14)).foregroundColor(NovaInk.text2)
            } else {
                HStack(spacing: 8) {
                    ForEach(NovaFeedbackKind.allCases) { kind in
                        Button { rate(kind) } label: {
                            Label(kind.label, systemImage: kind.icon)
                                .font(.novaSystem(size: 14, weight: .medium))
                                .foregroundColor(NovaInk.text)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .overlay(Capsule().stroke(NovaInk.line, lineWidth: 1))
                        }
                        .buttonStyle(NovaPressStyle())
                        .accessibilityLabel("Rückmeldung: \(kind.label)")
                    }
                }
            }
        }
        .padding(.top, 4)
    }

    private func rate(_ kind: NovaFeedbackKind) {
        let answer = vm.aiTranscript
        ratedAnswer = answer
        ratedKind = kind
        let body = NovaFeedback.body(kind: kind, question: vm.userTranscript, answer: answer, mode: store.mode)
        let api = store.api
        // Das Brain kennt die Route eventuell noch nicht: Fehler sind okay, die Oberfläche bleibt ruhig.
        Task { _ = try? await api?.call("POST", "/feedback", body: body, timeout: 8) }
    }

    // MARK: Unten

    private var bottomBar: some View {
        VStack(spacing: 10) {
            Button {
                if vm.isSessionActive { vm.stopSession() } else { vm.startSession() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: vm.isSessionActive ? "stop.fill" : "play.fill")
                        .font(.novaSystem(size: 17, weight: .semibold))
                    Text(vm.isSessionActive ? "Stopp" : "Start")
                        .font(.novaSystem(size: 19, weight: .medium))
                }
                .foregroundColor(vm.isSessionActive ? NovaInk.text : NovaInk.onText)
                .frame(maxWidth: .infinity, minHeight: 60)
                .background(Capsule().fill(vm.isSessionActive ? NovaInk.raised : NovaInk.text))
                .overlay(Capsule().stroke(NovaInk.line, lineWidth: vm.isSessionActive ? 1 : 0))
            }
            .buttonStyle(NovaPressStyle())
            .accessibilityLabel(vm.isSessionActive ? "Stopp" : "Gespräch starten")
            .accessibilityHint(vm.isSessionActive ? "Beendet das Gespräch und unterbricht Nova" : "Nova hört zu")
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .padding(.bottom, 14)
    }
}

// MARK: - Karte für ein Werkzeug-Ergebnis

struct NovaToolCardView: View {
    let card: NovaToolCard
    let onClose: () -> Void

    var body: some View {
        NovaGlowCard(glow: card.kind == .failed ? .coral : .mint, from: .topLeading, strength: 0.4, padding: 16) {
            HStack(alignment: .center, spacing: 14) {
                if card.kind == .timer, let ends = card.endsAt, let total = card.totalSeconds {
                    // Eine Aktualisierung pro Sekunde, nur solange die Karte sichtbar ist.
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let left = max(0, Int(ceil(ends.timeIntervalSince(ctx.date))))
                        ZStack {
                            Circle().stroke(NovaInk.line, lineWidth: 6)
                            Circle()
                                .trim(from: 0, to: NovaDuration.remainingFraction(endsAt: ends, total: total, now: ctx.date))
                                .stroke(NovaInk.tick, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Text(left > 0 ? NovaDuration.clock(left) : "Fertig")
                                .font(.novaSystem(size: 15, weight: .medium, design: .monospaced))
                                .foregroundColor(NovaInk.text)
                                .minimumScaleFactor(0.6)
                        }
                        .frame(width: 84, height: 84)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(left > 0 ? "Noch \(NovaDuration.text(left))" : "Timer abgelaufen")
                    }
                } else {
                    NovaIconBadge(systemName: card.icon, size: 48, background: NovaInk.veil(0.3))
                }
                VStack(alignment: .leading, spacing: 3) {
                    NovaMonoLabel(text: card.kind == .timer ? "Timer läuft" : card.title,
                                  color: NovaInk.text2)
                    if card.kind == .timer {
                        Text(card.title == "Timer" ? card.detail : "\(card.title) · \(card.detail)")
                            .font(.novaSystem(size: 18, weight: .medium)).foregroundColor(NovaInk.text)
                    } else if !card.detail.isEmpty {
                        Text(card.detail).font(.novaSystem(size: 17)).foregroundColor(NovaInk.text)
                            .lineLimit(4)
                    }
                }
                Spacer(minLength: 0)
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.novaSystem(size: 13, weight: .medium)).foregroundColor(NovaInk.text2)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Karte schließen")
            }
        }
        .transition(.opacity)
    }
}
