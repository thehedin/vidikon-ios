import SwiftUI

/// Корень приложения до экранов кабинета. Замок решается один раз при холодном старте.
struct RootView: View {
    @EnvironmentObject private var lock: AppLock

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()
            Text("Видикон")
                .font(.largeTitle)
                .foregroundStyle(.black)
        }
        .onChange(of: scenePhase) { phase in
            lock.scenePhaseChanged(phase)
        }
    }

    @Environment(\.scenePhase) private var scenePhase
}
