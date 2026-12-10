// OpenVision - MainTabView.swift
// Hauptansicht: die Nova-Oberfläche (Home, Modi, Gedächtnis, Geräte, KI) und die Fast-Kamera-Schleife.

import SwiftUI

struct MainTabView: View {
    // MARK: - Environment

    @EnvironmentObject var settingsManager: SettingsManager
    @EnvironmentObject var glassesManager: GlassesManager
    @EnvironmentObject var conversationManager: ConversationManager
    @Environment(\.scenePhase) private var scenePhase

    // MARK: - Body

    var body: some View {
        NovaRootView()
            // Fast-Kamera: läuft nur bei aktiver App und eingeschaltetem Schalter; jede Änderung startet die Schleife neu.
            .task(id: "\(settingsManager.settings.fastCameraEnabled)-\(settingsManager.settings.fastCameraInterval)-\(scenePhase == .active)") {
                guard scenePhase == .active, settingsManager.settings.fastCameraEnabled else { return }
                await FastCameraService.run(settings: settingsManager, glasses: glassesManager)
            }
    }
}

#Preview {
    MainTabView()
        .environmentObject(SettingsManager.shared)
        .environmentObject(GlassesManager.shared)
        .environmentObject(ConversationManager.shared)
        .preferredColorScheme(.dark)
}
