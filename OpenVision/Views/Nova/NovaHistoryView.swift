// Nova - NovaHistoryView.swift
// Verlauf: frühere Gespräche mit Suche, Ansehen und Löschen. Deutsch, im Nova-Look.

import SwiftUI

struct NovaHistoryView: View {
    @EnvironmentObject var conversationManager: ConversationManager
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var confirmAll = false

    private var shown: [Conversation] {
        conversationManager.search(query.trimmingCharacters(in: .whitespacesAndNewlines))
            .sorted { $0.lastActivityAt > $1.lastActivityAt }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                NovaInk.page.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 12) {
                        NovaScreenTitle(title: "Verlauf", subtitle: "Deine früheren Gespräche mit Nova.")
                        NovaField(placeholder: "Suchen", text: $query, icon: "magnifyingglass")
                        if shown.isEmpty {
                            NovaGlowCard(padding: 18) {
                                Text(query.isEmpty ? "Noch keine Gespräche. Sag „Hey Nova“ und frag etwas."
                                                   : "Nichts gefunden.")
                                    .font(.novaSystem(size: 15)).foregroundColor(NovaInk.text2)
                            }
                        } else {
                            NovaGlowCard(padding: 6) {
                                ForEach(shown) { c in
                                    NavigationLink {
                                        NovaConversationDetail(conversation: c)
                                    } label: { row(c) }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button("Löschen", role: .destructive) { conversationManager.deleteConversation(c) }
                                    }
                                    if c.id != shown.last?.id { Divider().background(NovaInk.line).padding(.horizontal, 14) }
                                }
                            }
                            NovaGhostPill(title: "Alle löschen", icon: "trash", destructive: true) { confirmAll = true }
                                .padding(.top, 6)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 30)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Fertig") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        // Frischer Anfang: die nächste Frage startet einen neuen Eintrag ohne alten Kontext.
                        conversationManager.startNewConversation()
                        ConversationContext.shared.clear()
                    } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Neues Gespräch beginnen")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Den ganzen Verlauf löschen?", isPresented: $confirmAll, titleVisibility: .visible) {
                Button("Alles löschen", role: .destructive) { conversationManager.deleteAllConversations() }
                Button("Abbrechen", role: .cancel) {}
            }
        }
    }

    private func row(_ c: Conversation) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(c.title).font(.novaSystem(size: 16, weight: .medium)).foregroundColor(NovaInk.text).lineLimit(2)
            if let last = c.messages.last(where: { $0.role == .assistant }) {
                Text(last.content).font(.novaSystem(size: 14)).foregroundColor(NovaInk.text2).lineLimit(2)
            }
            Text(c.lastActivityAt.formatted(.dateTime.locale(Locale(identifier: "de_DE")).day().month().hour().minute()))
                .font(.novaMono).foregroundColor(NovaInk.text3).padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct NovaConversationDetail: View {
    let conversation: Conversation

    var body: some View {
        ZStack {
            NovaInk.page.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(conversation.messages.filter { $0.role == .user || $0.role == .assistant }) { m in
                        HStack {
                            if m.role == .user { Spacer(minLength: 40) }
                            Text(m.content)
                                .font(.novaSystem(size: 16))
                                .foregroundColor(NovaInk.text)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .fill(m.role == .user ? NovaGlow.magenta.core.opacity(0.35) : NovaInk.raised))
                            if m.role != .user { Spacer(minLength: 40) }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel((m.role == .user ? "Du: " : "Nova: ") + m.content)
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle(conversation.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
