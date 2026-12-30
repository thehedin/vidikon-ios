import XCTest
@testable import Vidikon

final class Wave4FixesTests: XCTestCase {
    func testNotificationSwitchStopsAfterSharedAttemptCap() {
        XCTAssertTrue(NotificationSwitchPolicy.canAttempt(attempts: 2))
        XCTAssertFalse(NotificationSwitchPolicy.canAttempt(attempts: 3))
        XCTAssertTrue(NotificationSwitchPolicy.cooldownActive(lastAttempt: Date(), now: Date()))
        XCTAssertFalse(
            NotificationSwitchPolicy.cooldownActive(
                lastAttempt: Date(timeIntervalSinceNow: -2),
                now: Date()
            )
        )
    }

    func testEmptyProfileBlobIsDamagedWhileMissingStaysEmpty() {
        XCTAssertFalse(ProfileCodec.inspect(nil).damaged)
        XCTAssertTrue(ProfileCodec.inspect("").damaged)
        XCTAssertTrue(ProfileCodec.inspect("  ").damaged)
    }

    func testGreetingFioIsPrefetchedOnlyOnFirstColdNonDemoLogin() {
        XCTAssertTrue(shouldPrefetchGreetingFio(hadNoSession: true, savedFio: nil, demo: false))
        XCTAssertTrue(shouldPrefetchGreetingFio(hadNoSession: true, savedFio: "   ", demo: false))
        XCTAssertFalse(shouldPrefetchGreetingFio(hadNoSession: true, savedFio: "Иванов Иван", demo: false))
        XCTAssertFalse(shouldPrefetchGreetingFio(hadNoSession: false, savedFio: nil, demo: false))
        XCTAssertFalse(shouldPrefetchGreetingFio(hadNoSession: true, savedFio: nil, demo: true))
    }

    func testAcceptSurvivingRefusesEmptyRemainderAndKeepsBackup() {
        let memory = Wave4MemoryProfileStorage()
        let store = ProfileStore(storage: memory)
        switch store.add(login: "kept", password: "secret") {
        case .added:
            break
        default:
            XCTFail("нужен здоровый профиль для backup")
        }
        switch store.add(login: "second", password: "secret") {
        case .added:
            break
        default:
            XCTFail("нужен второй профиль, чтобы backup стал предыдущим blob")
        }
        _ = store.load()
        let backup = memory.raw(ProfileStore.backupAccount)
        XCTAssertNotNil(backup)
        memory.put(#"{"version":2,"profiles":[{"id":"bad"}]}"#, account: ProfileStore.stateAccount)
        XCTAssertEqual(store.load()?.damaged, true)
        XCTAssertNil(store.acceptSurviving())
        XCTAssertEqual(memory.raw(ProfileStore.backupAccount), backup)
        XCTAssertEqual(memory.raw(ProfileStore.stateAccount), #"{"version":2,"profiles":[{"id":"bad"}]}"#)
    }

    func testSuccessfulReadsDoNotRewriteBackup() {
        let memory = Wave4MemoryProfileStorage()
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
            XCTFail("нужен второй профиль, чтобы backup стал предыдущим blob")
        }
        let backup = memory.raw(ProfileStore.backupAccount)
        XCTAssertNotNil(backup)
        _ = store.load()
        _ = store.state()
        _ = store.load()
        XCTAssertEqual(memory.raw(ProfileStore.backupAccount), backup)
        XCTAssertNotEqual(memory.raw(ProfileStore.stateAccount), backup)
    }

    func testHealthyEmptyReadDoesNotClobberBackupWithProfiles() {
        let memory = Wave4MemoryProfileStorage()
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
            XCTFail("нужен второй профиль, чтобы backup стал предыдущим blob")
        }
        _ = store.load()
        let backup = memory.raw(ProfileStore.backupAccount)
        memory.put(ProfileCodec.encode(ProfileState()), account: ProfileStore.stateAccount)
        let loaded = store.load()
        XCTAssertEqual(loaded?.damaged, false)
        XCTAssertEqual(loaded?.state.profiles.isEmpty, true)
        XCTAssertEqual(memory.raw(ProfileStore.backupAccount), backup)
    }

    func testMigrationKeepsVersion1BlobInBackup() {
        let memory = Wave4MemoryProfileStorage()
        let store = ProfileStore(storage: memory)
        let raw = #"{"version":1,"activeId":"id-1","profiles":[{"id":"id-1","login":"legacy","password":"secret"}]}"#
        memory.put(raw, account: ProfileStore.stateAccount)
        XCTAssertEqual(store.load()?.damaged, false)
        XCTAssertNil(memory.raw(ProfileStore.backupAccount))
        XCTAssertEqual(ProfileCodec.storedVersion(memory.raw(ProfileStore.stateAccount)), 1)
        XCTAssertTrue(store.setActive(id: "id-1"))
        XCTAssertEqual(ProfileCodec.inspect(memory.raw(ProfileStore.backupAccount)).state.profiles.map(\.login), ["legacy"])
        XCTAssertEqual(ProfileCodec.storedVersion(memory.raw(ProfileStore.stateAccount)), ProfileCodec.version)
    }

    func testUnreadableLoadStaysDamagedWithoutPretendingEmpty() {
        let load = ProfileStore.unreadableLoad()
        XCTAssertTrue(load.damaged)
        XCTAssertTrue(load.state.profiles.isEmpty)
        XCTAssertFalse(load.canRollback)
    }

    func testStatusBarHookDoesNotSwapImplementations() {
        XCTAssertFalse(CabinetStatusBarHook.usesImplementationSwap())
    }

    func testPaymentResultRequiresSamePendingStamp() {
        XCTAssertTrue(paymentResultStillApplies(
            capturedStartedAt: 10,
            currentStartedAt: 10,
            credited: false,
            epochCurrent: true
        ))
        XCTAssertFalse(paymentResultStillApplies(
            capturedStartedAt: 10,
            currentStartedAt: 11,
            credited: false,
            epochCurrent: true
        ))
        XCTAssertFalse(paymentResultStillApplies(
            capturedStartedAt: 10,
            currentStartedAt: 10,
            credited: false,
            epochCurrent: false
        ))
        XCTAssertTrue(paymentResultStillApplies(
            capturedStartedAt: 10,
            currentStartedAt: 0,
            credited: true,
            epochCurrent: true
        ))
        XCTAssertTrue(reauthMayPublishPendingChange(capturedGeneration: 4, currentGeneration: 4))
        XCTAssertFalse(reauthMayPublishPendingChange(capturedGeneration: 4, currentGeneration: 5))
    }

    func testPinIterationsRejectTrapAndUnboundedRounds() {
        XCTAssertEqual(PinStore.allowedIterations(120_000), 120_000)
        XCTAssertNil(PinStore.allowedIterations(1))
        XCTAssertNil(PinStore.allowedIterations(-1))
        XCTAssertNil(PinStore.allowedIterations(Int(UInt32.max)))
        XCTAssertNil(PinStore.allowedIterations(2_000_000))
        XCTAssertNotNil(PinStore.allowedIterations(nil))
    }

    func testUnparsedBalanceDoesNotAdvanceCheckStamp() {
        XCTAssertFalse(balanceCheckShouldAdvance(parsedBalance: false, parsedRent: true))
        XCTAssertFalse(balanceCheckShouldAdvance(parsedBalance: true, parsedRent: false))
        XCTAssertTrue(balanceCheckShouldAdvance(parsedBalance: true, parsedRent: true))
        let merged = mergedSeenPaymentKeys(planned: ["a"], current: ["b"], known: ["a", "b"])
        XCTAssertEqual(merged, ["a", "b"])
    }

    func testTariffUnchangedTextIsNotSuccess() {
        XCTAssertFalse(tariffChangeSucceeded(
            "<html><body><div class=\"page-message\">Тариф не изменён</div></body></html>",
            url: "https://cabinet.vidikon.tv/api.php?r=internet/tariffChanging&step=4"
        ))
        XCTAssertFalse(tariffChangeSucceeded(
            "<html><body><div class=\"alert\">Тариф не изменен</div></body></html>",
            url: "https://cabinet.vidikon.tv/api.php?r=internet/tariffChanging&step=4"
        ))
        XCTAssertTrue(tariffChangeSucceeded(
            "<html><body><div class=\"alert alert-success\">Тариф успешно изменён</div></body></html>",
            url: "https://cabinet.vidikon.tv/api.php?r=internet/tariffChanging"
        ))
    }

    func testConnectLimitAppliesBeforeFullBuffer() {
        XCTAssertFalse(connectResponseExceedsLimit(ConnectClient.maxResponseBytes))
        XCTAssertTrue(connectResponseExceedsLimit(ConnectClient.maxResponseBytes + 1))
    }

    func testSetCookieSplitWithoutAttributes() {
        let parts = splitSetCookieHeader("a=1, b=2")
        XCTAssertEqual(parts, ["a=1", "b=2"])
        let kept = splitSetCookieHeader("sid=abc,def")
        XCTAssertEqual(kept, ["sid=abc,def"])
    }

    func testDecodeBodyReadsBOMAndMetaCharset() {
        var bom = Data([0xEF, 0xBB, 0xBF])
        bom.append(Data("привет".utf8))
        let utf = HTTPURLResponse(
            url: URL(string: "https://cabinet.vidikon.tv/")!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/html"]
        )!
        XCTAssertEqual(decodeBody(bom, response: utf), "привет")
        XCTAssertEqual(charsetFromBOM(bom), "utf-8")
        let meta = Data("<html><meta charset=\"windows-1251\"><body>тест".utf8)
        XCTAssertEqual(charsetFromHTMLMeta(meta), "windows-1251")
        let cp1251 = "тест".data(using: .windowsCP1251)!
        var html = Data("<html><meta charset=windows-1251><body>".utf8)
        html.append(cp1251)
        XCTAssertEqual(decodeBody(html, response: utf), "<html><meta charset=windows-1251><body>тест")
    }

    func testMarketRejectsHTMLOnHTTP200() {
        XCTAssertFalse(marketResponseLooksLikeJSON("<html>login</html>"))
        XCTAssertTrue(marketResponseLooksLikeJSON(#"{"response":{"items":[]}}"#))
        XCTAssertTrue(marketResponseLooksLikeJSON(#"{"error":{"error_code":5}}"#))
    }

    func testVkWallWithoutCacheIsAParseFailure() {
        XCTAssertFalse(vkWallGetPresent("<html><body>empty</body></html>"))
        XCTAssertFalse(vkWallGetPresent("{\"apiPrefetchCache\":[]}"))
        XCTAssertTrue(vkWallGetPresent("{\"apiPrefetchCache\":[{\"method\":\"wall.get\",\"response\":{\"items\":[]}}]}"))
    }

    func testProfileSwitchClearsDataOnlyAfterSuccessfulLogin() {
        XCTAssertFalse(profileSwitchClearsSubscriberData(loginSucceeded: false, persistSucceeded: true))
        XCTAssertFalse(profileSwitchClearsSubscriberData(loginSucceeded: true, persistSucceeded: false))
        XCTAssertFalse(profileSwitchClearsSubscriberData(loginSucceeded: false, persistSucceeded: false))
        XCTAssertTrue(profileSwitchClearsSubscriberData(loginSucceeded: true, persistSucceeded: true))
    }

    func testWipeClearsNewsTaskAndNotificationOpenPending() {
        XCTAssertTrue(wipeClearsNewsTask())
        XCTAssertTrue(wipeClearsNotificationOpenPending())
    }

    func testPrivacyCurtainCoversInactiveWhenPinEnabled() {
        XCTAssertTrue(privacyCurtainVisible(sceneActive: false, pinEnabled: true, corrupted: false))
        XCTAssertTrue(privacyCurtainVisible(sceneActive: false, pinEnabled: false, corrupted: true))
        XCTAssertFalse(privacyCurtainVisible(sceneActive: true, pinEnabled: true, corrupted: false))
        XCTAssertFalse(privacyCurtainVisible(sceneActive: false, pinEnabled: false, corrupted: false))
    }

    func testFailedApplySuccessClearsBusyOnlyForCurrentSession() {
        XCTAssertTrue(sessionOpClearsBusyAfterFailedApply(stillCurrent: true, clearsOnCancel: false))
        XCTAssertTrue(sessionOpClearsBusyAfterFailedApply(stillCurrent: false, clearsOnCancel: true))
        XCTAssertFalse(sessionOpClearsBusyAfterFailedApply(stillCurrent: false, clearsOnCancel: false))
    }
}

private final class Wave4MemoryProfileStorage: ProfileBlobStorage {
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
