import XCTest
@testable import Vidikon

final class Wave5D4FixesTests: XCTestCase {
    func testMigratedPairIsNotWrittenAfterWipe() {
        XCTAssertTrue(legacyMigrationMayWrite(
            wipePending: false,
            capturedGeneration: 2,
            currentGeneration: 2
        ))
        XCTAssertFalse(legacyMigrationMayWrite(
            wipePending: true,
            capturedGeneration: 2,
            currentGeneration: 2
        ))
        XCTAssertFalse(legacyMigrationMayWrite(
            wipePending: false,
            capturedGeneration: 2,
            currentGeneration: 3
        ))

        let memory = Wave5D4MemoryProfileStorage()
        let store = ProfileStore(storage: memory)
        let captured = ProfileMutationEpoch.snapshot()
        // Wipe начался и закончился: маркер уже снят, поколение сдвинуто.
        ProfileMutationEpoch.bumpUnderProfilesLock()
        XCTAssertNil(store.migrateLegacy(
            login: "legacy",
            password: "secret",
            capturedGeneration: captured
        ))
        XCTAssertEqual(store.state()?.profiles.isEmpty, true)
        XCTAssertNil(memory.raw(ProfileStore.stateAccount))
    }
}

private final class Wave5D4MemoryProfileStorage: ProfileBlobStorage {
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
}
