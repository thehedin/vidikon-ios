import XCTest
@testable import Vidikon

final class Wave3SessionPolicyTests: XCTestCase {
    func testSkipPasswordAppliesOnlyMatchingActiveProfile() {
        let current = Profile(id: "a", login: "alice", password: "p")
        let other = Profile(id: "b", login: "bob", password: "q")
        let saved = ProfileState(profiles: [current, other], activeId: "a")
        XCTAssertTrue(sessionProfileMatchesLogin(saved, login: "Alice"))
        XCTAssertFalse(sessionProfileMatchesLogin(saved, login: "bob"))
        XCTAssertFalse(sessionProfileMatchesLogin(ProfileState(profiles: [current], activeId: nil), login: "alice"))
    }

    func testWrongPasswordIsADefinitiveLoginFailure() {
        XCTAssertTrue(LoginFailurePolicy.isDefinitive("Неверный пароль"))
        XCTAssertTrue(LoginFailurePolicy.isDefinitive("Неверный логин или пароль"))
        XCTAssertFalse(LoginFailurePolicy.isDefinitive("Не удалось подключиться к кабинету"))
    }

    func testNotificationSilentLoginStopsAfterSharedAttemptCap() {
        XCTAssertTrue(NotificationLoginPolicy.shouldStart(
            token: nil,
            alreadyAttempted: false,
            pendingToken: nil,
            loading: false,
            profileBusy: false,
            profilesLoaded: true,
            hasActiveProfile: true,
            attempts: 2
        ))
        XCTAssertFalse(NotificationLoginPolicy.shouldStart(
            token: nil,
            alreadyAttempted: false,
            pendingToken: nil,
            loading: false,
            profileBusy: false,
            profilesLoaded: true,
            hasActiveProfile: true,
            attempts: 3
        ))
    }

    func testUnparsedRentDoesNotHaveToSkipPaymentObservation() {
        let accounts = [
            ServiceAccount(login: "a", tariff: nil, rent: "н/д", status: nil, address: nil),
            ServiceAccount(login: "b", tariff: nil, rent: "500", status: nil, address: nil),
        ]
        XCTAssertTrue(unparsedRentSkipsBalanceOnly(accounts))
        let observation = PaymentObservation(seen: [], baselineReady: true)
        let payment = Payment(date: "23.12.2026", amount: "100", status: "зачислен", paymentId: "1")
        let plan = observePayments([payment], observation)
        XCTAssertEqual(plan.observation.baselineReady, true)
    }

    func testHiddenPreviewCategoriesCarryPublicPlaceholder() {
        let categories = NotificationPoster.previewCategories()
        let news = categories.first { $0.identifier == NotificationPoster.newsCategory }
        let billing = categories.first { $0.identifier == NotificationPoster.billingCategory }
        XCTAssertEqual(news?.hiddenPreviewsBodyPlaceholder, "Новости сообщества «Видикон»")
        XCTAssertEqual(billing?.hiddenPreviewsBodyPlaceholder, "Откройте Видикон, чтобы увидеть подробности")
    }
}

final class Wave3SessionGateTests: XCTestCase {
    func testLateExpiryAfterSuccessfulReauthDoesNotLoginAgain() async {
        let gate = SessionGate()
        let client = CabinetClient()
        let calls = Wave3CallCounter()
        let started = Date()
        do {
            try await gate.reauthenticate(
                enteredAt: started,
                client: client,
                generation: 11,
                login: "user",
                password: "secret"
            ) {
                await calls.increment()
                return .success(token: "t", balance: nil, accounts: [])
            }
            try await Task.sleep(nanoseconds: 20_000_000)
            try await gate.reauthenticate(
                enteredAt: started,
                client: client,
                generation: 11,
                login: "user",
                password: "secret"
            ) {
                await calls.increment()
                return .success(token: "t2", balance: nil, accounts: [])
            }
        } catch {
            XCTFail("late expiry of the same wave must reuse the restored session, got \(error)")
        }
        let performed = await calls.value
        XCTAssertEqual(performed, 1)
    }

    func testRequestStartedAfterReauthStillLogsInAgain() async {
        let gate = SessionGate()
        let client = CabinetClient()
        let calls = Wave3CallCounter()
        do {
            try await gate.reauthenticate(
                enteredAt: Date(),
                client: client,
                generation: 12,
                login: "user",
                password: "secret"
            ) {
                await calls.increment()
                return .success(token: "t", balance: nil, accounts: [])
            }
            try await Task.sleep(nanoseconds: 20_000_000)
            try await gate.reauthenticate(
                enteredAt: Date(),
                client: client,
                generation: 12,
                login: "user",
                password: "secret"
            ) {
                await calls.increment()
                return .success(token: "t2", balance: nil, accounts: [])
            }
        } catch {
            XCTFail("a later request must be able to restore the session again, got \(error)")
        }
        let performed = await calls.value
        XCTAssertEqual(performed, 2)
    }
}

private actor Wave3CallCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}

private final class Wave3MemoryPinStorage: PinBlobStorage {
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

final class Wave3PinStoreTests: XCTestCase {
    func testRebootReanchorsLockoutInsteadOfHoldingUntilOldUptime() {
        let memory = Wave3MemoryPinStorage()
        var uptime: TimeInterval = 5_000
        let store = PinStore(storage: memory, uptime: { uptime })
        XCTAssertTrue(store.enable(pin: "1234"))
        for _ in 0..<5 { _ = store.verify(pin: "0000") }
        uptime = 10
        XCTAssertGreaterThan(store.lockoutRemaining(), 0)
        uptime = 41
        XCTAssertEqual(store.lockoutRemaining(), 0, accuracy: 0.5)
        XCTAssertTrue(store.verify(pin: "1234"))
    }

    func testFailedAttemptWriteDoesNotLiftTheLimit() {
        let memory = Wave3MemoryPinStorage()
        var uptime: TimeInterval = 100
        let writer = PinStore(storage: memory, uptime: { uptime })
        XCTAssertTrue(writer.enable(pin: "1234"))
        memory.failWrites = true
        for _ in 0..<5 {
            XCTAssertFalse(writer.verify(pin: "0000"))
        }
        let reader = PinStore(storage: memory, uptime: { uptime })
        XCTAssertGreaterThan(reader.lockoutRemaining(), 0)
        XCTAssertFalse(reader.verify(pin: "1234"))
    }
}

private final class Wave3MemoryProfileStorage: ProfileBlobStorage {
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

final class Wave3ProfileStoreTests: XCTestCase {
    func testUnknownVersionContinueDoesNotWriteEmptyStateOrClobberBackup() {
        let memory = Wave3MemoryProfileStorage()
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
        let unknown = #"{"version":9,"profiles":[{"id":"1","login":"a","password":"p"}]}"#
        memory.put(unknown, account: ProfileStore.stateAccount)
        XCTAssertEqual(store.load()?.unknownVersion, true)
        XCTAssertNil(store.acceptSurviving())
        XCTAssertEqual(memory.raw(ProfileStore.stateAccount), unknown)
        XCTAssertEqual(memory.raw(ProfileStore.backupAccount), backup)
    }

    func testRescueCopyCanBeRolledBackWhenBackupIsGone() {
        let memory = Wave3MemoryProfileStorage()
        let store = ProfileStore(storage: memory)
        let raw = #"{"version":2,"activeId":"ok","profiles":[{"id":"ok","login":"good","password":"p"}]}"#
        memory.put(raw, account: ProfileStore.stateAccount)
        XCTAssertTrue(store.saveRescueCopy())
        memory.put("{broken", account: ProfileStore.stateAccount)
        _ = memory.delete(account: ProfileStore.backupAccount)
        XCTAssertEqual(store.load()?.canRollback, true)
        let restored = store.rollbackToRescue()
        XCTAssertEqual(restored?.damaged, false)
        XCTAssertEqual(restored?.state.profiles.map(\.login), ["good"])
        XCTAssertEqual(memory.raw(ProfileStore.stateAccount), raw)
    }
}

final class Wave3Priority2Tests: XCTestCase {
    func testPublicSuffixCookieIsRejected() {
        XCTAssertTrue(isPublicCookieSuffix("tv"))
        XCTAssertTrue(isPublicCookieSuffix("ru"))
        XCTAssertFalse(isPublicCookieSuffix("vidikon.tv"))
        var cookie = StoredCookie(
            name: "sid",
            value: "1",
            domain: "tv",
            path: "/",
            expires: nil,
            secure: true,
            hostOnly: false
        )
        XCTAssertFalse(cookie.matches(url: URL(string: "https://cabinet.vidikon.tv/")!, now: Date()))
        cookie.domain = "vidikon.tv"
        XCTAssertTrue(cookie.matches(url: URL(string: "https://cabinet.vidikon.tv/")!, now: Date()))
    }

    func testCookieOrderPrefersLongerPathThenOlderCookie() {
        let jar = MemoryCookieJar()
        let older = StoredCookie(name: "a", value: "1", domain: "cabinet.vidikon.tv", path: "/", expires: nil, secure: true, hostOnly: true, created: Date(timeIntervalSince1970: 10))
        let newer = StoredCookie(name: "b", value: "2", domain: "cabinet.vidikon.tv", path: "/", expires: nil, secure: true, hostOnly: true, created: Date(timeIntervalSince1970: 20))
        let longer = StoredCookie(name: "c", value: "3", domain: "cabinet.vidikon.tv", path: "/api", expires: nil, secure: true, hostOnly: true, created: Date(timeIntervalSince1970: 30))
        jar.store([newer, older, longer], for: "cabinet.vidikon.tv")
        let names = jar.cookies(for: URL(string: "https://cabinet.vidikon.tv/api/x")!).map(\.name)
        XCTAssertEqual(names, ["c", "a", "b"])
    }

    func testHistoryURLKeepsASingleDate() {
        let client = CabinetClient()
        let onlyFrom = client.historyURL("/api.php?r=payment/history", from: "2026-01-01", to: nil)
        XCTAssertTrue(onlyFrom.contains("dtfrom"))
        XCTAssertFalse(onlyFrom.contains("dtto"))
        let onlyTo = client.historyURL("/api.php?r=payment/history", from: "", to: "2026-02-01")
        XCTAssertTrue(onlyTo.contains("dtto"))
        XCTAssertEqual(client.historyURL("/api.php?r=payment/history", from: nil, to: nil), "/api.php?r=payment/history")
    }

    func testGatewayMetaRefreshOnCabinetPage() {
        let html = #"<html><head><meta http-equiv="refresh" content="0;url=https://paymaster.ru/payment/start"></head></html>"#
        let url = paymentGatewayRefreshURL(html, base: URL(string: "https://cabinet.vidikon.tv/api.php?r=payment/paymaster")!)
        XCTAssertEqual(url?.host, "paymaster.ru")
        XCTAssertEqual(url?.scheme, "https")
    }

    func testTariffOptionAcceptsUnencodedTarid() {
        let html = """
        <table><tr><td><a href="/api.php?r=internet/tariffChanging&step=3&params[3][tarid]=720">Интернет-400</a></td><td>desc</td><td>1</td></tr></table>
        """
        XCTAssertEqual(parseTariffOptions(html).first?.tarid, "720")
    }

    func testAgreementIdWithoutHyphen() {
        let html = #"<a class="show-vgroups" id="90001" url="/grid" crf="tok"></a>"#
        XCTAssertEqual(parseAccountMeta(html).agrmid, "90001")
        let dashed = #"<a class="show-vgroups" id="agr-90002" url="/grid" crf="tok"></a>"#
        XCTAssertEqual(parseAccountMeta(dashed).agrmid, "90002")
    }

    func testNumericJSONRentAndProfileFields() {
        let payload = #"{"body":[{"login":"u","tarifdescr":"T","rent":500,"state":"ok","address":"x"}]}"#
        let rows = try? parseVgroups(payload)
        XCTAssertEqual(rows?.first?.rent, "500")
        let raw = #"{"version":2,"activeId":1,"profiles":[{"id":1,"login":"user","password":"p","updatedAt":1}]}"#
        let decoded = ProfileCodec.inspect(raw)
        XCTAssertEqual(decoded.state.profiles.first?.id, "1")
        XCTAssertEqual(decoded.state.profiles.first?.login, "user")
    }

    func testVgroupsWithoutBodyIsNotTreatedAsEmptyList() {
        XCTAssertThrowsError(try parseVgroups("{}"))
        XCTAssertThrowsError(try parseVgroups(#"{"success":true}"#))
        XCTAssertTrue((try? parseVgroups(#"{"body":[]}"#))?.isEmpty == true)
    }

    func testNewsFailureIsNotShownAsEmptyFeed() {
        XCTAssertEqual(
            newsFeedFailureMessage(postsEmpty: true, errorMessage: "Не удалось прочитать ленту новостей"),
            "Не удалось прочитать ленту новостей"
        )
        XCTAssertEqual(newsFeedFailureMessage(postsEmpty: true, errorMessage: nil), "Не удалось загрузить новости")
        XCTAssertNil(newsFeedFailureMessage(postsEmpty: false, errorMessage: "сеть"))
    }

    func testMarketCatalogRequiresItemsArray() {
        XCTAssertTrue(marketResponseHasItems(#"{"response":{"items":[]}}"#))
        XCTAssertFalse(marketResponseHasItems("{}"))
        XCTAssertFalse(marketResponseHasItems(#"{"success":true}"#))
        XCTAssertFalse(marketResponseHasItems(#"{"error":{"error_code":5}}"#))
        XCTAssertFalse(marketResponseHasItems("<html>login</html>"))
    }

    func testBalanceFallbackSelector() {
        let html = #"<div class="balance">12,50 руб.</div>"#
        XCTAssertEqual(parseBalance(html)?.balance, "12,50")
    }

    func testPageMessageErrorIsReadWithoutTreatingSuccessAsFailure() {
        XCTAssertEqual(errorText(#"<div class="page-message">Не удалось выполнить операцию</div>"#), "Не удалось выполнить операцию")
        XCTAssertNil(errorText(#"<div class="page-message">Смена тарифа запланирована</div>"#))
    }

    func testConnectRejectsOversizedAndForeignHostHelpers() {
        XCTAssertTrue(ConnectClient.isProviderHost("vidikon.tv"))
        XCTAssertTrue(ConnectClient.isProviderHost("www.vidikon.tv"))
        XCTAssertFalse(ConnectClient.isProviderHost("evil.example"))
        XCTAssertEqual(ConnectClient.maxResponseBytes, 5 * 1024 * 1024)
    }

    func testCabinetCalendarStaysGregorian() {
        let calendar = CabinetUIState.cabinetCalendar()
        XCTAssertEqual(calendar.identifier, .gregorian)
        XCTAssertEqual(calendar.timeZone.identifier, "Europe/Moscow")
    }

    func testNeighborOperationKeepsTheSameEpoch() {
        XCTAssertEqual(sessionOpEpochForNewWork(4), 4)
        XCTAssertEqual(sessionOpEpochAfterInvalidate(4), 5)
        XCTAssertTrue(sessionOpClearsBusyOnCancel(captured: 4, current: 4))
        XCTAssertFalse(sessionOpClearsBusyOnCancel(captured: 4, current: 5))
        XCTAssertTrue(sessionOpStillCurrent(captured: 4, current: 4, cancelled: false))
    }

    func testRemovingActiveProfileClearsSessionBeforeSwitch() {
        XCTAssertTrue(profileRemovalClearsSessionBeforeSwitch(removedActive: true))
        XCTAssertFalse(profileRemovalClearsSessionBeforeSwitch(removedActive: false))
        XCTAssertTrue(profileSwitchRequiresSetActive(true))
        XCTAssertFalse(profileSwitchRequiresSetActive(false))
    }

    func testCancelledURLErrorBecomesCancellation() {
        let cancelled = mappedTransportFailure(URLError(.cancelled), oversized: false)
        XCTAssertTrue(cancelled is CancellationError)
        let oversized = mappedTransportFailure(URLError(.cancelled), oversized: true)
        XCTAssertEqual((oversized as? CabinetFailure)?.message, "Ответ кабинета слишком большой")
        let timeout = mappedTransportFailure(URLError(.timedOut), oversized: false)
        XCTAssertEqual((timeout as? URLError)?.code, .timedOut)
    }

    func testPendingChangeDiesWithSessionStamp() {
        XCTAssertTrue(pendingChangeBelongsToSession(tokenStamp: 3, sessionStamp: 3))
        XCTAssertFalse(pendingChangeBelongsToSession(tokenStamp: 3, sessionStamp: 4))
        XCTAssertFalse(pendingChangeBelongsToSession(tokenStamp: nil, sessionStamp: 3))
    }

    func testCaptchaFallsBackToSiteKeyForV3() {
        XCTAssertEqual(CaptchaTokenProvider.captchaExecuteMode(widgetCount: 1, siteKey: nil), "widget")
        XCTAssertEqual(CaptchaTokenProvider.captchaExecuteMode(widgetCount: 0, siteKey: "abc"), "sitekey")
        XCTAssertEqual(CaptchaTokenProvider.captchaExecuteMode(widgetCount: 0, siteKey: "  "), "none")
    }

    func testEmptyMarketCatalogGetsAMessage() {
        XCTAssertEqual(emptyMarketCatalogMessage(isEmpty: true), "В каталоге пока нет тарифов")
        XCTAssertNil(emptyMarketCatalogMessage(isEmpty: false))
        XCTAssertEqual(emptyMarketProductsMessage(isEmpty: true), "В этой подборке пока нет тарифов")
        XCTAssertNil(emptyMarketProductsMessage(isEmpty: false))
    }

    func testVkResolutionKeepsFeedOrder() {
        let client = VkClient()
        let urls = [
            "https://vk.cc/b",
            "https://example.com/skip",
            "https://vk.cc/a",
            "https://vk.cc/b",
            "https://vk.cc/c",
        ]
        XCTAssertEqual(
            orderedVkResolutionTargets(urls, needsResolution: client.needsResolution),
            ["https://vk.cc/b", "https://vk.cc/a", "https://vk.cc/c"]
        )
    }

    func testStaleConnectGenerationIsIgnored() {
        XCTAssertTrue(connectWorkStillCurrent(captured: 2, current: 2))
        XCTAssertFalse(connectWorkStillCurrent(captured: 2, current: 3))
    }

    func testWipeCancelClearsSubmittedScheduleFlag() {
        let flags = notificationScheduleFlagsAfterCancel()
        XCTAssertFalse(flags.submittedThisLaunch)
        XCTAssertTrue(flags.cancelRequested)
    }

    func testCabinetLoadChecksPendingPaymentWhenSessionExists() {
        XCTAssertTrue(shouldCheckPendingCreditAfterCabinetLoad(hasToken: true))
        XCTAssertFalse(shouldCheckPendingCreditAfterCabinetLoad(hasToken: false))
    }

    func testCabinetPeriodIsComputedForEachNewState() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let first = calendar.date(from: DateComponents(year: 2026, month: 12, day: 23))!
        let nextDay = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24))!
        let firstPeriod = CabinetUIState.defaultPeriod(now: first, calendar: calendar)
        let nextPeriod = CabinetUIState.defaultPeriod(now: nextDay, calendar: calendar)
        XCTAssertEqual(firstPeriod.1, "2026-12-23")
        XCTAssertEqual(nextPeriod.1, "2026-12-24")
        let state = CabinetUIState()
        let fresh = CabinetUIState.defaultPeriod()
        XCTAssertEqual(state.periodFrom, fresh.0)
        XCTAssertEqual(state.periodTo, fresh.1)
    }

    func testDeniedNotificationPermissionOpensSettings() {
        XCTAssertTrue(notificationMasterDeniedOpensSettings(granted: false))
        XCTAssertFalse(notificationMasterDeniedOpensSettings(granted: true))
    }

    func testCancelledPinDialogDoesNotApplyVerifyResult() {
        XCTAssertFalse(pinDialogResultApplies(cancelled: true))
        XCTAssertTrue(pinDialogResultApplies(cancelled: false))
    }

    func testPaymentWebViewDoesNotKeepGatewayCookies() {
        XCTAssertFalse(paymentGatewayUsesPersistentStore())
    }

    func testConnectResponseLimitIsFiveMegabytes() {
        XCTAssertFalse(connectResponseExceedsLimit(ConnectClient.maxResponseBytes))
        XCTAssertTrue(connectResponseExceedsLimit(ConnectClient.maxResponseBytes + 1))
    }

    func testUnparsedRentIsDetectedWithoutBlockingPayments() {
        let accounts = [
            ServiceAccount(login: "a", tariff: nil, rent: "н/д", status: nil, address: nil),
        ]
        XCTAssertTrue(unparsedRentSkipsBalanceOnly(accounts))
        XCTAssertFalse(unparsedRentSkipsBalanceOnly([
            ServiceAccount(login: "b", tariff: nil, rent: "500", status: nil, address: nil),
        ]))
    }
}
