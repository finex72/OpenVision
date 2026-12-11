// Nova - NovaRootView.swift
// Rahmen der Nova-Oberfläche: fünf Bildschirme (Home, Modi, Gedächtnis, Geräte, KI), schwebende Leiste unten.
// Die Sprachsitzung hängt an NovaVoiceHost (unsichtbar, ohne Animationen); die Gesprächsansicht ist NovaConversationView.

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
                            .font(.novaSystem(size: 21, weight: .regular))
                            .foregroundColor(selected == tab ? NovaInk.onText : NovaInk.text2)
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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var store = NovaStore()
    @ObservedObject private var live = NovaLive.shared
    @AppStorage("novaAppearance") private var appearance = "system"
    @State private var tab: NovaTab = .home
    @State private var sheet: NovaSheet?
    @State private var showConversation = false

    private var connectionKey: String {
        settingsManager.settings.openAIBaseURL + "|" + settingsManager.settings.openAIAPIKey
    }

    private var scheme: ColorScheme? {
        switch appearance {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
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

            NovaVoiceHost()

            if showConversation {
                NovaConversationView(close: { showConversation = false },
                                     openSettings: { showConversation = false; sheet = .settings })
                    .environmentObject(store)
                    .transition(.move(edge: .bottom))
                    .zIndex(10)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: tab)
        .animation(.easeInOut(duration: 0.25), value: showConversation)
        .preferredColorScheme(scheme)
        // Dynamic Type: die Schriftgrößen werden beim Zeichnen berechnet, deshalb bei einer Änderung neu aufbauen.
        .id(dynamicTypeSize)
        .onChange(of: live.phase) { old, new in
            if let e = NovaHapticLogic.event(from: old, to: new) { NovaHaptics.play(e) }
        }
        .task(id: connectionKey) {
            // Nova spricht das Brain über die OpenAI-kompatible Schnittstelle. Steht dort Adresse und Token, der gewählte
            // Anbieter aber noch auf einem unkonfigurierten Standard (z. B. OpenClaw), wäre Start gesperrt: umstellen.
            let cfg = settingsManager.settings
            if cfg.aiBackend != .openAI, !cfg.isCurrentBackendConfigured, !cfg.openAIBaseURL.isEmpty, !cfg.openAIAPIKey.isEmpty {
                settingsManager.settings.aiBackend = .openAI
            }
            store.api = NovaAPI(settings: settingsManager.settings)
            JobsStore.shared.configure(api: store.api)
            JobsStore.shared.setActive(scenePhase == .active)
            while !Task.isCancelled {
                await store.refreshCore()
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
        .onChange(of: scenePhase) { _, new in JobsStore.shared.setActive(new == .active) }
        .sheet(item: $sheet) { item in
            switch item {
            case .settings:
                NovaSettingsView()
                    .environmentObject(store)
                    .environmentObject(settingsManager)
                    .environmentObject(glassesManager)
            case .history:
                NovaHistoryView()
                    .environmentObject(store)
                    .environmentObject(settingsManager)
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
