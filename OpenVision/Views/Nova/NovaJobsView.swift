// Nova - NovaJobsView.swift
// Karten für Hintergrund-Aufgaben im Home. Keine Dauer-Animationen: die Zeitangabe wird nur alle 30 s aktualisiert.

import SwiftUI

struct NovaJobsSection: View {
    @ObservedObject private var jobs = JobsStore.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let list = NovaJobText.visible(jobs.jobs, now: context.date)
            if !list.isEmpty || jobs.problem != nil {
                VStack(spacing: 12) {
                    NovaSectionLabel(text: "Aufgaben")
                    NovaGlowCard(padding: 6) {
                        if let p = jobs.problem {
                            Text(p).font(.novaSystem(size: 14)).foregroundColor(NovaInk.bad)
                                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ForEach(list) { job in
                            row(job, now: context.date)
                            if job.id != list.last?.id { Divider().background(NovaInk.line).padding(.horizontal, 14) }
                        }
                    }
                }
            }
        }
    }

    private func icon(_ s: NovaJobStatus) -> String {
        switch s {
        case .done: return "checkmark.circle"
        case .failed: return "exclamationmark.triangle"
        case .needsInput, .needsConfirmation: return "questionmark.bubble"
        default: return "gearshape"
        }
    }

    private func row(_ job: NovaJob, now: Date) -> some View {
        HStack(spacing: 14) {
            NovaIconBadge(systemName: icon(job.status))
            VStack(alignment: .leading, spacing: 2) {
                Text(job.title).font(.novaSystem(size: 16, weight: .medium)).foregroundColor(NovaInk.text).lineLimit(1)
                Text(NovaJobText.line(job, now: now)).font(.novaSystem(size: 14)).foregroundColor(NovaInk.text2).lineLimit(3)
            }
            Spacer(minLength: 0)
            if !job.status.isFinished {
                Button { jobs.cancel(job) } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(NovaInk.text2).frame(width: 44, height: 44)
                }
                .disabled(jobs.cancelling.contains(job.id))
                .accessibilityLabel("Aufgabe \(job.title) abbrechen")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minHeight: 60)
        .accessibilityElement(children: .contain)
    }
}

/// Zustand in der Gesprächsansicht: "Führt aus: <Aufgabe>", solange ein Job läuft.
struct NovaJobsWorkingLine: View {
    @ObservedObject private var jobs = JobsStore.shared

    var body: some View {
        if let text = NovaJobText.working(jobs.jobs) {
            HStack(spacing: 8) {
                Image(systemName: "gearshape").font(.novaSystem(size: 14)).foregroundColor(NovaInk.text2)
                Text(text).font(.novaSystem(size: 15)).foregroundColor(NovaInk.text2).lineLimit(2)
            }
            .accessibilityElement(children: .combine)
        }
    }
}
