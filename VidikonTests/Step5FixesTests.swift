import XCTest
@testable import Vidikon

final class Step5FixesTests: XCTestCase {
    func testStaleSessionDoesNotWriteDashboardOrAgreement() {
        let client = CabinetClient()
        let stamp = client.sessionStampForTest()
        let dashboard = Dashboard(balance: BalanceResponse(balance: "10"), accounts: [])
        XCTAssertTrue(client.rememberDashboardForTest(dashboard, stamp: stamp))
        XCTAssertEqual(client.cachedDashboardForTest()?.balance.balance, "10")
        XCTAssertTrue(client.rememberAgreementIdForTest("90001", stamp: stamp))
        XCTAssertEqual(client.agreementIdForTest(), "90001")

        client.clearSession()
        XCTAssertFalse(client.rememberDashboardForTest(dashboard, stamp: stamp))
        XCTAssertNil(client.cachedDashboardForTest())
        XCTAssertFalse(client.rememberAgreementIdForTest("90001", stamp: stamp))
        XCTAssertNil(client.agreementIdForTest())
    }

    func testPendingStampClearsWithToken() {
        let client = CabinetClient()
        let stamp = client.sessionStampForTest()
        let pending = PendingChange(
            login: "user",
            action: "/api.php?r=password/settings",
            csrf: "old-csrf",
            r: "password/settings",
            submitName: "yt0",
            submitValue: "Сменить"
        )
        XCTAssertTrue(client.rememberPendingForTest(token: "t1", pending: pending, stamp: stamp))
        XCTAssertEqual(client.pendingStampForTest("t1"), stamp)
        client.clearPendingForTest("t1")
        XCTAssertNil(client.pendingStampForTest("t1"))
        client.clearSession()
        XCTAssertFalse(client.rememberPendingForTest(token: "t1", pending: pending, stamp: stamp))
    }

    func testExplicitRefusalBeatsPositiveHeuristics() {
        let step1 = """
        <html><body>
        <div class="page-message">Смена тарифа не запланирована</div>
        <table><tr class="tariff-changing-vgroups-91001">
          <td><a href="/api.php?r=internet/tariffChanging&step=2">acc</a></td>
          <td>Интернет-100</td><td>500</td>
        </tr></table>
        </body></html>
        """
        let url = "https://cabinet.vidikon.tv/api.php?r=internet/tariffChanging&step=1"
        XCTAssertTrue(cabinetExplicitRefusal(step1))
        XCTAssertFalse(tariffChangeSucceeded(step1, url: url))

        let promised = """
        <html><body><div class="alert alert-success">Обещанный платёж успешно проведён, заявка не выполнена</div></body></html>
        """
        XCTAssertFalse(promisedPaymentSucceeded(
            promised,
            url: "https://cabinet.vidikon.tv/api.php?r=payment/promised"
        ))
        XCTAssertNil(voluntaryBlockSuccessMessage(
            "<html><body><p>Блокировка создана не была</p></body></html>"
        ))
    }

    func testEmptyBalanceParseReturnsNil() {
        XCTAssertNil(parseBalance("<html><body>нет баланса</body></html>"))
        XCTAssertNil(parseBalance(""))
        XCTAssertEqual(parseBalance(#"<div class="balance">12,50 руб.</div>"#)?.balance, "12,50")
    }

    func testPromisedHistoryNeedsConfirmingMarker() {
        let historyURL = "https://cabinet.vidikon.tv/api.php?r=payment/promisedhistory"
        XCTAssertFalse(promisedPaymentSucceeded("<html><body></body></html>", url: historyURL))
        XCTAssertTrue(promisedPaymentSucceeded(
            "<html><body>История обещанных платежей</body></html>",
            url: historyURL
        ))
        XCTAssertTrue(promisedHistoryConfirmed(
            "<html><body><table><tr><td>150</td></tr></table></body></html>"
        ))
    }

    func testConnectFetchRetriesBegetBeforeStatusFailure() throws {
        let challenge = try Fixtures.html("connect_beget_challenge")
        XCTAssertTrue(connectFetchShouldRetryBeget(
            body: challenge,
            alreadyUsedCookie: false,
            isChallenge: true
        ))
        XCTAssertFalse(connectFetchShouldRetryBeget(
            body: challenge,
            alreadyUsedCookie: true,
            isChallenge: true
        ))
        XCTAssertFalse(connectFetchUnavailable(status: 403, isChallenge: true))
        XCTAssertTrue(connectFetchUnavailable(status: 403, isChallenge: false))
        XCTAssertFalse(connectFetchUnavailable(status: 200, isChallenge: false))
    }

    func testDeepLinkTimeoutRestartsWithoutConsuming() {
        XCTAssertTrue(notificationWaitShouldRestart(
            ready: false,
            timedOut: true,
            attemptsExhausted: false
        ))
        XCTAssertTrue(notificationWaitShouldRestart(
            ready: true,
            timedOut: false,
            attemptsExhausted: true
        ))
        XCTAssertFalse(notificationWaitShouldRestart(
            ready: true,
            timedOut: false,
            attemptsExhausted: false
        ))
        XCTAssertFalse(notificationDeepLinkIsReady(
            locked: true,
            pendingToken: nil,
            profilesLoaded: true,
            sessionBusy: false,
            autoLoggingIn: false
        ))
        XCTAssertFalse(notificationDeepLinkIsReady(
            locked: false,
            pendingToken: "need-password",
            profilesLoaded: true,
            sessionBusy: false,
            autoLoggingIn: false
        ))
    }

    func testPaymentProgressAndReturnRequireMainFrame() {
        XCTAssertFalse(paymentReturnClosesWindow(mainFrame: false, host: "cabinet.vidikon.tv"))
        XCTAssertTrue(paymentReturnClosesWindow(mainFrame: true, host: "cabinet.vidikon.tv"))
        XCTAssertTrue(paymentNavigationMarksProgress(
            mainFrame: true,
            targetHost: "acs.bank.example",
            startHost: "paymaster.ru",
            navigationTypeIsOther: true
        ))
        XCTAssertFalse(paymentNavigationMarksProgress(
            mainFrame: false,
            targetHost: "acs.bank.example",
            startHost: "paymaster.ru",
            navigationTypeIsOther: true
        ))
        XCTAssertTrue(paymentProgressResetsOnURLChange(
            previous: "https://paymaster.ru/old",
            next: "https://paymaster.ru/new"
        ))
        XCTAssertTrue(paymentWindowCloseMatchesRequest(
            gatewayProfileId: "a",
            currentProfileId: "a",
            gatewayStartedAt: 10,
            currentStartedAt: 10
        ))
        XCTAssertFalse(paymentWindowCloseMatchesRequest(
            gatewayProfileId: "a",
            currentProfileId: "a",
            gatewayStartedAt: 10,
            currentStartedAt: 11
        ))
        XCTAssertFalse(pendingPaymentMayClearOnAbandonedClose(
            progressed: false,
            profileBusy: false,
            gatewayProfileId: "a",
            pendingProfileId: "a",
            gatewayStartedAt: 10,
            pendingStartedAt: 11
        ))
    }

    func testWipeClearsAutoLoginGreeting() {
        XCTAssertTrue(wipeClearsGreetingFromAutoLogin())
        XCTAssertTrue(wipeClearsConnectTask())
    }

    func testCreditChecksHonorDismissedResultAndPasswordGate() {
        XCTAssertTrue(creditCheckMayRun(pendingToken: nil))
        XCTAssertFalse(creditCheckMayRun(pendingToken: "required"))
        XCTAssertTrue(shouldCheckPendingCreditAfterCabinetLoad(hasToken: true))
    }

    func testProfileMutationRequiresSameGeneration() {
        XCTAssertTrue(profileMutationStillCurrent(captured: 4, current: 4))
        XCTAssertFalse(profileMutationStillCurrent(captured: 4, current: 5))
    }
}

@MainActor
final class Step5SupportHostTests: XCTestCase {
    func testProfileSwitchCreatesNewWebViewAndResetsBackState() {
        let host = SupportWebViewHost()
        let first = host.ensure(profileKey: "p1")
        let switched = host.ensure(profileKey: "p2")
        XCTAssertFalse(switched === first)
        XCTAssertFalse(host.canGoBack)
        XCTAssertEqual(host.loadedProfileKeyForTest(), "p2")
        XCTAssertGreaterThan(host.loadGenerationForTest(), 0)
        let again = host.ensure(profileKey: "p2")
        XCTAssertTrue(again === switched)
    }
}
