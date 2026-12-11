import CommonCrypto
import Foundation

final class PinStore {
    static let service = "tv.vidikon.lk.pin"
    private let account = "record"
    private let iterations: UInt32 = 120_000
    private let keyLength = 32
    private let saltLength = 16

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
        let hasPin = !record.salt.isEmpty && !record.hash.isEmpty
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
        return KeychainStore.write(service: Self.service, account: account, data: data)
    }

    func verify(pin: String) -> Bool {
        VidikonLocks.pin.lock()
        defer { VidikonLocks.pin.unlock() }
        let data: Data
        switch KeychainStore.readDetailed(service: Self.service, account: account) {
        case .found(let found): data = found
        case .missing, .failed: return false
        }
        guard let record = try? JSONDecoder().decode(PinRecord.self, from: data) else { return false }
        if record.salt.isEmpty || record.hash.isEmpty {
            return !record.enabled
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
        return KeychainStore.delete(service: Self.service, account: account)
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
        return KeychainStore.write(service: Self.service, account: account, data: data)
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
