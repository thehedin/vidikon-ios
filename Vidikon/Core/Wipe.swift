import Foundation

enum WipeState {
    static let suiteName = "vidikon_wipe"
    static let key = "wipe_pending"

    static func isPending(_ defaults: UserDefaults = store()) -> Bool {
        if defaults.bool(forKey: key) { return true }
        // В прошлый запуск suite мог быть недоступен, и маркер ушёл в standard:
        // без этой проверки неполный wipe не восстановился бы.
        return UserDefaults.standard.bool(forKey: key)
    }

    @discardableResult
    static func markPending(_ defaults: UserDefaults = store()) -> Bool {
        defaults.set(true, forKey: key)
        return defaults.synchronize()
    }

    @discardableResult
    static func clear(_ defaults: UserDefaults = store()) -> Bool {
        defaults.removeObject(forKey: key)
        // Маркер мог остаться в standard от прошлого запуска с недоступным suite.
        UserDefaults.standard.removeObject(forKey: key)
        return defaults.synchronize()
    }

    private static func store() -> UserDefaults {
        UserDefaults(suiteName: suiteName) ?? .standard
    }
}

enum WipeMessage {
    static let markFailed = "Не удалось начать удаление данных. Попробуйте ещё раз."
    static let incomplete = "Не удалось полностью удалить данные. Перезапустите приложение."
    static let stillDeleting = "Данные ещё удаляются. Дождитесь окончания удаления или перезапустите приложение."
}

enum WipeOutcome: Equatable {
    case markFailed
    case incomplete
    case completed
}

struct WipeActions {
    var cancelBackground: () -> Void
    var markPending: () -> Bool
    var restoreAfterMarkFailed: () -> Void
    var clearLegacy: () -> Bool
    var clearProfiles: () -> Bool
    var clearNotifications: () -> Bool
    var cancelDelivered: () -> Void
    var clearPin: () -> Bool
    var clearMarker: () -> Bool
    var lock: (() -> Void) -> Void
}

func performWipe(_ actions: WipeActions) -> WipeOutcome {
    // Маркер ставим до отмены фона: иначе неудачный старт wipe снимет
    // расписание, а данные останутся на месте.
    guard actions.markPending() else {
        actions.restoreAfterMarkFailed()
        return .markFailed
    }
    actions.cancelBackground()
    return finishWipe(actions)
}

func finishWipe(_ actions: WipeActions) -> WipeOutcome {
    let credentials = actions.clearLegacy()
    let profiles = actions.clearProfiles()
    var notifications = false
    actions.lock {
        notifications = actions.clearNotifications()
        actions.cancelDelivered()
    }
    if !credentials || !profiles || !notifications { return .incomplete }
    if !actions.clearPin() { return .incomplete }
    if !actions.clearMarker() { return .incomplete }
    return .completed
}

func wipeUserMessage(_ outcome: WipeOutcome) -> String? {
    switch outcome {
    case .markFailed: return WipeMessage.markFailed
    case .incomplete: return WipeMessage.incomplete
    case .completed: return nil
    }
}

final class WipeService {
    private let legacy = LegacyCredentialStore()
    private let profiles: ProfileStore
    private let notifications = NotificationStateStore()
    private let pin = PinStore()
    private let engine = NotificationEngine()

    /// Один экземпляр хранилища с моделью: иначе wipe чистит кэш lastKnown
    /// своего экземпляра, а модель при сбое Keychain вернёт стёртых абонентов.
    init(profiles: ProfileStore = ProfileStore()) {
        self.profiles = profiles
    }

    func wipe() -> WipeOutcome {
        performWipe(makeActions(mark: true))
    }

    func recoverIfNeeded() -> Bool {
        guard WipeState.isPending() else { return true }
        return finishWipe(makeActions(mark: false)) == .completed
    }

    private func makeActions(mark: Bool) -> WipeActions {
        WipeActions(
            cancelBackground: { self.engine.cancel() },
            markPending: {
                // Поколение двигаем под тем же lock, что и запись миграции:
                // иначе migrateLegacy успеет записать пару после wipe.
                ProfileMutationEpoch.bumpUnderProfilesLock()
                return mark ? WipeState.markPending() : true
            },
            restoreAfterMarkFailed: {
                _ = WipeState.clear()
                self.engine.scheduleIfNeeded()
            },
            clearLegacy: { self.legacy.clear() },
            clearProfiles: { self.profiles.clear() },
            clearNotifications: { self.notifications.clear() },
            cancelDelivered: { NotificationPoster.removeAll() },
            clearPin: { self.pin.clear() },
            clearMarker: { WipeState.clear() },
            lock: { body in
                VidikonLocks.notifications.lock()
                body()
                VidikonLocks.notifications.unlock()
            }
        )
    }
}
