import XCTest
@testable import Vidikon

/// Память вместо Keychain: без подписи симулятор Keychain в unit-тестах недоступен.
private final class MemoryProfileBlobStorage: ProfileBlobStorage {
    private var items: [String: Data] = [:]

    func write(account: String, data: Data) -> Bool {
        items[account] = data
        return true
    }

    func readDetailed(account: String) -> KeychainStore.ReadResult {
        if let data = items[account] { return .found(data) }
        return .missing
    }

    func delete(account: String) -> Bool {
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

    private func added(login: String, password: String) -> Profile? {
        if case .added(let profile) = store.add(login: login, password: password) { return profile }
        return nil
    }
}
