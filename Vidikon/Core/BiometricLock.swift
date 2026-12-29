import Combine
import Foundation
import LocalAuthentication

/// Замок ставится при старте и повторно при уходе сцены в фон, если включён PIN.
final class AppLock: ObservableObject {
    @Published private(set) var isLocked: Bool

    /// Блокируем при старте, если защита была включена в настройках или если
    /// настройки не удалось прочитать: безопаснее показать экран блокировки,
    /// чем пропустить в кабинет с неизвестным состоянием PIN.
    init(pinEnabled: Bool) {
        isLocked = pinEnabled
    }

    /// Привести состояние замка к актуальным настройкам (после восстановления
    /// чтения Keychain): не оставить пользователя запертым без PIN и не
    /// открыть кабинет, если PIN всё-таки включён.
    func sync(pinEnabled: Bool) {
        isLocked = pinEnabled
    }

    func unlock() {
        isLocked = false
    }

    /// Уход приложения в фон: PIN снова требуется при возврате.
    func lock() {
        isLocked = true
    }
}

/// Повторная блокировка при уходе сцены с переднего плана: требуется только
/// при включённом PIN и исправной защите (повреждённая защита показывается
/// отдельным экраном восстановления, а не PIN-замком).
func pinLockShouldEngageOnSceneChange(
    sceneActive: Bool,
    pinEnabled: Bool,
    corrupted: Bool
) -> Bool {
    !sceneActive && pinEnabled && !corrupted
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
