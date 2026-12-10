// Nova - NovaRootView.swift
// Rahmen der Nova-Oberfläche: fünf Bildschirme (Home, Modi, Gedächtnis, Geräte, KI), schwebende Leiste unten.
// Die bisherige Sprachansicht (VoiceAgentView) bleibt als einzige Instanz eingebaut, weil sie die Sprachsitzung
// verdrahtet (Wake-Word, TTS, Brille). Sie ist unsichtbar, bis "Gespräch öffnen" gedrückt wird.

import SwiftUI

enum NovaTab: Int, CaseIterable, Identifiable {
    case home, modes, memory, devices, ai
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .modes: return "Modi"
        case .memory: return "Gedächtnis"
        case .devices: return "Geräte"
        case .ai: return "KI"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house"
        case .modes: return "square.grid.2x2"
        case .memory: return "brain.head.profile"
        case .devices: return "laptopcomputer.and.iphone"
        case .ai: return "sparkles"
        }
    }
}

enum NovaSheet: String, Identifiable {
    case settings, history, meetings
    var id: String { rawValue }
}

struct NovaTabBar: View {
    @Binding var selected: NovaTab
    @Namespace private var ball

    var body: some View {
        HStack(spacing: 0) {
            ForEach(NovaTab.allCases) { tab in
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) { selected = tab }
                } label: {
                    ZStack {
                        if selected == tab {
                            Circle().fill(NovaInk.text).matchedGeometryEffect(id: "ball", in: ball)
                        }
                        Image(systemName: tab.icon)
                            .font(.system(size: 21, weight: .regular))
                            .foregroundColor(selected == tab ? Color(novaHex: 0x0A0A0B) : NovaInk.text2)
                    }
                    .frame(width: 54, height: 54)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(selected == tab ? .isSelected : [])
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 34, style: .continuous).fill(NovaInk.raised.opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 34, style: .continuous).stroke(NovaInk.line, lineWidth: 1)
        )
        .padding(.horizontal, 22)
        .padding(.bottom, 6)
    }
}

struct NovaRootView: View {
    @EnvironmentObject var settingsManager: SettingsManager
    @EnvironmentObject var glassesManager: GlassesManager
    @EnvironmentObject var conversationManager: ConversationManager

    @StateObject private var store = NovaStore()
    @State private var tab: NovaTab = .home
    @State private var sheet: NovaSheet?
    @State private var showConversation = false

    private var connectionKey: String {
        settingsManager.settings.openAIBaseURL + "|" + settingsManager.settings.openAIAPIKey
    }

    var body: some View {
        ZStack {
            NovaInk.page.ignoresSafeArea()

            screen
                .environmentObject(store)
                .transition(.opacity)

            VStack {
                Spacer()
                NovaTabBar(selected: $tab)
            }
            .ignoresSafeArea(.keyboard)

            // Die eine VoiceAgentView: unsichtbar und winzig, solange der Nova-Home-Bildschirm führt.
            VoiceAgentView()
                .frame(maxWidth: showConversation ? CGFloat.infinity : 1, maxHeight: showConversation ? CGFloat.infinity : 1)
                .clipped()
                .opacity(showConversation ? 1 : 0)
                .allowsHitTesting(showConversation)
                .accessibilityHidden(!showConversation)
                .zIndex(showConversation ? 10 : -1)

            if showConversation {
                VStack {
                    Spacer()
                    Button {
                        showConversation = false
                    } label: {
                        Label("Zurück zu Nova", systemImage: "chevron.down")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(NovaInk.text)
                            .padding(.horizontal, 20)
                            .frame(height: 46)
                            .background(Capsule().fill(NovaInk.raised))
                            .overlay(Capsule().stroke(NovaInk.line, lineWidth: 1))
                    }
                    .padding(.bottom, 24)
                }
                .zIndex(11)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: tab)
        .task(id: connectionKey) {
            store.api = NovaAPI(settings: settingsManager.settings)
            while !Task.isCancelled {
                await store.refreshCore()
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .settings:
                SettingsView()
                    .environmentObject(settingsManager)
                    .environmentObject(glassesManager)
            case .history:
                ConversationListView()
                    .environmentObject(settingsManager)
                    .environmentObject(glassesManager)
                    .environmentObject(conversationManager)
            case .meetings:
                MeetingsView()
                    .environmentObject(settingsManager)
                    .environmentObject(glassesManager)
            }
        }
    }

    @ViewBuilder
    private var screen: some View {
        switch tab {
        case .home:
            NovaHomeView(openConversation: { showConversation = true },
                         goTo: { tab = $0 },
                         openSheet: { sheet = $0 })
        case .modes:
            NovaModesView()
        case .memory:
            NovaMemoryView()
        case .devices:
            NovaDevicesView(openSheet: { sheet = $0 })
        case .ai:
            NovaAIView(openSheet: { sheet = $0 })
        }
    }
}
