import XCTest
@testable import Vidikon

final class AuditFixesTests: XCTestCase {
    func testSessionOpGuardRejectsStaleOrCancelledWork() {
        XCTAssertTrue(sessionOpStillCurrent(captured: 3, current: 3, cancelled: false))
        XCTAssertFalse(sessionOpStillCurrent(captured: 3, current: 4, cancelled: false))
        XCTAssertFalse(sessionOpStillCurrent(captured: 3, current: 3, cancelled: true))
    }

    func testTariffSuccessNeedsPositiveMarkerOrStep1() throws {
        let step3 = try Fixtures.html("tariff_step3")
        XCTAssertFalse(tariffChangeSucceeded(step3, url: "https://cabinet.vidikon.tv/api.php?r=internet/tariffChanging&step=3"))
        XCTAssertFalse(tariffChangeSucceeded(
            "<html><body><p>Кабинет</p></body></html>",
            url: "https://cabinet.vidikon.tv/api.php?r=internet/tariffChanging&step=4"
        ))
        XCTAssertTrue(tariffChangeSucceeded(
            "<html><body><div class=\"page-message\">Смена тарифа запланирована</div></body></html>",
            url: "https://cabinet.vidikon.tv/api.php?r=internet/tariffChanging&step=4"
        ))
        XCTAssertTrue(tariffChangeSucceeded(
            "<html><body><div class=\"alert alert-success\">Тариф успешно изменён</div></body></html>",
            url: "https://cabinet.vidikon.tv/api.php?r=internet/tariffChanging"
        ))
        let step1 = try Fixtures.html("tariff_step1")
        XCTAssertTrue(tariffChangeSucceeded(
            step1,
            url: "https://cabinet.vidikon.tv/api.php?r=internet/tariffChanging&step=1"
        ))
        XCTAssertFalse(tariffChangeSucceeded(
            "<html><body><div class=\"alert-error\">Нельзя сменить тариф</div></body></html>",
            url: "https://cabinet.vidikon.tv/api.php?r=internet/tariffChanging&step=4"
        ))
    }

    func testNotificationTargetHidesDeletedSubscriber() {
        let alive = Profile(id: "p1", login: "a", password: "x")
        let loadAlive = {
            ProfileLoad(state: ProfileState(profiles: [alive], activeId: "p1"), damaged: false, unknownVersion: false, canRollback: false)
        }
        XCTAssertTrue(notificationTargetPresent(profileId: "p1", load: loadAlive, legacyPresent: { false }))
        XCTAssertFalse(notificationTargetPresent(profileId: "gone", load: loadAlive, legacyPresent: { false }))
        XCTAssertTrue(notificationTargetPresent(profileId: nil, load: loadAlive, legacyPresent: { false }))
        XCTAssertTrue(notificationTargetPresent(profileId: "gone", load: { nil }, legacyPresent: { false }))
        let empty = {
            ProfileLoad(state: ProfileState(), damaged: false, unknownVersion: false, canRollback: false)
        }
        XCTAssertFalse(notificationTargetPresent(profileId: nil, load: empty, legacyPresent: { false }))
        XCTAssertTrue(notificationTargetPresent(profileId: legacyProfileId, load: empty, legacyPresent: { true }))
    }

    func testPaymentKeyLimitKeepsCurrentHistory() {
        let known = (1...SyncSchedule.maxPaymentKeys).map { "id:\($0)" }
        let seen = Set((1...SyncSchedule.maxPaymentKeys + 20).map { "old:\($0)" })
        let merged = mergePaymentKeys(known, seen)
        XCTAssertEqual(merged.count, SyncSchedule.maxPaymentKeys)
        XCTAssertTrue(known.allSatisfy { merged.contains($0) })
        XCTAssertFalse(merged.contains("old:1"))
    }

    func testHostOnlyCookieDoesNotMatchSubdomain() {
        var cookie = StoredCookie(
            name: "sid",
            value: "1",
            domain: "cabinet.vidikon.tv",
            path: "/",
            expires: nil,
            secure: true,
            hostOnly: true
        )
        let host = URL(string: "https://cabinet.vidikon.tv/")!
        let sub = URL(string: "https://x.cabinet.vidikon.tv/")!
        XCTAssertTrue(cookie.matches(url: host, now: Date()))
        XCTAssertFalse(cookie.matches(url: sub, now: Date()))
        cookie.hostOnly = false
        cookie.domain = "vidikon.tv"
        XCTAssertTrue(cookie.matches(url: URL(string: "https://cabinet.vidikon.tv/")!, now: Date()))
    }

    func testDefaultCookiePathUsesRequestDirectory() {
        XCTAssertEqual(defaultCookiePath(for: URL(string: "https://cabinet.vidikon.tv/")!), "/")
        XCTAssertEqual(defaultCookiePath(for: URL(string: "https://cabinet.vidikon.tv/api.php")!), "/")
        XCTAssertEqual(defaultCookiePath(for: URL(string: "https://cabinet.vidikon.tv/foo/bar")!), "/foo")
    }

    func testSetCookieSplitKeepsCommaInsideValue() {
        let glued = "sid=abc,def; Path=/, other=2; Path=/"
        let parts = splitSetCookieHeader(glued)
        XCTAssertEqual(parts.count, 2)
        XCTAssertTrue(parts[0].contains("abc,def"))
        XCTAssertTrue(parts[1].hasPrefix("other=2"))
        XCTAssertTrue(setCookieHasDomainAttribute("sid=1; Domain=vidikon.tv; Path=/"))
        XCTAssertFalse(setCookieHasDomainAttribute("sid=1; Path=/"))
    }

    func testCabinetURLRejectsForeignPort() {
        XCTAssertTrue(isCabinetURL(URL(string: "https://cabinet.vidikon.tv/api.php")!))
        XCTAssertTrue(isCabinetURL(URL(string: "https://cabinet.vidikon.tv:443/api.php")!))
        XCTAssertFalse(isCabinetURL(URL(string: "https://cabinet.vidikon.tv:8443/api.php")!))
    }

    func testDecodeBodyHonoursDeclaredCharset() {
        let cp1251 = "тест".data(using: .windowsCP1251)!
        let response = HTTPURLResponse(
            url: URL(string: "https://cabinet.vidikon.tv/")!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/html; charset=windows-1251"]
        )!
        XCTAssertEqual(decodeBody(cp1251, response: response), "тест")
        let latin = "café".data(using: .isoLatin1)!
        let latinResponse = HTTPURLResponse(
            url: URL(string: "https://cabinet.vidikon.tv/")!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/html; charset=iso-8859-1"]
        )!
        XCTAssertEqual(decodeBody(latin, response: latinResponse), "café")
    }

    func testTariffDateClampsToPickerRange() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 23))!
        let lower = tariffChangeMinDate(now: now, calendar: calendar)
        XCTAssertEqual(calendar.component(.month, from: lower), 1)
        XCTAssertEqual(calendar.component(.year, from: lower), 2027)
        let tooEarly = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1))!
        XCTAssertEqual(clampDate(tooEarly, notBefore: lower), lower)
    }

    func testPinFormatAndLockoutDelay() {
        XCTAssertTrue(PinStore.isValidPin("1234"))
        XCTAssertFalse(PinStore.isValidPin("12"))
        XCTAssertFalse(PinStore.isValidPin("12ab"))
        XCTAssertEqual(PinStore.lockoutDelay(failures: 4), 0)
        XCTAssertEqual(PinStore.lockoutDelay(failures: 5), 30)
        XCTAssertEqual(PinStore.lockoutDelay(failures: 20), 1800)
    }
}

private final class MemoryPinStorage: PinBlobStorage {
    var data: Data?
    var failRead = false

    func write(data: Data) -> Bool {
        self.data = data
        return true
    }

    func readDetailed() -> KeychainStore.ReadResult {
        if failRead { return .failed }
        if let data { return .found(data) }
        return .missing
    }

    func delete() -> Bool {
        data = nil
        return true
    }
}

final class PinStoreMemoryTests: XCTestCase {
    func testAttemptsSurviveNewStoreInstanceAndIgnoreWallClock() {
        let memory = MemoryPinStorage()
        var uptime: TimeInterval = 1_000
        let store = PinStore(storage: memory, uptime: { uptime })
        XCTAssertTrue(store.enable(pin: "1234"))
        for _ in 0..<5 {
            XCTAssertFalse(store.verify(pin: "0000"))
        }
        XCTAssertGreaterThan(store.lockoutRemaining(), 0)
        let again = PinStore(storage: memory, uptime: { uptime })
        XCTAssertGreaterThan(again.lockoutRemaining(), 0)
        XCTAssertFalse(again.verify(pin: "1234"))
        uptime += 31
        XCTAssertEqual(again.lockoutRemaining(), 0, accuracy: 0.5)
        XCTAssertTrue(again.verify(pin: "1234"))
    }

    func testRebootKeepsLockoutInsteadOfClearingIt() {
        let memory = MemoryPinStorage()
        var uptime: TimeInterval = 5_000
        let store = PinStore(storage: memory, uptime: { uptime })
        XCTAssertTrue(store.enable(pin: "1234"))
        for _ in 0..<5 { _ = store.verify(pin: "0000") }
        uptime = 10
        XCTAssertGreaterThan(store.lockoutRemaining(), 0)
    }

    func testLegacyRecordWithoutVersionStillVerifies() throws {
        let memory = MemoryPinStorage()
        let writer = PinStore(storage: memory, uptime: { 100 })
        XCTAssertTrue(writer.enable(pin: "4321"))
        var record = try JSONDecoder().decode(PinRecord.self, from: memory.data!)
        record.version = nil
        record.iterations = nil
        memory.data = try JSONEncoder().encode(record)
        let reader = PinStore(storage: memory, uptime: { 100 })
        XCTAssertTrue(reader.settings().hasPin)
        XCTAssertTrue(reader.verify(pin: "4321"))
    }

    func testShortSaltMarksProtectionCorrupted() throws {
        let memory = MemoryPinStorage()
        let record = PinRecord(
            version: 2,
            enabled: true,
            kdf: "PBKDF2WithHmacSHA256",
            iterations: 120_000,
            salt: Data("short".utf8).base64EncodedString(),
            hash: Data(repeating: 1, count: 32).base64EncodedString(),
            biometric: false
        )
        memory.data = try JSONEncoder().encode(record)
        let store = PinStore(storage: memory)
        XCTAssertTrue(store.settings().corrupted)
        XCTAssertFalse(store.verify(pin: "1234"))
    }
}

private final class FailingProfileBlobStorage: ProfileBlobStorage {
    func write(account: String, data: Data) -> Bool { false }
    func readDetailed(account: String) -> KeychainStore.ReadResult { .failed }
    func delete(account: String) -> Bool { false }
}

final class ProfileStoreReadFailureTests: XCTestCase {
    func testUnreadableStoreDoesNotLookLikeSuccessfulEmptyLoad() {
        let store = ProfileStore(storage: FailingProfileBlobStorage())
        XCTAssertNil(store.load())
        XCTAssertNil(store.stateIfReadable())
        // Первый сбой без кэша тоже не должен выглядеть как «абонентов нет».
        XCTAssertNil(store.state())
        switch store.add(login: "user", password: "secret") {
        case .storageError:
            break
        default:
            XCTFail("запись при сбое чтения должна оставаться закрытой")
        }
    }

    func testFailedReadKeepsLastSuccessfulSnapshot() {
        let memory = ToggleProfileBlobStorage()
        let store = ProfileStore(storage: memory)
        switch store.add(login: "user", password: "secret") {
        case .added:
            break
        default:
            XCTFail("профиль должен сохраниться")
        }
        XCTAssertEqual(store.state()?.profiles.map(\.login), ["user"])
        memory.failReads = true
        XCTAssertNil(store.load())
        XCTAssertEqual(store.state()?.profiles.map(\.login), ["user"])
        XCTAssertEqual(store.stateIfReadable()?.profiles.map(\.login), ["user"])
    }

    func testMissingBlobIsEmptyWithoutBeingAReadFailure() {
        let store = ProfileStore(storage: ToggleProfileBlobStorage())
        XCTAssertEqual(store.state()?.profiles.isEmpty, true)
        XCTAssertEqual(store.load()?.damaged, false)
    }
}

/// Память с переключаемым сбоем чтения: проверяем lastKnown после успеха.
private final class ToggleProfileBlobStorage: ProfileBlobStorage {
    private var items: [String: Data] = [:]
    var failReads = false

    func write(account: String, data: Data) -> Bool {
        items[account] = data
        return true
    }

    func readDetailed(account: String) -> KeychainStore.ReadResult {
        if failReads { return .failed }
        if let data = items[account] { return .found(data) }
        return .missing
    }

    func delete(account: String) -> Bool {
        items.removeValue(forKey: account)
        return true
    }
}
