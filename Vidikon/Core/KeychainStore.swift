import Foundation
import Security

enum VidikonLocks {
    static let profiles = NSLock()
    static let pin = NSLock()
    static let notifications = NSLock()
    static let schedule = NSLock()
}

enum KeychainStore {
    static func write(service: String, account: String, data: Data) -> Bool {
        let query: [String: Any] = baseQuery(service: service, account: account)
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updated = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if updated == errSecSuccess { return true }
        guard updated == errSecItemNotFound else { return false }
        var insert = query
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(insert as CFDictionary, nil) == errSecSuccess
    }

    enum ReadResult {
        case found(Data)
        case missing
        case failed
    }

    /// Чтение с различением «элемента нет» и «Keychain не читается»: для
    /// fail-closed решений (замок PIN) и честных результатов мутаций.
    static func readDetailed(service: String, account: String) -> ReadResult {
        var query = baseQuery(service: service, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            if let data = item as? Data { return .found(data) }
            return .failed
        case errSecItemNotFound:
            return .missing
        default:
            return .failed
        }
    }

    static func read(service: String, account: String) -> Data? {
        if case .found(let data) = readDetailed(service: service, account: account) { return data }
        return nil
    }

    static func delete(service: String, account: String) -> Bool {
        let status = SecItemDelete(baseQuery(service: service, account: account) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    private static func baseQuery(service: String, account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
        ]
    }
}

final class LegacyCredentialStore {
    static let service = "tv.vidikon.lk.legacy"
    private let lock = NSLock()

    func load() -> (String, String)? {
        lock.lock()
        defer { lock.unlock() }
        guard let loginData = KeychainStore.read(service: Self.service, account: "login"),
              let passwordData = KeychainStore.read(service: Self.service, account: "password"),
              let login = String(data: loginData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let password = String(data: passwordData, encoding: .utf8),
              !login.isEmpty, !password.isEmpty
        else { return nil }
        return (login, password)
    }

    func save(login: String, password: String) {
        lock.lock()
        defer { lock.unlock() }
        let trimmed = login.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let loginData = trimmed.data(using: .utf8), let passwordData = password.data(using: .utf8) else { return }
        _ = KeychainStore.write(service: Self.service, account: "login", data: loginData)
        _ = KeychainStore.write(service: Self.service, account: "password", data: passwordData)
    }

    func clear() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let login = KeychainStore.delete(service: Self.service, account: "login")
        let password = KeychainStore.delete(service: Self.service, account: "password")
        return login && password
    }
}

final class ProfileStore {
    static let service = "tv.vidikon.lk.profiles"
    private let account = "state"
    private var lastKnown: ProfileState?

    func state() -> ProfileState {
        VidikonLocks.profiles.lock()
        defer { VidikonLocks.profiles.unlock() }
        if let loaded = read() {
            lastKnown = loaded
            return loaded
        }
        return lastKnown ?? ProfileState()
    }

    func load() -> ProfileState? {
        VidikonLocks.profiles.lock()
        defer { VidikonLocks.profiles.unlock() }
        guard let loaded = read() else { return nil }
        lastKnown = loaded
        return loaded
    }

    /// Любая запись профилей запрещена, пока активен маркер полного выхода:
    /// иначе доработавшая корутина входа воскресит удалённые пароли.
    private func canMutate() -> Bool { !WipeState.isPending() }

    func add(login: String, password: String) -> AddProfileResult {
        VidikonLocks.profiles.lock()
        defer { VidikonLocks.profiles.unlock() }
        guard canMutate() else { return .storageError }
        let cleanLogin = login.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanLogin.isEmpty || password.isEmpty { return .invalidCredentials }
        guard let current = read() else { return .storageError }
        if let existing = current.profiles.first(where: {
            ProfileRules.normalizeLogin($0.login) == ProfileRules.normalizeLogin(cleanLogin)
        }) {
            return .alreadyExists(existing)
        }
        if current.profiles.count >= ProfileRules.maxProfiles { return .limitReached }
        let profile = Profile(id: ProfileRules.newId(), login: cleanLogin, password: password)
        guard write(ProfileState(profiles: current.profiles + [profile], activeId: current.activeId)) else {
            return .storageError
        }
        return .added(profile)
    }

    func setActive(id: String) -> Bool {
        VidikonLocks.profiles.lock()
        defer { VidikonLocks.profiles.unlock() }
        guard canMutate(), let current = read(),
              current.profiles.contains(where: { $0.id == id }) else { return false }
        return write(ProfileState(profiles: current.profiles, activeId: id))
    }

    func update(id: String, transform: (Profile) -> Profile) -> Profile? {
        VidikonLocks.profiles.lock()
        defer { VidikonLocks.profiles.unlock() }
        guard canMutate(), let current = read(),
              let index = current.profiles.firstIndex(where: { $0.id == id }) else { return nil }
        var updated = transform(current.profiles[index])
        updated.id = id
        var profiles = current.profiles
        profiles[index] = updated
        guard write(ProfileState(profiles: profiles, activeId: current.activeId)) else { return nil }
        return updated
    }

    func updateSnapshot(
        id: String,
        contract: String? = nil,
        address: String? = nil,
        phone: String? = nil,
        fio: String? = nil,
        balance: String? = nil,
        currency: String? = nil,
        now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> Profile? {
        update(id: id) { current in
            var copy = current
            if let contract, !contract.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { copy.contract = contract }
            if let address, !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { copy.address = address }
            if let phone, !phone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { copy.phone = phone }
            if let fio, !fio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { copy.fio = fio }
            if let balance, !balance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { copy.balance = balance }
            if let currency, !currency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { copy.currency = currency }
            copy.updatedAt = now
            return copy
        }
    }

    func remove(id: String) -> ProfileState? {
        VidikonLocks.profiles.lock()
        defer { VidikonLocks.profiles.unlock() }
        guard canMutate(), let current = read() else { return nil }
        let profiles = current.profiles.filter { $0.id != id }
        let activeId = current.activeId == id ? nil : current.activeId
        let next = ProfileRules.sanitize(profiles, activeId: activeId)
        // Возвращаем nil при сбое записи: вызывающий не должен сообщить об
        // успешном удалении, пока старый профиль остаётся в Keychain.
        guard write(next) else { return nil }
        return next
    }

    func clear() -> Bool {
        VidikonLocks.profiles.lock()
        defer { VidikonLocks.profiles.unlock() }
        let deleted = KeychainStore.delete(service: Self.service, account: account)
        if deleted { lastKnown = ProfileState() }
        return deleted
    }

    func migrateLegacy(login: String?, password: String?) -> Profile? {
        let cleanLogin = login?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let secret = password ?? ""
        if cleanLogin.isEmpty || secret.isEmpty { return nil }
        VidikonLocks.profiles.lock()
        defer { VidikonLocks.profiles.unlock() }
        guard canMutate(), let current = read(), current.profiles.isEmpty else { return nil }
        let profile = Profile(id: ProfileRules.newId(), login: cleanLogin, password: secret)
        guard write(ProfileState(profiles: [profile], activeId: profile.id)) else { return nil }
        return profile
    }

    private func read() -> ProfileState? {
        switch KeychainStore.readDetailed(service: Self.service, account: account) {
        case .found(let data):
            guard let raw = String(data: data, encoding: .utf8) else { return nil }
            return ProfileCodec.decodeOrNull(raw)
        case .missing:
            return ProfileState()
        case .failed:
            // Сбой Keychain ≠ «нет данных»: мутации откажутся, state() отдаст lastKnown.
            return nil
        }
    }

    private func write(_ state: ProfileState) -> Bool {
        guard let data = ProfileCodec.encode(state).data(using: .utf8) else { return false }
        let saved = KeychainStore.write(service: Self.service, account: account, data: data)
        if saved { lastKnown = ProfileRules.sanitize(state.profiles, activeId: state.activeId) }
        return saved
    }
}

enum AddProfileResult: Equatable {
    case added(Profile)
    case alreadyExists(Profile)
    case limitReached
    case invalidCredentials
    case storageError
}
