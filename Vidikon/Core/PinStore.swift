import CommonCrypto
import Foundation

final class PinStore {
    static let service = "tv.vidikon.lk.pin"
    private let account = "record"
    private let iterations: UInt32 = 120_000
    private let keyLength = 32
    private let saltLength = 16

    /// Общий на процесс счётчик ошибок: PinStore создаётся заново на каждую
    /// проверку, а пауза должна переживать эти экземпляры. Доступ под VidikonLocks.pin.
    private static var failedAttempts = 0
    private static var blockedUntil = Date.distantPast

    func settings() -> SecuritySettings {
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
        // Непустая, но не декодируемая запись = тот же самозамок без входа.
        let hasPin = Data(base64Encoded: record.salt)?.isEmpty == false &&
            Data(base64Encoded: record.hash)?.isEmpty == false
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
        // После серии ошибок проверку приостанавливаем: 4 цифры слишком легко
        // перебрать, а PBKDF2 не запускаем вовсе, пока действует пауза.
        if Date() < Self.blockedUntil { return false }
        let ok = verifyLocked(pin: pin)
        if ok {
            Self.failedAttempts = 0
            Self.blockedUntil = .distantPast
        } else {
            Self.failedAttempts += 1
            let delay: TimeInterval
            switch Self.failedAttempts {
            case ..<5: delay = 0
            case ..<10: delay = 30
            case ..<15: delay = 120
            case ..<20: delay = 600
            default: delay = 1800
            }
            if delay > 0 { Self.blockedUntil = Date().addingTimeInterval(delay) }
        }
        return ok
    }

    /// Остаток паузы после серии неверных PIN, секунды.
    func lockoutRemaining() -> TimeInterval {
        VidikonLocks.pin.lock()
        defer { VidikonLocks.pin.unlock() }
        return max(0, Self.blockedUntil.timeIntervalSinceNow)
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
        Self.failedAttempts = 0
        Self.blockedUntil = .distantPast
    }

    static func isValidPin(_ pin: String) -> Bool {
        pin.count == 4 && pin.allSatisfy(\.isNumber) && pin.unicodeScalars.allSatisfy { ("0"..."9").contains(Character($0)) }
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
        if case .found(let existingData) = KeychainStore.readDetailed(service: Self.service, account: account),
           let existing = try? JSONDecoder().decode(PinRecord.self, from: existingData) {
            biometric = existing.biometric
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
