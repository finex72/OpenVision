// Nova - NovaJobsStore.swift
// Fragt die Hintergrund-Aufgaben des Brains ab (alle 5 s, nur bei aktiver App oder laufender Sprachsitzung),
// sagt fertige Jobs und Rückfragen an (nie mitten in einem Satz, einer nach dem anderen) und bestätigt per Ack.

import SwiftUI
import Combine
import UserNotifications

@MainActor
final class JobsStore: ObservableObject {
    static let shared = JobsStore()

    @Published private(set) var jobs: [NovaJob] = []
    @Published private(set) var problem: String?
    @Published private(set) var cancelling: Set<String> = []

    private var api: NovaAPI?
    private var connection = ""
    private var appActive = true
    private var sessionActive = VoiceAgentViewModel.shared.isSessionActive
    private var phase = NovaLive.shared.phase
    private var failures = 0
    private var unsupported = false
    private var loop: Task<Void, Never>?
    private var announcer = NovaJobAnnouncer()
    private var speakingJob = false
    private var notified: Set<String> = []
    private var acking: Set<String> = []
    private var bag = Set<AnyCancellable>()
    private static let askedKey = "novaJobsNotificationsAsked"
    private static let spokenKey = "novaJobsSpoken"

    private init() {
        announcer.restore(Set(UserDefaults.standard.stringArray(forKey: Self.spokenKey) ?? []))
        // @Published meldet vor dem Setzen: den neuen Wert aus dem Closure nehmen, nicht aus der Eigenschaft lesen.
        VoiceAgentViewModel.shared.$isSessionActive.removeDuplicates()
            .sink { [weak self] v in self?.sessionActive = v; self?.updateLoop() }
            .store(in: &bag)
        NovaLive.shared.$phase.removeDuplicates()
            .sink { [weak self] p in self?.phase = p; self?.scheduleAnnounce() }
            .store(in: &bag)
    }

    // MARK: Steuerung

    func configure(api newAPI: NovaAPI?) {
        let key = newAPI.map { $0.base + "|" + $0.token } ?? ""
        api = newAPI
        guard key != connection else { return }
        connection = key
        jobs = []; problem = nil; failures = 0; unsupported = false
        restartLoop()
    }

    func setActive(_ active: Bool) {
        guard active != appActive else { return }
        appActive = active
        if active { restartLoop() } else { updateLoop() }
    }

    private func restartLoop() {
        loop?.cancel(); loop = nil
        updateLoop()
    }

    private func updateLoop() {
        if NovaJobPoll.shouldPoll(appActive: appActive, sessionActive: sessionActive, configured: api != nil) {
            guard loop == nil else { return }
            loop = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    await self.pollOnce()
                    let d = NovaJobPoll.delay(failures: self.failures, unsupported: self.unsupported)
                    try? await Task.sleep(nanoseconds: UInt64(d * 1_000_000_000))
                }
            }
        } else {
            loop?.cancel(); loop = nil
        }
    }

    // MARK: Abfrage

    private func pollOnce() async {
        guard let api else { return }
        let result = await api.fetchJobs(since: NovaJobPoll.since(now: Date()))
        guard !Task.isCancelled else { return }
        switch result {
        case .ok(let list):
            failures = 0; unsupported = false; problem = nil
            apply(list)
        case .unsupported:
            failures = 0; unsupported = true; problem = nil
            if !jobs.isEmpty { jobs = [] }
        case .failed:
            failures += 1; unsupported = false
            problem = NovaJobPoll.problem(failures: failures, unsupported: false)
        }
    }

    private func apply(_ list: [NovaJob]) {
        if jobs != list { jobs = list }
        announcer.prune(keeping: list)
        askNotificationPermissionOnce(list)
        notifyInBackground(list)
        for id in announcer.pendingAcks { Task { await ack(id) } }
        scheduleAnnounce()
    }

    // MARK: Ansage

    private func scheduleAnnounce() {
        guard NovaJobSpeech.canSpeak(phase: phase, speakingJob: speakingJob),
              let a = announcer.next(jobs: jobs) else { return }
        speakingJob = true
        Task { [weak self] in
            // Kurz warten: direkt nach dem Ende einer Antwort wechselt der Zustand oft noch einmal.
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let self else { return }
            guard NovaJobSpeech.canSpeak(phase: self.phase, speakingJob: false) else {
                self.speakingJob = false   // Der Zustandswechsel stößt es später wieder an.
                return
            }
            // Läuft gerade ein Gespräch, kündigt Nova das Ergebnis kurz an, statt einfach loszureden.
            let lead = (!a.listenAfter && self.sessionActive) ? "Kurze Info, ich habe etwas gefunden. " : ""
            await VoiceAgentViewModel.shared.speakJobLine(lead + a.text)
            self.announcer.didSpeak(a)
            UserDefaults.standard.set(Array(self.announcer.spoken.suffix(200)), forKey: Self.spokenKey)
            self.speakingJob = false
            if a.needsAck { await self.ack(a.jobID) }
            if a.listenAfter { VoiceAgentViewModel.shared.listenForJobAnswer() }
            self.scheduleAnnounce()
        }
    }

    private func ack(_ id: String) async {
        guard let api, !acking.contains(id) else { return }
        acking.insert(id)
        if await api.ackJob(id) { announcer.didAck(id) }
        acking.remove(id)
    }

    // MARK: Benachrichtigung (App nicht vorn)

    private func askNotificationPermissionOnce(_ list: [NovaJob]) {
        guard appActive, !UserDefaults.standard.bool(forKey: Self.askedKey),
              list.contains(where: { $0.status == .running }) else { return }
        UserDefaults.standard.set(true, forKey: Self.askedKey)
        Task { _ = await NativeToolSupport.ensureNotificationAuth() }
    }

    private func notifyInBackground(_ list: [NovaJob]) {
        guard !appActive else { return }
        for job in list {
            guard let a = NovaJobAnnouncer.announcement(for: job),
                  !announcer.spoken.contains(a.key), !notified.contains(a.key) else { continue }
            notified.insert(a.key)
            let content = UNMutableNotificationContent()
            content.title = "Nova"
            content.body = a.text
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "nova-job-" + a.key, content: content, trigger: nil))
        }
    }

    // MARK: Abbrechen

    func cancel(_ job: NovaJob) {
        guard let api, !cancelling.contains(job.id) else { return }
        cancelling.insert(job.id)
        Task {
            let ok = await api.cancelJob(job.id)
            cancelling.remove(job.id)
            if ok { jobs.removeAll { $0.id == job.id } } else { problem = "Abbrechen hat nicht geklappt." }
        }
    }
}
