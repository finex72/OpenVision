// Nova - NovaTimeline.swift
// Zeitleiste einer Sprach-Runde im App-Log: Ende Sprache, Upload, Text, KI, erste Silbe.
// Zeigt, wo die Wartezeit steckt. Nur Zeitpunkte, nie Inhalte.

import Foundation

final class NovaTimeline: @unchecked Sendable {
    static let shared = NovaTimeline()

    private let lock = NSLock()
    private var zero: Date?
    private var seen = Set<String>()

    /// Neue Runde ab jetzt. Solange noch nichts abgeschickt wurde (der Nutzer sprach nach einer
    /// Pause weiter) oder die Runde über 90 s alt ist, startet sie neu; sonst ändert sich nichts.
    func begin(_ name: String, onlyIfIdle: Bool = false) {
        lock.lock()
        if onlyIfIdle, zero != nil { lock.unlock(); return }
        let started = !seen.isDisjoint(with: ["abgeschickt", "befehl_an_ki"])
        if let z = zero, started, Date().timeIntervalSince(z) < 90 { lock.unlock(); return }
        zero = Date(); seen = [name]
        lock.unlock()
        print("[Zeitleiste] +0 ms \(name)")
    }

    /// Ein Ereignis (je Runde nur das erste mit diesem Namen).
    func mark(_ name: String) {
        lock.lock()
        guard let zero, seen.insert(name).inserted else { lock.unlock(); return }
        let ms = Int(Date().timeIntervalSince(zero) * 1000)
        let done = name == "erste_Silbe"
        if done { self.zero = nil; seen = [] }   // nächste Runde beginnt frisch
        lock.unlock()
        print("[Zeitleiste] +\(ms) ms \(name)")
    }
}
