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
            switch phase {
            case .active:
                lock.scenePhaseChanged(.active)
            case .inactive:
                lock.scenePhaseChanged(.inactive)
            case .background:
                lock.scenePhaseChanged(.background)
            @unknown default:
                break
            }
        }
    }

    @Environment(\.scenePhase) private var scenePhase
}
