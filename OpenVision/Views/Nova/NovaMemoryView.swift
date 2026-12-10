// Nova - NovaMemoryView.swift
// Gedächtnis: was Nova über dich weiß. Name ("Wie Nova dich begrüßt"), "Etwas merken", Suche, Liste nach Kategorien.
// Fakten korrigieren oder vergessen: PUT/DELETE /nova/api/memory/facts/{id}.

import SwiftUI

struct NovaMemoryView: View {
    @EnvironmentObject var store: NovaStore

    @State private var nameDraft = ""
    @State private var nameNote: String?
    @State private var savingName = false
    @State private var remember = ""
    @State private var rememberNote: String?
    @State private var saving = false
    @State private var query = ""
    @State private var filter: String?          // nil = alle
    @State private var editing: NovaFact?
    @State private var editText = ""
    @State private var forgetting: NovaFact?

    private var visible: [NovaFact] {
        var list = store.facts
        if let filter { list = list.filter { $0.category == filter } }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty { list = list.filter { $0.text.localizedCaseInsensitiveContains(q) } }
        return list
    }

    var body: some View {
        NovaPage(title: "Gedächtnis", refresh: { await store.refreshCore() }) {
            heroCard
            nameCard
            rememberCard
            listSection
        }
        .onAppear { if nameDraft.isEmpty { nameDraft = store.userName ?? "" } }
        .onChange(of: store.userName) { _, new in
            if nameDraft.isEmpty, let new { nameDraft = new }
        }
        .alert("Fakt korrigieren", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("Text", text: $editText)
            Button("Speichern") {
                if let f = editing { let t = editText; Task { await store.editFact(f.id, t) } }
                editing = nil
            }
            Button("Abbrechen", role: .cancel) { editing = nil }
        }
        .alert("Nova soll das vergessen?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } })) {
            Button("Vergessen", role: .destructive) {
                if let f = forgetting { Task { await store.deleteFact(f.id) } }
                forgetting = nil
            }
            Button("Abbrechen", role: .cancel) { forgetting = nil }
        } message: {
            Text(forgetting?.text ?? "")
        }
    }

    // MARK: Karten

    private var heroCard: some View {
        NovaGlowCard(glow: .magenta, from: UnitPoint(x: 0.3, y: 0.45), strength: 0.9, padding: 22, reach: 0.8) {
            NovaMonoLabel(text: "Gedächtnis", icon: "brain.head.profile", color: NovaInk.text)
            HStack(alignment: .center, spacing: 14) {
                NovaDotNumber(value: store.facts.count, dot: 6)
                Text(store.facts.count == 1 ? "Ding, das Nova\nüber dich weiß" : "Dinge, die Nova\nüber dich wissen")
                    .font(.novaLight(20))
                    .foregroundColor(NovaInk.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 22)
            Text("Nova lernt aus jedem Gespräch von selbst. Für alle Modelle, auf deinem Server gespeichert.")
                .font(.novaSystem(size: 14))
                .foregroundColor(NovaInk.text.opacity(0.66))
                .padding(.top, 18)
        }
    }

    private var nameCard: some View {
        NovaGlowCard(padding: 18) {
            NovaSettingRow(icon: "person", title: "Dein Name", detail: "Wie Nova dich begrüßt.") { EmptyView() }
            HStack(spacing: 10) {
                NovaField(placeholder: "Name", text: $nameDraft)
                Button {
                    savingName = true
                    let n = nameDraft
                    Task {
                        let ok = await store.saveName(n)
                        nameNote = ok ? "Gemerkt." : "Konnte nicht gespeichert werden."
                        savingName = false
                    }
                } label: {
                    Text("Sichern")
                        .font(.novaSystem(size: 15, weight: .medium))
                        .foregroundColor(canSaveName ? NovaInk.text : NovaInk.text3)
                        .padding(.horizontal, 18)
                        .frame(height: 50)
                        .overlay(Capsule().stroke(NovaInk.line, lineWidth: 1))
                }
                .buttonStyle(NovaPressStyle())
                .disabled(!canSaveName || savingName)
            }
            .padding(.top, 12)
            if let nameNote {
                Text(nameNote).font(.novaSystem(size: 13)).foregroundColor(NovaInk.text2).padding(.top, 8)
            }
        }
    }

    private var canSaveName: Bool {
        let n = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return !n.isEmpty && n != (store.userName ?? "")
    }

    private var rememberCard: some View {
        NovaGlowCard(padding: 18) {
            Text("Etwas merken")
                .font(.novaLight(24))
                .tracking(-0.4)
                .foregroundColor(NovaInk.text)
            Text("Ein Satz genügt. Meist reicht es, es Nova einfach zu sagen.")
                .font(.novaSystem(size: 13))
                .foregroundColor(NovaInk.text2)
                .padding(.top, 2)
            NovaField(placeholder: "Ich trinke gern dunkel gerösteten Kaffee", text: $remember)
                .padding(.top, 12)
            NovaPillButton(title: "Merken", icon: "plus", light: true,
                           enabled: !remember.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                           loading: saving) {
                saving = true
                let t = remember
                Task {
                    let ok = await store.addFact(t)
                    if ok { remember = "" }
                    rememberNote = ok ? "Gemerkt." : "Konnte nicht gespeichert werden."
                    saving = false
                }
            }
            .padding(.top, 10)
            if let rememberNote {
                Text(rememberNote).font(.novaSystem(size: 13)).foregroundColor(NovaInk.text2).padding(.top, 8)
            }
        }
    }

    // MARK: Liste

    @ViewBuilder
    private var listSection: some View {
        NovaSectionLabel(text: "Gespeichert · \(store.facts.count)", action: "Aktualisieren") {
            Task { await store.refreshCore() }
        }
        NovaField(placeholder: "Erinnerungen durchsuchen", text: $query, icon: "magnifyingglass")
        if !store.groups.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    NovaChip(text: "Alle", selected: filter == nil) { filter = nil }
                    ForEach(store.groups) { g in
                        NovaChip(text: "\(NovaNames.category(g.id)) \(g.facts.count)", selected: filter == g.id) {
                            filter = (filter == g.id) ? nil : g.id
                        }
                    }
                }
            }
        }
        if store.facts.isEmpty {
            NovaGlowCard {
                Text("Noch nichts gelernt. Sag Nova zum Beispiel: „Ich bin allergisch gegen Nüsse.“ Sie merkt sich das von selbst.")
                    .font(.novaSystem(size: 15))
                    .foregroundColor(NovaInk.text2)
            }
        } else if visible.isEmpty {
            Text("Nichts gefunden.")
                .font(.novaSystem(size: 15))
                .foregroundColor(NovaInk.text2)
                .padding(.top, 8)
        } else {
            NovaGlowCard(padding: 6) {
                ForEach(Array(visible.enumerated()), id: \.element.id) { index, fact in
                    if index > 0 { Divider().background(NovaInk.line).padding(.horizontal, 14) }
                    factRow(fact)
                }
            }
        }
    }

    private func factRow(_ f: NovaFact) -> some View {
        HStack(alignment: .top, spacing: 12) {
            NovaIconBadge(systemName: NovaNames.categoryIcon(f.category), size: 38)
            VStack(alignment: .leading, spacing: 4) {
                Text(f.text)
                    .font(.novaSystem(size: 16))
                    .foregroundColor(NovaInk.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(meta(f))
                    .font(.novaMono)
                    .tracking(0.6)
                    .foregroundColor(NovaInk.text3)
            }
            Spacer(minLength: 4)
            Menu {
                Button { editText = f.text; editing = f } label: { Label("Korrigieren", systemImage: "pencil") }
                Button(role: .destructive) { forgetting = f } label: { Label("Vergessen", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.novaSystem(size: 16, weight: .medium))
                    .foregroundColor(NovaInk.text2)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Mehr zu diesem Eintrag")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
    }

    private func meta(_ f: NovaFact) -> String {
        var parts = [NovaNames.category(f.category), NovaNames.source(f.source)]
        if f.ts > 0 { parts.append(Self.relative.localizedString(for: Date(timeIntervalSince1970: f.ts), relativeTo: Date())) }
        if f.confidence < 0.6 { parts.append("vermutet") }
        return parts.joined(separator: " · ").uppercased()
    }

    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.unitsStyle = .short
        return f
    }()
}
