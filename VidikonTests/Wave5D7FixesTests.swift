import XCTest
@testable import Vidikon

final class Wave5D7FixesTests: XCTestCase {
    func testRollbackDoesNotWriteDamagedBackupOverMain() {
        let memory = Wave5D7MemoryProfileStorage()
        let store = ProfileStore(storage: memory)
        _ = store.add(login: "kept", password: "secret")
        let healthy = memory.raw(ProfileStore.stateAccount)
        memory.put("{not json", account: ProfileStore.backupAccount)
        memory.put("{also bad", account: ProfileStore.stateAccount)
        XCTAssertNil(store.rollbackToBackup())
        XCTAssertEqual(memory.raw(ProfileStore.stateAccount), "{also bad")
        XCTAssertNotEqual(memory.raw(ProfileStore.stateAccount), healthy)
    }

    func testSuccessfulWriteKeepsPreviousBackup() {
        let memory = Wave5D7MemoryProfileStorage()
        let store = ProfileStore(storage: memory)
        _ = store.add(login: "first", password: "p1")
        let first = memory.raw(ProfileStore.stateAccount)
        _ = store.add(login: "second", password: "p2")
        XCTAssertEqual(memory.raw(ProfileStore.backupAccount), first)
        XCTAssertNotEqual(memory.raw(ProfileStore.stateAccount), first)
    }

    func testMigrationDoesNotClobberExistingBackup() {
        let memory = Wave5D7MemoryProfileStorage()
        let store = ProfileStore(storage: memory)
        let previous = #"{"version":2,"activeId":"old","profiles":[{"id":"old","login":"kept","password":"secret","updatedAt":1}]}"#
        memory.put(previous, account: ProfileStore.backupAccount)
        let v1 = #"{"version":1,"activeId":"id-1","profiles":[{"id":"id-1","login":"legacy","password":"secret"}]}"#
        memory.put(v1, account: ProfileStore.stateAccount)
        XCTAssertEqual(store.load()?.damaged, false)
        XCTAssertEqual(memory.raw(ProfileStore.backupAccount), previous)
        XCTAssertEqual(ProfileCodec.storedVersion(memory.raw(ProfileStore.stateAccount)), 1)
        XCTAssertTrue(store.setActive(id: "id-1"))
        XCTAssertEqual(ProfileCodec.storedVersion(memory.raw(ProfileStore.stateAccount)), ProfileCodec.version)
        XCTAssertEqual(ProfileCodec.inspect(memory.raw(ProfileStore.backupAccount)).state.profiles.map(\.login), ["legacy"])
    }

    func testSameClientDifferentGenerationDoesNotLoginTwice() async {
        let gate = SessionGate()
        let client = CabinetClient()
        let calls = Wave5D7CallCounter()
        let hold = Wave5D7Hold()
        let started = expectation(description: "первый вход начался")
        let first = Task {
            try await gate.reauthenticate(client: client, generation: 1, login: "user", password: "secret") {
                await calls.increment()
                started.fulfill()
                await hold.wait()
                return .success(token: "t", balance: nil, accounts: [])
            }
        }
        await fulfillment(of: [started], timeout: 2)
        let second = Task {
            try await gate.reauthenticate(client: client, generation: 2, login: "user", password: "secret") {
                await calls.increment()
                return .success(token: "t2", balance: nil, accounts: [])
            }
        }
        await hold.open()
        _ = try? await first.value
        _ = try? await second.value
        let performed = await calls.value
        XCTAssertEqual(performed, 1)
    }

    func testFailedMigrationWriteKeepsLockout() throws {
        let memory = Wave5D7MemoryPinStorage()
        var uptime: TimeInterval = 100
        let store = PinStore(storage: memory, uptime: { uptime })
        XCTAssertTrue(store.enable(pin: "1234"))
        var record = try JSONDecoder().decode(PinRecord.self, from: memory.data!)
        record.failedAttempts = nil
        record.lockoutRemaining = nil
        memory.data = try JSONEncoder().encode(record)
        UserDefaults.standard.set(5, forKey: "vidikon.pin.failedAttempts")
        UserDefaults.standard.set(Date().timeIntervalSince1970 + 30, forKey: "vidikon.pin.blockedUntil")
        memory.failWrites = true
        XCTAssertGreaterThan(store.lockoutRemaining(), 0)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "vidikon.pin.failedAttempts"), 5)
    }

    func testReanchorDoesNotReviveExpiredLockout() {
        let memory = Wave5D7MemoryPinStorage()
        var uptime: TimeInterval = 1_000
        let store = PinStore(storage: memory, uptime: { uptime })
        XCTAssertTrue(store.enable(pin: "1234"))
        for _ in 0..<5 { _ = store.verify(pin: "0000") }
        uptime = 1_040
        XCTAssertEqual(store.lockoutRemaining(), 0, accuracy: 0.5)
        uptime = 10
        XCTAssertEqual(store.lockoutRemaining(), 0, accuracy: 0.5)
    }

    func testExpiredPauseStaysExpiredAfterRebootWithoutPriorCheck() {
        let memory = Wave5D7MemoryPinStorage()
        var uptime: TimeInterval = 1_000
        var wall: TimeInterval = 10_000
        let store = PinStore(storage: memory, uptime: { uptime }, wallNow: { wall })
        XCTAssertTrue(store.enable(pin: "1234"))
        for _ in 0..<5 { _ = store.verify(pin: "0000") }
        // Пауза 30 с. Не вызываем lockoutRemaining/verify, пока время идёт.
        wall += 40
        uptime = 10
        XCTAssertEqual(store.lockoutRemaining(), 0, accuracy: 0.5)
        XCTAssertTrue(store.verify(pin: "1234"))
    }

    func testCorrectPinClearsUnsavedLockoutWhenWriteFails() {
        let memory = Wave5D7MemoryPinStorage()
        var uptime: TimeInterval = 100
        let store = PinStore(storage: memory, uptime: { uptime })
        XCTAssertTrue(store.enable(pin: "1234"))
        memory.failWrites = true
        for _ in 0..<5 { _ = store.verify(pin: "0000") }
        uptime = 140
        XCTAssertTrue(store.verify(pin: "1234"))
        XCTAssertEqual(store.lockoutRemaining(), 0, accuracy: 0.5)
        XCTAssertTrue(store.verify(pin: "1234"))
    }
}

private actor Wave5D7CallCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}

private actor Wave5D7Hold {
    private var continuation: CheckedContinuation<Void, Never>?
    private var opened = false

    func wait() async {
        if opened { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func open() {
        opened = true
        continuation?.resume()
        continuation = nil
    }
}

private final class Wave5D7MemoryProfileStorage: ProfileBlobStorage {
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

private final class Wave5D7MemoryPinStorage: PinBlobStorage {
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
