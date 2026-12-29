import Foundation
import Security

enum VidikonLocks {
    static let profiles = NSLock()
    static let pin = NSLock()
    static let notifications = NSLock()
    static let schedule = NSLock()
}

/// Поколение записей профилей. Меняется только под `VidikonLocks.profiles`.
enum ProfileMutationEpoch {
    private static var value = 0

    static func currentLocked() -> Int { value }

    static func bumpLocked() {
        value += 1
    }

    static func snapshot() -> Int {
        VidikonLocks.profiles.lock()
        defer { VidikonLocks.profiles.unlock() }
        return value
    }

    static func bumpUnderProfilesLock() {
        VidikonLocks.profiles.lock()
        defer { VidikonLocks.profiles.unlock() }
        bumpLocked()
    }
}

/// Кэш последнего успешного снимка действителен, только пока не начался wipe
/// и поколение записей профилей не сменилось (иначе он вернёт стёртых абонентов).
func profileLastKnownCacheIsValid(
    capturedEpoch: Int,
    currentEpoch: Int,
    wipePending: Bool
) -> Bool {
    !wipePending && capturedEpoch == currentEpoch
}

/// Легаси-миграцию пишем только если wipe не начинался и не закончился.
func legacyMigrationMayWrite(wipePending: Bool, capturedGeneration: Int, currentGeneration: Int) -> Bool {
    !wipePending && capturedGeneration == currentGeneration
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

/// Снимок чтения хранилища профилей: выжившие записи и флаги для UI.
struct ProfileLoad: Equatable {
    var state: ProfileState
    var damaged: Bool
    var unknownVersion: Bool
    var canRollback: Bool
}

/// Доступ к blob профилей: в приложении — Keychain, в тестах — память.
protocol ProfileBlobStorage: AnyObject {
    func write(account: String, data: Data) -> Bool
    func readDetailed(account: String) -> KeychainStore.ReadResult
    func delete(account: String) -> Bool
}

final class KeychainProfileBlobStorage: ProfileBlobStorage {
    private let service: String

    init(service: String = ProfileStore.service) {
        self.service = service
    }

    func write(account: String, data: Data) -> Bool {
        KeychainStore.write(service: service, account: account, data: data)
    }

    func readDetailed(account: String) -> KeychainStore.ReadResult {
        KeychainStore.readDetailed(service: service, account: account)
    }

    func delete(account: String) -> Bool {
        KeychainStore.delete(service: service, account: account)
    }
}

final class ProfileStore {
    static let service = "tv.vidikon.lk.profiles"
    static let stateAccount = "state"
    static let backupAccount = "state.backup"
    static let rescueAccount = "state.rescue"

    private let storage: ProfileBlobStorage
    private let account = ProfileStore.stateAccount
    private let backupAccount = ProfileStore.backupAccount
    private let rescueAccount = ProfileStore.rescueAccount
    private var lastKnown: ProfileState?
    private var lastKnownEpoch: Int

    init(service: String = ProfileStore.service) {
        self.storage = KeychainProfileBlobStorage(service: service)
        self.lastKnownEpoch = ProfileMutationEpoch.snapshot()
    }

    init(storage: ProfileBlobStorage) {
        self.storage = storage
        self.lastKnownEpoch = ProfileMutationEpoch.snapshot()
    }

    /// Keychain не прочитался: для UI это тоже повреждение, а не пустой список.
    static func unreadableLoad() -> ProfileLoad {
        ProfileLoad(state: ProfileState(), damaged: true, unknownVersion: false, canRollback: false)
    }

    /// nil — Keychain не прочитался и прошлого успешного снимка нет.
    /// Пустой `ProfileState` здесь означал бы «абонентов нет» и открывал бы
    /// запись/вход так, будто хранилище действительно пустое.
    func state() -> ProfileState? {
        VidikonLocks.profiles.lock()
        defer { VidikonLocks.profiles.unlock() }
        if let loaded = readLoad() {
            lastKnown = loaded.state
            lastKnownEpoch = ProfileMutationEpoch.currentLocked()
            return loaded.state
        }
        guard profileLastKnownCacheIsValid(
            capturedEpoch: lastKnownEpoch,
            currentEpoch: ProfileMutationEpoch.currentLocked(),
            wipePending: WipeState.isPending()
        ) else { return nil }
        return lastKnown
    }

    /// nil — хранилище сейчас не читается и прошлого снимка нет.
    func stateIfReadable() -> ProfileState? {
        state()
    }

    /// nil — Keychain недоступен. Иначе выжившие профили и признак повреждения.
    func load() -> ProfileLoad? {
        VidikonLocks.profiles.lock()
        defer { VidikonLocks.profiles.unlock() }
        guard let loaded = readLoad() else { return nil }
        lastKnown = loaded.state
        lastKnownEpoch = ProfileMutationEpoch.currentLocked()
        return loaded
    }

    /// Любая запись профилей запрещена, пока активен маркер полного выхода:
    /// иначе доработавшая корутина входа воскресит удалённые пароли.
    /// Пока blob повреждён, обычные мутации тоже закрыты: иначе запись
    /// закрепит потерю до решения пользователя.
    private func canMutate() -> Bool { !WipeState.isPending() }

    private func healthyCurrent() -> ProfileState? {
        guard let loaded = readLoad(), !loaded.damaged else { return nil }
        return loaded.state
    }

    func add(login: String, password: String) -> AddProfileResult {
        VidikonLocks.profiles.lock()
        defer { VidikonLocks.profiles.unlock() }
        guard canMutate() else { return .storageError }
        let cleanLogin = login.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanLogin.isEmpty || password.isEmpty { return .invalidCredentials }
        guard let current = healthyCurrent() else { return .storageError }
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
        guard canMutate(), let current = healthyCurrent(),
              current.profiles.contains(where: { $0.id == id }) else { return false }
        return write(ProfileState(profiles: current.profiles, activeId: id))
    }

    func update(id: String, transform: (Profile) -> Profile) -> Profile? {
        VidikonLocks.profiles.lock()
        defer { VidikonLocks.profiles.unlock() }
        guard canMutate(), let current = healthyCurrent(),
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
        guard canMutate(), let current = healthyCurrent() else { return nil }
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
        let backupDeleted = storage.delete(account: backupAccount)
        let rescueDeleted = storage.delete(account: rescueAccount)
        // Основной blob удаляем последним: при неуспешной очистке копий
        // он остаётся, а stateIfReadable() не скатывается в пустой damaged.
        guard backupDeleted && rescueDeleted else { return false }
        let deleted = storage.delete(account: account)
        if deleted {
            lastKnown = ProfileState()
            lastKnownEpoch = ProfileMutationEpoch.currentLocked()
        }
        return deleted
    }

    func migrateLegacy(login: String?, password: String?, capturedGeneration: Int) -> Profile? {
        let cleanLogin = login?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let secret = password ?? ""
        if cleanLogin.isEmpty || secret.isEmpty { return nil }
        VidikonLocks.profiles.lock()
        defer { VidikonLocks.profiles.unlock() }
        // Повторная проверка под тем же lock, что и запись: wipe мог
        // начаться или уже закончиться после решения мигрировать.
        guard legacyMigrationMayWrite(
            wipePending: WipeState.isPending(),
            capturedGeneration: capturedGeneration,
            currentGeneration: ProfileMutationEpoch.currentLocked()
        ) else { return nil }
        guard canMutate(), let current = healthyCurrent(), current.profiles.isEmpty else { return nil }
        let profile = Profile(id: ProfileRules.newId(), login: cleanLogin, password: secret)
        guard write(ProfileState(profiles: [profile], activeId: profile.id)) else { return nil }
        return profile
    }

    /// Копия повреждённого blob в Keychain: пароли не покидают защищённое хранилище.
    func saveRescueCopy() -> Bool {
        VidikonLocks.profiles.lock()
        defer { VidikonLocks.profiles.unlock() }
        guard canMutate(), let raw = rescueSource() else { return false }
        return storage.write(account: rescueAccount, data: raw)
    }

    /// Явное решение пользователя: записать только выжившие профили и снять блок.
    func acceptSurviving() -> ProfileLoad? {
        VidikonLocks.profiles.lock()
        defer { VidikonLocks.profiles.unlock() }
        guard canMutate(), let loaded = readLoad(), loaded.damaged else { return nil }
        // Неизвестная версия не даёт выживших записей: «продолжить» записало бы
        // пустое состояние и затёрло бы backup повреждённым blob.
        if loaded.unknownVersion { return nil }
        // Ноль выживших записало бы пустой main; следующее здоровое чтение
        // приняло бы его за норму и затёрло backup.
        if loaded.state.profiles.isEmpty { return nil }
        // Без сохранённой копии повреждённый blob нельзя затирать выжившими.
        guard let raw = currentRawData(),
              storage.write(account: rescueAccount, data: raw) else { return nil }
        guard write(loaded.state, allowDamaged: true, preserveBackup: true) else { return nil }
        return readLoad()
    }

    /// Откат к blob, сохранённому перед последней записью.
    func rollbackToBackup() -> ProfileLoad? {
        VidikonLocks.profiles.lock()
        defer { VidikonLocks.profiles.unlock() }
        guard canMutate() else { return nil }
        switch storage.readDetailed(account: backupAccount) {
        case .found(let data):
            // Повреждённую копию на main не кладём: иначе откат закрепит порчу.
            guard backupBlobIsValid(data) else { return rollbackToRescueLocked() }
            guard storage.write(account: account, data: data) else { return nil }
            return readLoad()
        case .missing:
            return rollbackToRescueLocked()
        case .failed:
            // Сбой чтения ≠ отсутствие копии: rescue не подменяем наугад.
            return nil
        }
    }

    /// Копия повреждённого blob, если backup уже затёрт или отсутствует.
    func rollbackToRescue() -> ProfileLoad? {
        VidikonLocks.profiles.lock()
        defer { VidikonLocks.profiles.unlock() }
        guard canMutate() else { return nil }
        return rollbackToRescueLocked()
    }

    private func rollbackToRescueLocked() -> ProfileLoad? {
        switch storage.readDetailed(account: rescueAccount) {
        case .found(let data):
            guard backupBlobIsValid(data) else { return nil }
            guard storage.write(account: account, data: data) else { return nil }
            return readLoad()
        case .missing:
            return nil
        case .failed:
            return nil
        }
    }

    private func readLoad() -> ProfileLoad? {
        switch storage.readDetailed(account: account) {
        case .found(let data):
            guard let raw = String(data: data, encoding: .utf8) else {
                return damagedLoad(surviving: ProfileState(), unknownVersion: false)
            }
            let decoded = ProfileCodec.inspect(raw)
            if decoded.damaged {
                return damagedLoad(surviving: decoded.state, unknownVersion: decoded.unknownVersion)
            }
            // Чтение не мигрирует blob и не пишет backup: версию 2 кладёт
            // только явная мутация, и только если запись сейчас разрешена.
            return ProfileLoad(
                state: decoded.state,
                damaged: false,
                unknownVersion: false,
                canRollback: backupHealthy() || rescueHealthy()
            )
        case .missing:
            // Нет основного blob, но есть копия: это не первый запуск.
            if backupAvailable() || rescueAvailable() {
                return damagedLoad(surviving: ProfileState(), unknownVersion: false)
            }
            return ProfileLoad(
                state: ProfileState(),
                damaged: false,
                unknownVersion: false,
                canRollback: false
            )
        case .failed:
            // Сбой Keychain ≠ «нет данных»: мутации откажутся, state() вернёт lastKnown или nil.
            return nil
        }
    }

    private func damagedLoad(surviving: ProfileState, unknownVersion: Bool) -> ProfileLoad {
        ProfileLoad(
            state: surviving,
            damaged: true,
            unknownVersion: unknownVersion,
            canRollback: backupHealthy() || rescueHealthy()
        )
    }

    private func backupAvailable() -> Bool {
        if case .found = storage.readDetailed(account: backupAccount) {
            return true
        }
        return false
    }

    private func rescueAvailable() -> Bool {
        if case .found = storage.readDetailed(account: rescueAccount) {
            return true
        }
        return false
    }

    /// Откат имеет смысл только если копия читается и проходит ProfileCodec.inspect.
    private func backupHealthy() -> Bool {
        guard case .found(let data) = storage.readDetailed(account: backupAccount) else { return false }
        return backupBlobIsValid(data)
    }

    private func rescueHealthy() -> Bool {
        guard case .found(let data) = storage.readDetailed(account: rescueAccount) else { return false }
        return backupBlobIsValid(data)
    }

    private func currentRawData() -> Data? {
        if case .found(let data) = storage.readDetailed(account: account) {
            return data
        }
        return nil
    }

    private func rescueSource() -> Data? {
        if let current = currentRawData() { return current }
        if case .found(let data) = storage.readDetailed(account: backupAccount) {
            return data
        }
        return nil
    }

    private func write(_ state: ProfileState, allowDamaged: Bool = false, preserveBackup: Bool = false) -> Bool {
        if !allowDamaged, isDamagedNow() { return false }
        let previous = currentRawData()
        let previousKnown = lastKnown
        guard let data = ProfileCodec.encode(state).data(using: .utf8) else { return false }
        guard storage.write(account: account, data: data) else { return false }
        if !preserveBackup, let previous {
            // Backup обновляем после main: если копия не записалась, возвращаем
            // предыдущий blob, иначе откат станет невозможен.
            guard storage.write(account: backupAccount, data: previous) else {
                _ = storage.write(account: account, data: previous)
                lastKnown = previousKnown
                return false
            }
        }
        lastKnown = ProfileRules.sanitize(state.profiles, activeId: state.activeId)
        return true
    }

    private func backupBlobIsValid(_ data: Data) -> Bool {
        guard let raw = String(data: data, encoding: .utf8) else { return false }
        return !ProfileCodec.inspect(raw).damaged
    }

    /// Проверка повреждения без миграции: write() не должен переписывать blob.
    private func isDamagedNow() -> Bool {
        switch storage.readDetailed(account: account) {
        case .found(let data):
            guard let raw = String(data: data, encoding: .utf8) else { return true }
            return ProfileCodec.inspect(raw).damaged
        case .missing:
            return backupAvailable() || rescueAvailable()
        case .failed:
            return true
        }
    }
}

enum AddProfileResult: Equatable {
    case added(Profile)
    case alreadyExists(Profile)
    case limitReached
    case invalidCredentials
    case storageError
}
