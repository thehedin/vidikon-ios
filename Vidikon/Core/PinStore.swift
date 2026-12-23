import CommonCrypto
import Foundation

final class PinStore {
    static let service = "tv.vidikon.lk.pin"
    private let account = "record"
    private let iterations: UInt32 = 120_000
    private let keyLength = 32
    private let saltLength = 16

    /// Счётчик ошибок и пауза живут в UserDefaults: PinStore создаётся заново
    /// на каждую проверку, а force-quit не должен снимать паузу.
    /// Доступ под VidikonLocks.pin.
    private static let attemptsKey = "vidikon.pin.failedAttempts"
    private static let blockedUntilKey = "vidikon.pin.blockedUntil"

    private static func storedBlockedUntil() -> Date {
        Date(timeIntervalSince1970: UserDefaults.standard.double(forKey: blockedUntilKey))
    }

    private static func storeFailure(_ failures: Int, delay: TimeInterval) {
        UserDefaults.standard.set(failures, forKey: attemptsKey)
        UserDefaults.standard.set(
            delay > 0 ? Date().addingTimeInterval(delay).timeIntervalSince1970 : 0,
            forKey: blockedUntilKey
        )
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
        switch KeychainStore.readDetailed(service: Self.service, account: account) {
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
        let hasPin = record.kdf == "PBKDF2WithHmacSHA256" &&
            salt?.count == saltLength && hash?.count == keyLength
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
        switch KeychainStore.readDetailed(service: Self.service, account: account) {
        case .missing: return true
        case .failed: return false
        case .found: break
        }
        let record = PinRecord(enabled: false, kdf: "PBKDF2WithHmacSHA256", salt: "", hash: "", biometric: false)
        guard let data = try? JSONEncoder().encode(record) else { return false }
        let saved = KeychainStore.write(service: Self.service, account: account, data: data)
        if saved { resetAttemptsLocked() }
        return saved
    }

    func verify(pin: String) -> Bool {
        VidikonLocks.pin.lock()
        defer { VidikonLocks.pin.unlock() }
        // Неформатный PIN не может быть верным, но и лимит на него не тратим.
        guard Self.isValidPin(pin) else { return false }
        // После серии ошибок проверку приостанавливаем: 4 цифры слишком легко
        // перебрать, а PBKDF2 не запускаем вовсе, пока действует пауза.
        if Date() < Self.storedBlockedUntil() { return false }
        let ok = verifyLocked(pin: pin)
        if ok {
            resetAttemptsLocked()
        } else {
            let failures = UserDefaults.standard.integer(forKey: Self.attemptsKey) + 1
            let delay: TimeInterval
            switch failures {
            case ..<5: delay = 0
            case ..<10: delay = 30
            case ..<15: delay = 120
            case ..<20: delay = 600
            default: delay = 1800
            }
            Self.storeFailure(failures, delay: delay)
        }
        return ok
    }

    /// Остаток паузы после серии неверных PIN, секунды.
    func lockoutRemaining() -> TimeInterval {
        VidikonLocks.pin.lock()
        defer { VidikonLocks.pin.unlock() }
        return max(0, Self.storedBlockedUntil().timeIntervalSinceNow)
    }

    private func verifyLocked(pin: String) -> Bool {
        let data: Data
        switch KeychainStore.readDetailed(service: Self.service, account: account) {
        case .found(let found): data = found
        case .missing, .failed: return false
        }
        guard let record = try? JSONDecoder().decode(PinRecord.self, from: data) else { return false }
        if record.salt.isEmpty || record.hash.isEmpty {
            // Пустая запись ничего не подтверждает, даже если PIN «выключен».
            return false
        }
        guard record.kdf == "PBKDF2WithHmacSHA256",
              let salt = Data(base64Encoded: record.salt),
              let stored = Data(base64Encoded: record.hash),
              let actual = hash(pin: pin, salt: salt)
        else { return false }
        return constantTimeEqual([UInt8](actual), [UInt8](stored))
    }

    func setBiometricEnabled(_ enabled: Bool) -> Bool {
        VidikonLocks.pin.lock()
        defer { VidikonLocks.pin.unlock() }
        let data: Data
        switch KeychainStore.readDetailed(service: Self.service, account: account) {
        case .found(let found): data = found
        case .missing, .failed: return false
        }
        guard var record = try? JSONDecoder().decode(PinRecord.self, from: data) else { return false }
        record.biometric = enabled
        guard let encoded = try? JSONEncoder().encode(record) else { return false }
        return KeychainStore.write(service: Self.service, account: account, data: encoded)
    }

    func clear() -> Bool {
        VidikonLocks.pin.lock()
        defer { VidikonLocks.pin.unlock() }
        let deleted = KeychainStore.delete(service: Self.service, account: account)
        if deleted { resetAttemptsLocked() }
        return deleted
    }

    /// Новый PIN или снятие защиты сбрасывают паузу после серии ошибок.
    private func resetAttemptsLocked() {
        UserDefaults.standard.removeObject(forKey: Self.attemptsKey)
        UserDefaults.standard.removeObject(forKey: Self.blockedUntilKey)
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
        guard generated == errSecSuccess, let hash = hash(pin: pin, salt: salt) else { return false }
        // Смена/установка PIN не должна молча снимать «Вход по Face ID»:
        // флаг наследуется от существующей записи, сбрасывает его только disable().
        var biometric = false
        switch KeychainStore.readDetailed(service: Self.service, account: account) {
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
            enabled: enabled,
            kdf: "PBKDF2WithHmacSHA256",
            salt: salt.base64EncodedString(),
            hash: hash.base64EncodedString(),
            biometric: biometric
        )
        guard let data = try? JSONEncoder().encode(record) else { return false }
        let saved = KeychainStore.write(service: Self.service, account: account, data: data)
        if saved { resetAttemptsLocked() }
        return saved
    }

    private func hash(pin: String, salt: Data) -> Data? {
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
    var enabled: Bool
    var kdf: String
    var salt: String
    var hash: String
    var biometric: Bool
}

func constantTimeEqual(_ left: [UInt8], _ right: [UInt8]) -> Bool {
    guard left.count == right.count, !left.isEmpty else { return false }
    var diff: UInt8 = 0
    for pair in zip(left, right) { diff |= pair.0 ^ pair.1 }
    return diff == 0
}
