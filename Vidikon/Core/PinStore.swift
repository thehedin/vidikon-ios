import CommonCrypto
import Foundation
import Security

/// Доступ к записи PIN: в приложении — Keychain, в тестах — память.
protocol PinBlobStorage: AnyObject {
    func write(data: Data) -> Bool
    func readDetailed() -> KeychainStore.ReadResult
    func delete() -> Bool
}

final class KeychainPinBlobStorage: PinBlobStorage {
    func write(data: Data) -> Bool {
        KeychainStore.write(service: PinStore.service, account: "record", data: data)
    }

    func readDetailed() -> KeychainStore.ReadResult {
        KeychainStore.readDetailed(service: PinStore.service, account: "record")
    }

    func delete() -> Bool {
        KeychainStore.delete(service: PinStore.service, account: "record")
    }
}

final class PinStore {
    static let service = "tv.vidikon.lk.pin"
    static let recordVersion = 2
    private let iterations: UInt32 = 120_000
    static let minIterations = 10_000
    static let maxIterations = 1_000_000

    static func allowedIterations(_ value: Int?) -> UInt32? {
        let rounds = value ?? 120_000
        guard rounds >= minIterations, rounds <= maxIterations else { return nil }
        return UInt32(rounds)
    }
    private let keyLength = 32
    private let saltLength = 16
    private let storage: PinBlobStorage
    /// Монотонные часы паузы: перевод стенных часов вперёд её не снимает.
    private let uptime: () -> TimeInterval
    /// Стенные часы переживают ребут: по ним видно, что пауза уже истекла,
    /// даже если до перезагрузки remaining никто не читал.
    private let wallNow: () -> TimeInterval
    /// Если запись счётчика не удалась, лимит держим в памяти процесса:
    /// PinStore создаётся заново на каждую проверку, иначе следующий
    /// экземпляр прочитал бы старую запись и снял паузу.
    private static var unsavedFailures: Int?
    private static var unsavedLockoutRemaining: TimeInterval = 0
    private static var unsavedLockoutStarted: TimeInterval = 0
    private static var unsavedLockoutStartedWall: TimeInterval = 0

    /// Старые ключи UserDefaults: переносим в Keychain один раз и больше не читаем.
    private static let attemptsKey = "vidikon.pin.failedAttempts"
    private static let blockedUntilKey = "vidikon.pin.blockedUntil"

    init(
        storage: PinBlobStorage = KeychainPinBlobStorage(),
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        wallNow: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }
    ) {
        self.storage = storage
        self.uptime = uptime
        self.wallNow = wallNow
    }

    func settings() -> SecuritySettings {
        #if DEBUG
        // Демо-режим скриншотов: Keychain в UI-тестах недоступен, и
        // fail-closed замок перекрыл бы весь интерфейс. Только DEBUG + явный
        // launch-argument, в обычной сборке ветки нет.
        if DemoMode.isEnabled { return SecuritySettings() }
        #endif
        VidikonLocks.pin.lock()
        defer { VidikonLocks.pin.unlock() }
        // Сбой Keychain ≠ «PIN не задан»: fail-closed, иначе замок молча снялся бы.
        let data: Data
        switch storage.readDetailed() {
        case .found(let found): data = found
        case .missing: return SecuritySettings()
        case .failed: return SecuritySettings(corrupted: true)
        }
        guard let record = try? JSONDecoder().decode(PinRecord.self, from: data) else {
            return SecuritySettings(corrupted: true)
        }
        // Непустая, но не декодируемая запись (или чужой kdf) = тот же
        // самозамок без входа: verify такое всё равно не примет.
        let salt = Data(base64Encoded: record.salt)
        let hash = Data(base64Encoded: record.hash)
        // Неверная длина = запись не от того формата: вход по ней всё равно
        // невозможен, лучше показать экран сброса, чем мёртвый замок.
        let rounds = Self.allowedIterations(record.iterations)
        let hasPin = record.kdf == "PBKDF2WithHmacSHA256" &&
            salt?.count == saltLength && hash?.count == keyLength &&
            rounds != nil
        if record.enabled && !hasPin { return SecuritySettings(corrupted: true) }
        return SecuritySettings(
            enabled: record.enabled,
            hasPin: hasPin,
            biometricEnabled: record.biometric && hasPin
        )
    }

    func enable(pin: String) -> Bool { writePin(pin, enabled: true) }

    func setPin(_ pin: String) -> Bool { writePin(pin, enabled: true) }

    func disable() -> Bool {
        VidikonLocks.pin.lock()
        defer { VidikonLocks.pin.unlock() }
        switch storage.readDetailed() {
        case .missing: return true
        case .failed: return false
        case .found: break
        }
        let record = PinRecord(
            version: Self.recordVersion,
            enabled: false,
            kdf: "PBKDF2WithHmacSHA256",
            iterations: Int(iterations),
            salt: "",
            hash: "",
            biometric: false
        )
        guard let data = try? JSONEncoder().encode(record) else { return false }
        let saved = storage.write(data: data)
        if saved {
            clearUnsavedLockout()
            clearLegacyAttemptDefaults()
        }
        return saved
    }

    func verify(pin: String) -> Bool {
        VidikonLocks.pin.lock()
        defer { VidikonLocks.pin.unlock() }
        // Неформатный PIN не может быть верным, но и лимит на него не тратим.
        guard Self.isValidPin(pin) else { return false }
        guard var record = loadRecordLocked() else { return false }
        migrateAttemptsLocked(&record)
        applyUnsavedLockout(&record)
        // После серии ошибок проверку приостанавливаем: 4 цифры слишком легко
        // перебрать, а PBKDF2 не запускаем вовсе, пока действует пауза.
        if lockoutRemainingLocked(&record) > 0 { return false }
        let ok = verifyLocked(pin: pin, record: record)
        if ok {
            record.failedAttempts = 0
            record.lockoutRemaining = 0
            record.lockoutStartedUptime = 0
            record.lockoutStartedWall = 0
            if saveRecordLocked(record) {
                clearUnsavedLockout()
                clearLegacyAttemptDefaults()
            } else {
                // PIN верный, запись не удалась: лимит в памяти снимаем,
                // иначе следующий verify снова увидит паузу.
                Self.unsavedFailures = 0
                Self.unsavedLockoutRemaining = 0
                Self.unsavedLockoutStarted = 0
                Self.unsavedLockoutStartedWall = 0
            }
        } else {
            let failures = (record.failedAttempts ?? 0) + 1
            record.failedAttempts = failures
            let delay = Self.lockoutDelay(failures: failures)
            record.lockoutRemaining = delay
            record.lockoutStartedUptime = delay > 0 ? uptime() : 0
            record.lockoutStartedWall = delay > 0 ? wallNow() : 0
            if saveRecordLocked(record) {
                clearUnsavedLockout()
                clearLegacyAttemptDefaults()
            } else {
                // Сбой записи не снимает лимит: держим счётчик в памяти.
                Self.unsavedFailures = failures
                Self.unsavedLockoutRemaining = delay
                Self.unsavedLockoutStarted = record.lockoutStartedUptime ?? 0
                Self.unsavedLockoutStartedWall = record.lockoutStartedWall ?? 0
            }
        }
        return ok
    }

    /// Остаток паузы после серии неверных PIN, секунды.
    func lockoutRemaining() -> TimeInterval {
        VidikonLocks.pin.lock()
        defer { VidikonLocks.pin.unlock() }
        guard var record = loadRecordLocked() else { return 0 }
        migrateAttemptsLocked(&record)
        applyUnsavedLockout(&record)
        return lockoutRemainingLocked(&record)
    }

    private func verifyLocked(pin: String, record: PinRecord) -> Bool {
        if record.salt.isEmpty || record.hash.isEmpty {
            // Пустая запись ничего не подтверждает, даже если PIN «выключен».
            return false
        }
        guard let rounds = Self.allowedIterations(record.iterations),
              record.kdf == "PBKDF2WithHmacSHA256",
              let salt = Data(base64Encoded: record.salt),
              salt.count == saltLength,
              let stored = Data(base64Encoded: record.hash),
              stored.count == keyLength,
              let actual = hash(pin: pin, salt: salt, iterations: rounds)
        else { return false }
        return constantTimeEqual([UInt8](actual), [UInt8](stored))
    }

    func setBiometricEnabled(_ enabled: Bool) -> Bool {
        VidikonLocks.pin.lock()
        defer { VidikonLocks.pin.unlock() }
        guard var record = loadRecordLocked() else { return false }
        record.biometric = enabled
        return saveRecordLocked(record)
    }

    func clear() -> Bool {
        VidikonLocks.pin.lock()
        defer { VidikonLocks.pin.unlock() }
        let deleted = storage.delete()
        if deleted {
            clearUnsavedLockout()
            clearLegacyAttemptDefaults()
        }
        return deleted
    }

    private func loadRecordLocked() -> PinRecord? {
        switch storage.readDetailed() {
        case .found(let data):
            return try? JSONDecoder().decode(PinRecord.self, from: data)
        case .missing, .failed:
            return nil
        }
    }

    private func saveRecordLocked(_ record: PinRecord) -> Bool {
        var copy = record
        copy.version = Self.recordVersion
        if copy.iterations == nil { copy.iterations = Int(iterations) }
        guard let encoded = try? JSONEncoder().encode(copy) else { return false }
        return storage.write(data: encoded)
    }

    /// Перенос счётчика из UserDefaults: иначе обновление снимало бы уже
    /// набранный лимит, а переустановка по-прежнему обходила бы его.
    private func migrateAttemptsLocked(_ record: inout PinRecord) {
        if record.failedAttempts != nil { return }
        let failures = UserDefaults.standard.integer(forKey: Self.attemptsKey)
        let blockedUntil = UserDefaults.standard.double(forKey: Self.blockedUntilKey)
        record.failedAttempts = failures
        let wallLeft = max(0, blockedUntil - Date().timeIntervalSince1970)
        if wallLeft > 0 {
            record.lockoutRemaining = wallLeft
            record.lockoutStartedUptime = uptime()
            record.lockoutStartedWall = wallNow()
        }
        // Неудачная миграционная запись не должна стирать уже набранный лимит.
        if saveRecordLocked(record) {
            clearLegacyAttemptDefaults()
        } else if (record.lockoutRemaining ?? 0) > 0 || (record.failedAttempts ?? 0) > 0 {
            Self.unsavedFailures = record.failedAttempts
            Self.unsavedLockoutRemaining = record.lockoutRemaining ?? 0
            Self.unsavedLockoutStarted = record.lockoutStartedUptime ?? 0
            Self.unsavedLockoutStartedWall = record.lockoutStartedWall ?? 0
        }
    }

    private func lockoutRemainingLocked(_ record: inout PinRecord) -> TimeInterval {
        let remaining = record.lockoutRemaining ?? 0
        guard remaining > 0 else { return 0 }
        let started = record.lockoutStartedUptime ?? 0
        let now = uptime()
        // Перезагрузка сбрасывает uptime: не даём обойти паузу ребутом
        // и переякориваем отсчёт, иначе 30 с могли бы длиться до прежнего uptime.
        if now < started {
            // Ребут сбрасывает uptime. Стенные часы переживают перезагрузку:
            // если реальное время паузы уже вышло, не воскрешаем исходный remaining.
            let wallStarted = record.lockoutStartedWall ?? 0
            if wallStarted > 0 {
                let wallElapsed = wallNow() - wallStarted
                if wallElapsed >= remaining {
                    record.lockoutRemaining = 0
                    record.lockoutStartedUptime = 0
                    record.lockoutStartedWall = 0
                    _ = saveRecordLocked(record)
                    return 0
                }
            }
            // Пауза ещё жива: ребут не должен дать её обойти.
            let left = wallStarted > 0 ? max(0, remaining - max(0, wallNow() - wallStarted)) : remaining
            record.lockoutStartedUptime = now
            record.lockoutRemaining = left
            record.lockoutStartedWall = wallNow() - (remaining - left)
            if saveRecordLocked(record) {
                if Self.unsavedFailures != nil {
                    Self.unsavedLockoutStarted = now
                    Self.unsavedLockoutRemaining = left
                    Self.unsavedLockoutStartedWall = record.lockoutStartedWall ?? 0
                }
            } else {
                Self.unsavedFailures = record.failedAttempts
                Self.unsavedLockoutRemaining = left
                Self.unsavedLockoutStarted = now
                Self.unsavedLockoutStartedWall = record.lockoutStartedWall ?? 0
            }
            return left
        }
        let left = max(0, remaining - (now - started))
        if left == 0, remaining > 0 {
            record.lockoutRemaining = 0
            record.lockoutStartedUptime = 0
            record.lockoutStartedWall = 0
            _ = saveRecordLocked(record)
        }
        return left
    }

    private func applyUnsavedLockout(_ record: inout PinRecord) {
        guard let unsavedFailures = Self.unsavedFailures else { return }
        if unsavedFailures == 0 {
            record.failedAttempts = 0
            record.lockoutRemaining = 0
            record.lockoutStartedUptime = 0
            record.lockoutStartedWall = 0
            return
        }
        record.failedAttempts = max(record.failedAttempts ?? 0, unsavedFailures)
        record.lockoutRemaining = max(record.lockoutRemaining ?? 0, Self.unsavedLockoutRemaining)
        if Self.unsavedLockoutRemaining > 0 {
            record.lockoutStartedUptime = Self.unsavedLockoutStarted
            record.lockoutStartedWall = Self.unsavedLockoutStartedWall
        }
    }

    private func clearUnsavedLockout() {
        Self.unsavedFailures = nil
        Self.unsavedLockoutRemaining = 0
        Self.unsavedLockoutStarted = 0
        Self.unsavedLockoutStartedWall = 0
    }

    private func clearLegacyAttemptDefaults() {
        UserDefaults.standard.removeObject(forKey: Self.attemptsKey)
        UserDefaults.standard.removeObject(forKey: Self.blockedUntilKey)
    }

    static func lockoutDelay(failures: Int) -> TimeInterval {
        switch failures {
        case ..<5: return 0
        case ..<10: return 30
        case ..<15: return 120
        case ..<20: return 600
        default: return 1800
        }
    }

    static func isValidPin(_ pin: String) -> Bool {
        // Ровно 4 ASCII-цифры: NUL и прочие хитрые символы не пройдут, а
        // hash() считает длину через strlen.
        pin.utf8.count == 4 && pin.utf8.allSatisfy { (48...57).contains($0) }
    }

    private func writePin(_ pin: String, enabled: Bool) -> Bool {
        VidikonLocks.pin.lock()
        defer { VidikonLocks.pin.unlock() }
        guard Self.isValidPin(pin) else { return false }
        var salt = Data(count: saltLength)
        let generated = salt.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return errSecAllocate }
            return SecRandomCopyBytes(kSecRandomDefault, saltLength, base)
        }
        guard generated == errSecSuccess, let hash = hash(pin: pin, salt: salt, iterations: iterations) else { return false }
        // Смена/установка PIN не должна молча снимать «Вход по Face ID»:
        // флаг наследуется от существующей записи, сбрасывает его только disable().
        var biometric = false
        switch storage.readDetailed() {
        case .found(let existingData):
            if let existing = try? JSONDecoder().decode(PinRecord.self, from: existingData) {
                biometric = existing.biometric
            }
        case .missing:
            break
        case .failed:
            // Не сбрасываем Face ID из-за временного сбоя Keychain: запись отклоняем.
            return false
        }
        let record = PinRecord(
            version: Self.recordVersion,
            enabled: enabled,
            kdf: "PBKDF2WithHmacSHA256",
            iterations: Int(iterations),
            salt: salt.base64EncodedString(),
            hash: hash.base64EncodedString(),
            biometric: biometric,
            failedAttempts: 0,
            lockoutRemaining: 0,
            lockoutStartedUptime: 0,
            lockoutStartedWall: 0
        )
        guard let data = try? JSONEncoder().encode(record) else { return false }
        let saved = storage.write(data: data)
        if saved {
            clearUnsavedLockout()
            clearLegacyAttemptDefaults()
        }
        return saved
    }

    private func hash(pin: String, salt: Data, iterations: UInt32) -> Data? {
        var derived = Data(count: keyLength)
        let status: Int32 = pin.withCString { password in
            derived.withUnsafeMutableBytes { derivedRaw in
                salt.withUnsafeBytes { saltRaw in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        password,
                        Int(strlen(password)),
                        saltRaw.bindMemory(to: UInt8.self).baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        iterations,
                        derivedRaw.bindMemory(to: UInt8.self).baseAddress,
                        keyLength
                    )
                }
            }
        }
        return status == kCCSuccess ? derived : nil
    }
}

struct PinRecord: Codable, Equatable {
    var version: Int?
    var enabled: Bool
    var kdf: String
    var iterations: Int?
    var salt: String
    var hash: String
    var biometric: Bool
    var failedAttempts: Int?
    var lockoutRemaining: TimeInterval?
    var lockoutStartedUptime: TimeInterval?
    var lockoutStartedWall: TimeInterval?
}

func constantTimeEqual(_ left: [UInt8], _ right: [UInt8]) -> Bool {
    guard left.count == right.count, !left.isEmpty else { return false }
    var diff: UInt8 = 0
    for pair in zip(left, right) { diff |= pair.0 ^ pair.1 }
    return diff == 0
}
