import SwiftUI

@main
struct VidikonApp: App {
    private let lock: AppLock
    private let engine: NotificationEngine
    private let model: VidikonModel

    init() {
        if WipeState.isPending() {
            _ = WipeService().recoverIfNeeded()
        }
        let settings = PinStore().settings()
        lock = AppLock(pinEnabled: settings.enabled && settings.hasPin && !settings.corrupted)
        engine = NotificationEngine()
        engine.registerBackgroundTasks()
        if !WipeState.isPending() {
            engine.scheduleIfNeeded()
        }
        model = VidikonModel()
    }

    var body: some Scene {
        WindowGroup {
            VidikonRoot()
                .preferredColorScheme(.light)
                .environmentObject(lock)
                .environmentObject(model)
        }
    }
}
