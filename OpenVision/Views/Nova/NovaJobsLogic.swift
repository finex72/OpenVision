// Nova - NovaJobsLogic.swift
// Hintergrund-Aufgaben ("Jobs") des Brains: GET /nova/api/jobs?since=, POST /jobs/{id}/ack, DELETE /jobs/{id}.
// Reine Logik ohne Oberfläche: tolerantes Lesen, Ansage-Reihenfolge, Ack, Poll-Takt, Kartentexte.

import Foundation

enum NovaJobStatus: Equatable {
    case running, done, failed, needsInput, needsConfirmation
    case unknown(String)

    init(raw: String) {
        switch raw.trimmingCharacters(in: .whitespaces).lowercased() {
        case "running": self = .running
        case "done": self = .done
        case "failed": self = .failed
        case "needs_input": self = .needsInput
        case "needs_confirmation": self = .needsConfirmation
        default: self = .unknown(raw)
        }
    }

    var isFinished: Bool { self == .done || self == .failed }
    var asksUser: Bool { self == .needsInput || self == .needsConfirmation }

    /// Schlüsselteil für "schon angesagt": derselbe Job darf erst fragen, dann fertig melden.
    var tag: String {
        switch self {
        case .running: return "running"
        case .done: return "done"
        case .failed: return "failed"
        case .needsInput: return "needs_input"
        case .needsConfirmation: return "needs_confirmation"
        case .unknown(let s): return "unknown:" + s
        }
    }
}

struct NovaJob: Equatable, Identifiable {
    let id: String
    var title: String
    var status: NovaJobStatus
    var say: String
    var question: String
    var started: Double?
    var doneTs: Double?
    /// Das Brain weiß, dass die Ansage schon gesprochen wurde (sonst käme sie nach jedem App-Start noch einmal).
    var acked: Bool = false
}

enum NovaJobsResult: Equatable {
    case ok([NovaJob])
    /// Das Brain kennt den Endpunkt (noch) nicht (404/405/501): leise weiter, selten nachfragen.
    case unsupported
    case failed
}

enum NovaJobParser {
    /// Erlaubt `{"jobs":[…]}` und eine nackte Liste. Unbekannte Felder werden ignoriert, Einträge ohne id übersprungen.
    static func parse(_ any: Any) -> [NovaJob] {
        let list: [Any]
        if let d = any as? [String: Any] { list = d["jobs"] as? [Any] ?? [] }
        else if let a = any as? [Any] { list = a }
        else { return [] }
        return list.compactMap { item -> NovaJob? in
            guard let d = item as? [String: Any] else { return nil }
            let id = (d["id"] as? String) ?? (d["id"] as? NSNumber).map { "\($0)" } ?? ""
            guard !id.isEmpty else { return nil }
            func text(_ k: String) -> String { (d[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            let title = text("title")
            return NovaJob(id: id,
                           title: title.isEmpty ? "Aufgabe" : title,
                           status: NovaJobStatus(raw: text("status")),
                           say: text("say"),
                           question: text("question"),
                           started: (d["started"] as? NSNumber)?.doubleValue,
                           doneTs: (d["done_ts"] as? NSNumber)?.doubleValue,
                           acked: (d["acked"] as? Bool) ?? false)
        }
    }

    static func classify(status: Int, data: Data) -> NovaJobsResult {
        if [404, 405, 501].contains(status) { return .unsupported }
        guard (200...299).contains(status) else { return .failed }
        let any = (try? JSONSerialization.jsonObject(with: data)) ?? [String: Any]()
        return .ok(parse(any))
    }
}

/// Takt der Abfrage: 5 s, bei Fehlern verdoppelt bis 120 s; fehlender Endpunkt nur einmal pro Minute.
enum NovaJobPoll {
    static let base: TimeInterval = 5
    static let maxDelay: TimeInterval = 120
    static let unsupportedDelay: TimeInterval = 60
    /// Das Brain filtert nach `since`; wir fragen die letzten 6 Stunden, damit auch lange Jobs sichtbar bleiben.
    static let window: TimeInterval = 6 * 3600

    static func delay(failures: Int, unsupported: Bool) -> TimeInterval {
        if unsupported { return unsupportedDelay }
        return min(maxDelay, base * pow(2, Double(min(max(failures, 0), 5))))
    }

    static func since(now: Date) -> Int { Int(now.timeIntervalSince1970 - window) }

    /// Nur bei anhaltenden Fehlern etwas sagen (einzelne Aussetzer nicht), nie bei fehlendem Endpunkt.
    static func problem(failures: Int, unsupported: Bool) -> String? {
        (!unsupported && failures >= 3) ? "Aufgaben: Brain nicht erreichbar." : nil
    }

    /// Abfragen, solange die App vorn ist oder eine Sprachsitzung läuft; sonst gar nicht (Akku).
    static func shouldPoll(appActive: Bool, sessionActive: Bool, configured: Bool) -> Bool {
        configured && (appActive || sessionActive)
    }
}

struct NovaJobAnnouncement: Equatable {
    let key: String
    let jobID: String
    let text: String
    /// Rückfrage: danach sofort zuhören.
    let listenAfter: Bool
    /// Fertig/fehlgeschlagen: danach POST ack.
    let needsAck: Bool
}

/// Entscheidet, was als Nächstes gesagt wird, und merkt sich Angesagtes und offene Acks.
struct NovaJobAnnouncer {
    private(set) var spoken: Set<String> = []
    private(set) var pendingAcks: [String] = []

    static func key(_ job: NovaJob) -> String { job.id + "|" + job.status.tag }

    static func announcement(for job: NovaJob) -> NovaJobAnnouncement? {
        let title = job.title
        if job.status.asksUser {
            let t = [job.question, job.say].first { !$0.isEmpty } ?? "Ich brauche eine Antwort zu „\(title)“."
            return NovaJobAnnouncement(key: key(job), jobID: job.id, text: t, listenAfter: true, needsAck: false)
        }
        if job.status.isFinished {
            if job.acked { return nil }
            let fallback = job.status == .done ? "„\(title)“ ist fertig." : "„\(title)“ ist fehlgeschlagen."
            return NovaJobAnnouncement(key: key(job), jobID: job.id, text: job.say.isEmpty ? fallback : job.say,
                                       listenAfter: false, needsAck: true)
        }
        return nil
    }

    /// Nächste Ansage: der Reihe nach (früheste Fertigstellung zuerst), nie zwei auf einmal (der Aufrufer ruft erst nach `didSpeak` erneut).
    func next(jobs: [NovaJob]) -> NovaJobAnnouncement? {
        jobs.filter { Self.announcement(for: $0) != nil && !spoken.contains(Self.key($0)) }
            .sorted { ($0.doneTs ?? $0.started ?? 0, $0.id) < ($1.doneTs ?? $1.started ?? 0, $1.id) }
            .first.flatMap(Self.announcement(for:))
    }

    mutating func didSpeak(_ a: NovaJobAnnouncement) {
        spoken.insert(a.key)
        if a.needsAck, !pendingAcks.contains(a.jobID) { pendingAcks.append(a.jobID) }
    }

    mutating func didAck(_ jobID: String) { pendingAcks.removeAll { $0 == jobID } }

    /// Nach einem App-Neustart: was schon gesprochen wurde, bleibt gesprochen.
    mutating func restore(_ keys: Set<String>) { spoken.formUnion(keys) }

    /// Der Nutzer hat die Frage beantwortet oder der Job ist weg: Schlüssel vergessen, die nicht mehr vorkommen.
    mutating func prune(keeping jobs: [NovaJob]) {
        let live = Set(jobs.map(Self.key))
        spoken = spoken.filter { live.contains($0) }
    }
}

/// Zeitpunkt, ab dem Ansagen möglich sind: niemand spricht, Nova hört nicht zu und denkt nicht.
enum NovaJobSpeech {
    static func canSpeak(phase: NovaPhase, speakingJob: Bool) -> Bool {
        guard !speakingJob else { return false }
        return phase == .standby || phase == .waiting
    }
}

enum NovaJobText {
    static func elapsed(since started: Double?, now: Date) -> String {
        guard let started else { return "läuft" }
        let s = max(0, Int(now.timeIntervalSince1970 - started))
        if s < 60 { return "läuft seit Sekunden" }
        let m = s / 60
        if m < 60 { return "läuft seit \(m) Min" }
        return "läuft seit \(m / 60) Std \(m % 60) Min"
    }

    /// Zweite Zeile der Karte.
    static func line(_ job: NovaJob, now: Date) -> String {
        switch job.status {
        case .running, .unknown: return elapsed(since: job.started, now: now)
        case .done: return job.say.isEmpty ? "Fertig" : job.say
        case .failed: return job.say.isEmpty ? "Fehlgeschlagen" : job.say
        case .needsInput, .needsConfirmation:
            return job.question.isEmpty ? "Wartet auf deine Antwort" : job.question
        }
    }

    /// Fertige Karten bleiben 10 Minuten sichtbar; offene immer. Reihenfolge: Rückfragen, laufend, fertig (neueste zuerst).
    static func visible(_ jobs: [NovaJob], now: Date) -> [NovaJob] {
        func rank(_ j: NovaJob) -> Int { j.status.asksUser ? 0 : (j.status.isFinished ? 2 : 1) }
        return jobs
            .filter { !$0.status.isFinished || now.timeIntervalSince1970 - ($0.doneTs ?? now.timeIntervalSince1970) < 600 }
            .sorted {
                if rank($0) != rank($1) { return rank($0) < rank($1) }
                return rank($0) == 2 ? ($0.doneTs ?? 0) > ($1.doneTs ?? 0) : ($0.started ?? 0) < ($1.started ?? 0)
            }
    }

    /// Zustand für die Gesprächsansicht: "Führt aus: Aufgabe" (nur laufende Jobs).
    static func working(_ jobs: [NovaJob]) -> String? {
        let running = jobs.filter { $0.status == .running }
        guard let first = running.first else { return nil }
        return running.count > 1 ? "Führt aus: \(first.title) (+\(running.count - 1))" : "Führt aus: \(first.title)"
    }
}

extension NovaAPI {
    private func jobRequest(_ method: String, _ path: String, timeout: TimeInterval = 10) async -> (Int, Data)? {
        guard let url = URL(string: base + "/nova/api" + path) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else { return nil }
        return (http.statusCode, data)
    }

    private static func pathID(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))) ?? id
    }

    func fetchJobs(since: Int) async -> NovaJobsResult {
        guard let (code, data) = await jobRequest("GET", "/jobs?since=\(since)") else { return .failed }
        return NovaJobParser.classify(status: code, data: data)
    }

    /// 404 gilt als erledigt (Job existiert nicht mehr).
    func ackJob(_ id: String) async -> Bool {
        guard let (code, _) = await jobRequest("POST", "/jobs/\(Self.pathID(id))/ack") else { return false }
        return (200...299).contains(code) || code == 404
    }

    func cancelJob(_ id: String) async -> Bool {
        guard let (code, _) = await jobRequest("DELETE", "/jobs/\(Self.pathID(id))") else { return false }
        return (200...299).contains(code) || code == 404
    }
}
