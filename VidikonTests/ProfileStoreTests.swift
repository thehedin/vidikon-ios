import XCTest
@testable import Vidikon

/// Память вместо Keychain: без подписи симулятор Keychain в unit-тестах недоступен.
private final class MemoryProfileBlobStorage: ProfileBlobStorage {
    private var items: [String: Data] = [:]
    /// Симулирует частичный сбой Keychain на конкретной операции/аккаунте.
    var failWriteAccount: String?
    var failDeleteAccount: String?

    func write(account: String, data: Data) -> Bool {
        if failWriteAccount == account { return false }
        items[account] = data
        return true
    }

    func readDetailed(account: String) -> KeychainStore.ReadResult {
        if let data = items[account] { return .found(data) }
        return .missing
    }

    func delete(account: String) -> Bool {
        if failDeleteAccount == account { return false }
        items.removeValue(forKey: account)
        return true
    }

    func raw(_ account: String) -> String? {
        guard let data = items[account] else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func put(_ raw: String, account: String) {
        items[account] = Data(raw.utf8)
    }
}

final class ProfileStoreTests: XCTestCase {
    private var memory: MemoryProfileBlobStorage!
    private var store: ProfileStore!

    override func setUp() {
        super.setUp()
        memory = MemoryProfileBlobStorage()
        store = ProfileStore(storage: memory)
        XCTAssertTrue(store.clear())
    }

    override func tearDown() {
        _ = store.clear()
        store = nil
        memory = nil
        super.tearDown()
    }

    func testRoundTripPersistsProfiles() {
        switch store.add(login: "user", password: "secret") {
        case .added(let profile):
            XCTAssertEqual(profile.login, "user")
        default:
            XCTFail("профиль должен сохраниться")
        }
        let loaded = store.load()
        XCTAssertEqual(loaded?.damaged, false)
        XCTAssertEqual(loaded?.state.profiles.map(\.login), ["user"])
        XCTAssertEqual(loaded?.state.profiles.first?.password, "secret")
        XCTAssertEqual(ProfileCodec.storedVersion(memory.raw(ProfileStore.stateAccount)), ProfileCodec.version)
    }

    func testPartialDamageReturnsSurvivorsAndBlocksWrites() {
        let raw = """
        {"version":1,"activeId":"ok","profiles":[
          {"id":"bad","login":"broken"},
          {"id":"ok","login":"good","password":"p"}
        ]}
        """
        memory.put(raw, account: ProfileStore.stateAccount)
        let loaded = store.load()
        XCTAssertEqual(loaded?.damaged, true)
        XCTAssertEqual(loaded?.state.profiles.map(\.id), ["ok"])
        switch store.add(login: "other", password: "x") {
        case .storageError:
            break
        default:
            XCTFail("запись поверх повреждения должна быть запрещена")
        }
        XCTAssertNil(store.update(id: "ok") { $0 })
        XCTAssertFalse(store.setActive(id: "ok"))
        XCTAssertNil(store.remove(id: "ok"))
        XCTAssertEqual(memory.raw(ProfileStore.stateAccount), raw)
    }

    func testUnknownVersionIsRejectedAndWritesStayBlocked() {
        let raw = #"{"version":9,"profiles":[{"id":"1","login":"a","password":"p"}]}"#
        memory.put(raw, account: ProfileStore.stateAccount)
        let loaded = store.load()
        XCTAssertEqual(loaded?.damaged, true)
        XCTAssertEqual(loaded?.unknownVersion, true)
        XCTAssertTrue(loaded?.state.profiles.isEmpty ?? false)
        switch store.add(login: "a", password: "p") {
        case .storageError:
            break
        default:
            XCTFail("неизвестная версия не должна открывать запись")
        }
        XCTAssertEqual(memory.raw(ProfileStore.stateAccount), raw)
    }

    func testRollbackRestoresBackupCopy() {
        XCTAssertNotNil(added(login: "first", password: "p1"))
        _ = store.load()
        XCTAssertNotNil(added(login: "second", password: "p2"))
        _ = store.load()
        let healthy = memory.raw(ProfileStore.stateAccount)
        XCTAssertNotNil(healthy)
        memory.put("{not json", account: ProfileStore.stateAccount)
        let damaged = store.load()
        XCTAssertEqual(damaged?.damaged, true)
        XCTAssertEqual(damaged?.canRollback, true)
        let restored = store.rollbackToBackup()
        XCTAssertEqual(restored?.damaged, false)
        XCTAssertEqual(Set(restored?.state.profiles.map(\.login) ?? []), ["first"])
        XCTAssertNotEqual(memory.raw(ProfileStore.stateAccount), healthy)
    }

    func testLegacyFormatMigratesWithoutLoss() {
        let raw = """
        {"version":1,"activeId":"id-1","profiles":[
          {"id":"id-1","login":"legacy","password":"secret","contract":"42","updatedAt":1700000000000}
        ]}
        """
        memory.put(raw, account: ProfileStore.stateAccount)
        let loaded = store.load()
        XCTAssertEqual(loaded?.damaged, false)
        XCTAssertEqual(loaded?.state.profiles.map(\.login), ["legacy"])
        XCTAssertEqual(loaded?.state.profiles.first?.password, "secret")
        XCTAssertEqual(loaded?.state.profiles.first?.contract, "42")
        XCTAssertEqual(loaded?.state.activeId, "id-1")
        // Чтение не переписывает v1 и не кладёт backup.
        XCTAssertEqual(ProfileCodec.storedVersion(memory.raw(ProfileStore.stateAccount)), 1)
        XCTAssertNil(memory.raw(ProfileStore.backupAccount))
        XCTAssertTrue(store.setActive(id: "id-1"))
        XCTAssertEqual(ProfileCodec.storedVersion(memory.raw(ProfileStore.stateAccount)), ProfileCodec.version)
        XCTAssertEqual(ProfileCodec.inspect(memory.raw(ProfileStore.backupAccount)).state.profiles.map(\.login), ["legacy"])
        let again = store.load()
        XCTAssertEqual(again?.state.profiles.map(\.login), ["legacy"])
        XCTAssertEqual(ProfileCodec.storedVersion(memory.raw(ProfileStore.stateAccount)), ProfileCodec.version)
    }

    func testAcceptSurvivingUnblocksWritesAfterPartialDamage() {
        let raw = """
        {"version":2,"profiles":[
          {"id":"bad"},
          {"id":"ok","login":"good","password":"p"}
        ]}
        """
        memory.put(raw, account: ProfileStore.stateAccount)
        XCTAssertEqual(store.load()?.damaged, true)
        let accepted = store.acceptSurviving()
        XCTAssertEqual(accepted?.damaged, false)
        XCTAssertEqual(accepted?.state.profiles.map(\.id), ["ok"])
        switch store.add(login: "next", password: "x") {
        case .added:
            break
        default:
            XCTFail("после явного решения запись должна открыться")
        }
    }

    func testSaveRescueCopyKeepsDamagedBlob() {
        let raw = "{broken"
        memory.put(raw, account: ProfileStore.stateAccount)
        XCTAssertTrue(store.saveRescueCopy())
        XCTAssertEqual(memory.raw(ProfileStore.rescueAccount), raw)
        XCTAssertEqual(memory.raw(ProfileStore.stateAccount), raw)
    }

    /// Частичное удаление не должно сообщать об успехе и затирать lastKnown:
    /// пользователь видит ошибку и сохраняет последний известный снимок.
    func testPartialClearKeepsLastKnownProfiles() {
        XCTAssertNotNil(added(login: "survivor", password: "p"))
        let healthy = memory.raw(ProfileStore.stateAccount)
        XCTAssertNotNil(healthy)
        memory.failDeleteAccount = ProfileStore.backupAccount
        XCTAssertFalse(store.clear())
        XCTAssertEqual(store.stateIfReadable()?.profiles.map(\.login), ["survivor"])
        // Основной blob удаляется последним: при неуспешной очистке копий
        // он остаётся нетронутым, а не заменяется пустым damaged-списком.
        XCTAssertEqual(memory.raw(ProfileStore.stateAccount), healthy)
        memory.failDeleteAccount = nil
        XCTAssertTrue(store.clear())
        XCTAssertNil(memory.raw(ProfileStore.stateAccount))
        XCTAssertEqual(store.stateIfReadable()?.profiles, [])
    }

    /// При испорченном backup откат идёт к rescue, а не закрепляет порчу.
    func testRollbackFallsBackToRescueWhenBackupIsCorrupted() {
        XCTAssertNotNil(added(login: "first", password: "p1"))
        let healthy = memory.raw(ProfileStore.stateAccount)
        XCTAssertNotNil(healthy)
        memory.put(healthy!, account: ProfileStore.rescueAccount)
        memory.put("{broken-backup", account: ProfileStore.backupAccount)
        memory.put("{broken-main", account: ProfileStore.stateAccount)

        let restored = store.rollbackToBackup()
        XCTAssertEqual(restored?.damaged, false)
        XCTAssertEqual(restored?.state.profiles.map(\.login), ["first"])
        XCTAssertEqual(memory.raw(ProfileStore.stateAccount), healthy)
    }

    /// Сбой записи backup откатывает main к предыдущему blob: пара main+backup
    /// не расходится, и откат остаётся возможным.
    func testFailedBackupWriteRollsBackMain() {
        XCTAssertNotNil(added(login: "first", password: "p1"))
        let healthy = memory.raw(ProfileStore.stateAccount)
        memory.failWriteAccount = ProfileStore.backupAccount
        switch store.add(login: "second", password: "p2") {
        case .storageError:
            break
        default:
            XCTFail("Сбой записи backup должен вернуть storageError")
        }
        memory.failWriteAccount = nil
        XCTAssertEqual(memory.raw(ProfileStore.stateAccount), healthy)
        XCTAssertEqual(store.load()?.state.profiles.map(\.login), ["first"])
        switch store.add(login: "second", password: "p2") {
        case .added:
            break
        default:
            XCTFail("После отката запись должна быть доступна")
        }
        XCTAssertEqual(ProfileCodec.inspect(memory.raw(ProfileStore.backupAccount)).state.profiles.map(\.login), ["first"])
    }

    private func added(login: String, password: String) -> Profile? {
        if case .added(let profile) = store.add(login: login, password: password) { return profile }
        return nil
    }
}
