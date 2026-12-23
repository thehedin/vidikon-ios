import Combine
import Foundation
import LocalAuthentication

/// Замок только на текущий сеанс: вход в фон не запирает снова и не сбивает неудачу.
final class AppLock: ObservableObject {
    @Published private(set) var isLocked: Bool

    /// Блокируем при старте, если защита была включена в настройках или если
    /// настройки не удалось прочитать: безопаснее показать экран блокировки,
    /// чем пропустить в кабинет с неизвестным состоянием PIN.
    init(pinEnabled: Bool) {
        isLocked = pinEnabled
    }

    /// Вызывается, когда настройки PIN стали доступны после старта.
    /// Если защита включена, а мы уже открыли экран (ошибка чтения при init),
    /// запираем. Разблокированное состояние намеренно не трогаем.
    func lockIfNeeded(pinEnabled: Bool) {
        if pinEnabled {
            isLocked = true
        }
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
