import XCTest
@testable import Vidikon

final class Step3FixesTests: XCTestCase {
    func testActiveProfileMovesOnlyAfterConfirmedLogin() {
        XCTAssertTrue(profileSwitchMaySetActive(loginConfirmed: true))
        XCTAssertFalse(profileSwitchMaySetActive(loginConfirmed: false))
        XCTAssertTrue(profileSwitchRequiresSetActive(true))
        XCTAssertFalse(profileSwitchRequiresSetActive(false))
    }

    func testSkipPasswordChangeAssignsActiveIdOnlyForMatchingSession() {
        let alice = Profile(id: "a", login: "alice", password: "p")
        let bob = Profile(id: "b", login: "bob", password: "q")
        let matching = ProfileState(profiles: [alice, bob], activeId: "a")
        let mismatched = ProfileState(profiles: [alice, bob], activeId: "b")
        XCTAssertTrue(skipPasswordChangeMayAssignActiveId(saved: matching, restoredLogin: "Alice"))
        XCTAssertFalse(skipPasswordChangeMayAssignActiveId(saved: mismatched, restoredLogin: "alice"))
        XCTAssertFalse(skipPasswordChangeMayAssignActiveId(saved: matching, restoredLogin: nil))
        XCTAssertFalse(skipPasswordChangeMayAssignActiveId(saved: matching, restoredLogin: ""))
    }

    func testNotificationSwitchCountsOnlyStartedAttempts() {
        XCTAssertTrue(notificationSwitchCountsAttempt(switchStarted: true))
        XCTAssertFalse(notificationSwitchCountsAttempt(switchStarted: false))
        XCTAssertTrue(NotificationSwitchPolicy.canAttempt(attempts: 2))
        XCTAssertFalse(NotificationSwitchPolicy.canAttempt(attempts: 3))
    }

    func testWipeCancelsStartupTaskAndMigrationHonorsMarker() {
        XCTAssertTrue(wipeClearsStartupTask())
        XCTAssertTrue(legacyMigrationMayWrite(
            wipePending: false,
            capturedGeneration: 4,
            currentGeneration: 4
        ))
        XCTAssertFalse(legacyMigrationMayWrite(
            wipePending: true,
            capturedGeneration: 4,
            currentGeneration: 4
        ))
        XCTAssertFalse(startupMayWriteKeychain(
            capturedGeneration: 1,
            currentGeneration: 1,
            wipePending: true
        ))
    }

    func testAcceptSurvivingStopsWhenRescueWriteFails() {
        let memory = Step3MemoryProfileStorage()
        let store = ProfileStore(storage: memory)
        let raw = """
        {"version":2,"profiles":[
          {"id":"bad"},
          {"id":"ok","login":"good","password":"p"}
        ]}
        """
        memory.put(raw, account: ProfileStore.stateAccount)
        XCTAssertEqual(store.load()?.damaged, true)
        memory.failAccounts.insert(ProfileStore.rescueAccount)
        XCTAssertNil(store.acceptSurviving())
        XCTAssertEqual(memory.raw(ProfileStore.stateAccount), raw)
        XCTAssertNil(memory.raw(ProfileStore.rescueAccount))
    }

    func testFailedBackupWriteRollsMainBack() {
        let memory = Step3MemoryProfileStorage()
        let store = ProfileStore(storage: memory)
        switch store.add(login: "first", password: "p1") {
        case .added:
            break
        default:
            XCTFail("нужен первый профиль")
        }
        let first = memory.raw(ProfileStore.stateAccount)
        memory.failAccounts.insert(ProfileStore.backupAccount)
        switch store.add(login: "second", password: "p2") {
        case .storageError:
            break
        default:
            XCTFail("без backup запись не должна считаться успешной")
        }
        XCTAssertEqual(memory.raw(ProfileStore.stateAccount), first)
        XCTAssertEqual(store.load()?.state.profiles.map(\.login), ["first"])
    }

    func testReadDoesNotMigrateOrWriteBackup() {
        let memory = Step3MemoryProfileStorage()
        let store = ProfileStore(storage: memory)
        let v1 = #"{"version":1,"activeId":"id-1","profiles":[{"id":"id-1","login":"legacy","password":"secret"}]}"#
        memory.put(v1, account: ProfileStore.stateAccount)
        XCTAssertEqual(store.load()?.damaged, false)
        XCTAssertEqual(store.load()?.state.profiles.map(\.login), ["legacy"])
        XCTAssertEqual(memory.raw(ProfileStore.stateAccount), v1)
        XCTAssertNil(memory.raw(ProfileStore.backupAccount))
    }

    func testCanRollbackRequiresHealthyCopyAndFailedReadIsNotMissing() {
        let memory = Step3MemoryProfileStorage()
        let store = ProfileStore(storage: memory)
        switch store.add(login: "kept", password: "secret") {
        case .added:
            break
        default:
            XCTFail("нужен здоровый профиль")
        }
        switch store.add(login: "second", password: "secret") {
        case .added:
            break
        default:
            XCTFail("нужен второй профиль, чтобы появился backup")
        }
        memory.put("{not json", account: ProfileStore.stateAccount)
        memory.put("{also bad", account: ProfileStore.backupAccount)
        XCTAssertEqual(store.load()?.canRollback, false)
        XCTAssertNil(store.rollbackToBackup())

        let healthy = #"{"version":2,"activeId":"ok","profiles":[{"id":"ok","login":"good","password":"p"}]}"#
        memory.put(healthy, account: ProfileStore.rescueAccount)
        XCTAssertEqual(store.load()?.canRollback, true)
        let restored = store.rollbackToBackup()
        XCTAssertEqual(restored?.state.profiles.map(\.login), ["good"])

        memory.put("{broken", account: ProfileStore.stateAccount)
        memory.failReads.insert(ProfileStore.backupAccount)
        memory.put(healthy, account: ProfileStore.rescueAccount)
        XCTAssertNil(store.rollbackToBackup())
        XCTAssertEqual(memory.raw(ProfileStore.stateAccount), "{broken")
    }

    func testSaveRescueCopyHonorsWipeMarker() {
        let memory = Step3MemoryProfileStorage()
        let store = ProfileStore(storage: memory)
        memory.put("{broken", account: ProfileStore.stateAccount)
        XCTAssertTrue(WipeState.markPending())
        defer { _ = WipeState.clear() }
        XCTAssertFalse(store.saveRescueCopy())
        XCTAssertNil(memory.raw(ProfileStore.rescueAccount))
    }

    func testFailedPinWriteKeepsLegacyAttemptDefaults() {
        let memory = Step3MemoryPinStorage()
        let store = PinStore(storage: memory, uptime: { 100 })
        XCTAssertTrue(store.enable(pin: "1234"))
        UserDefaults.standard.set(4, forKey: "vidikon.pin.failedAttempts")
        UserDefaults.standard.set(Date().timeIntervalSince1970 + 30, forKey: "vidikon.pin.blockedUntil")
        memory.failWrites = true
        XCTAssertFalse(store.verify(pin: "0000"))
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "vidikon.pin.failedAttempts"), 4)
        XCTAssertGreaterThan(UserDefaults.standard.double(forKey: "vidikon.pin.blockedUntil"), 0)
        UserDefaults.standard.removeObject(forKey: "vidikon.pin.failedAttempts")
        UserDefaults.standard.removeObject(forKey: "vidikon.pin.blockedUntil")
    }

    func testWipeMarksPendingBeforeCancelAndRestoresOnFailure() {
        var events: [String] = []
        let actions = WipeActions(
            cancelBackground: { events.append("cancel") },
            markPending: { events.append("mark"); return false },
            restoreAfterMarkFailed: { events.append("restore") },
            clearLegacy: { events.append("legacy"); return true },
            clearProfiles: { true },
            clearNotifications: { true },
            cancelDelivered: {},
            clearPin: { true },
            clearMarker: { true },
            lock: { $0() }
        )
        XCTAssertEqual(performWipe(actions), .markFailed)
        XCTAssertEqual(events, ["mark", "restore"])
    }
}

private final class Step3MemoryProfileStorage: ProfileBlobStorage {
    private var items: [String: Data] = [:]
    var failAccounts: Set<String> = []
    var failReads: Set<String> = []

    func write(account: String, data: Data) -> Bool {
        if failAccounts.contains(account) { return false }
        items[account] = data
        return true
    }

    func readDetailed(account: String) -> KeychainStore.ReadResult {
        if failReads.contains(account) { return .failed }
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

private final class Step3MemoryPinStorage: PinBlobStorage {
    var data: Data?
    var failWrites = false

    func write(data: Data) -> Bool {
        if failWrites { return false }
        self.data = data
        return true
    }

    func readDetailed() -> KeychainStore.ReadResult {
        if let data { return .found(data) }
        return .missing
    }

    func delete() -> Bool {
        data = nil
        return true
    }
}
