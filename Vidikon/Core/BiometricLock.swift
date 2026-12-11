import Combine
import Foundation
import LocalAuthentication

enum AppScenePhase {
    case active
    case inactive
    case background
}

/// Замок только на холодном старте: уход в фон не запирает снова и не считает неудачи.
final class AppLock: ObservableObject {
    @Published private(set) var isLocked: Bool

    init(pinEnabled: Bool) {
        isLocked = pinEnabled
    }

    func unlock() {
        isLocked = false
    }

    func scenePhaseChanged(_ phase: AppScenePhase) {
        switch phase {
        case .active, .inactive, .background:
            break
        }
    }
}

enum BiometricAuth {
    static func evaluate(reason: String = "Вход в «Видикон»") async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            return false
        }
        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { ok, _ in
                continuation.resume(returning: ok)
            }
        }
    }
}
