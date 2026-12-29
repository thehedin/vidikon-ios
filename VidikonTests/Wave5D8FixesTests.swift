import XCTest
@testable import Vidikon

final class Wave5D8FixesTests: XCTestCase {
    func testTimedOutDeepLinkIsNotReadyAndDoesNotApplyUnderLock() {
        // Замок ещё закрыт: даже после долгого ожидания deep-link не готов.
        XCTAssertFalse(notificationDeepLinkIsReady(
            locked: true,
            pendingToken: nil,
            profilesLoaded: true,
            sessionBusy: false,
            autoLoggingIn: false
        ))
        XCTAssertFalse(notificationDeepLinkMayApply(ready: false, locked: true))
        XCTAssertFalse(notificationDeepLinkMayApply(ready: true, locked: true))

        // Сессия занята или идёт автовход — тоже не готово.
        XCTAssertFalse(notificationDeepLinkIsReady(
            locked: false,
            pendingToken: nil,
            profilesLoaded: true,
            sessionBusy: true,
            autoLoggingIn: false
        ))
        XCTAssertFalse(notificationDeepLinkIsReady(
            locked: false,
            pendingToken: nil,
            profilesLoaded: true,
            sessionBusy: false,
            autoLoggingIn: true
        ))
        XCTAssertFalse(notificationDeepLinkMayApply(ready: false, locked: false))

        XCTAssertTrue(notificationDeepLinkIsReady(
            locked: false,
            pendingToken: nil,
            profilesLoaded: true,
            sessionBusy: false,
            autoLoggingIn: false
        ))
        XCTAssertTrue(notificationDeepLinkMayApply(ready: true, locked: false))
    }

    func testAbandonedPaymentCloseDoesNotClearSomeoneElsesLiveRequest() {
        // Своя заявка без прогресса — можно снять.
        XCTAssertTrue(pendingPaymentMayClearOnAbandonedClose(
            progressed: false,
            profileBusy: false,
            gatewayProfileId: "profile-a",
            pendingProfileId: "profile-a"
        ))
        // Чужая живая заявка текущего абонента не гасится.
        XCTAssertFalse(pendingPaymentMayClearOnAbandonedClose(
            progressed: false,
            profileBusy: false,
            gatewayProfileId: "profile-a",
            pendingProfileId: "profile-b"
        ))
        XCTAssertFalse(pendingPaymentMayClearOnAbandonedClose(
            progressed: false,
            profileBusy: false,
            gatewayProfileId: nil,
            pendingProfileId: "profile-b"
        ))
        // Прогресс или смена абонента — заявку не трогаем этим путём.
        XCTAssertFalse(pendingPaymentMayClearOnAbandonedClose(
            progressed: true,
            profileBusy: false,
            gatewayProfileId: "profile-a",
            pendingProfileId: "profile-a"
        ))
        XCTAssertFalse(pendingPaymentMayClearOnAbandonedClose(
            progressed: false,
            profileBusy: true,
            gatewayProfileId: "profile-a",
            pendingProfileId: "profile-a"
        ))
    }

    /// Пока открыт шлюз оплаты, deep-link не меняет вкладку, абонента
    /// и не съедает заявку; автовозврат в приложение не проверяет зачисление.
    func testDeepLinkWaitsWhilePaymentGatewayOpen() {
        XCTAssertFalse(notificationDeepLinkIsReady(
            locked: false,
            pendingToken: nil,
            profilesLoaded: true,
            sessionBusy: false,
            autoLoggingIn: false,
            paymentGatewayOpen: true
        ))
        XCTAssertFalse(notificationDeepLinkMayApply(ready: true, locked: false, paymentGatewayOpen: true))
        XCTAssertFalse(notificationTabMayApply(paymentGatewayOpen: true))
        XCTAssertFalse(profileSwitchMayStartNow(paymentGatewayOpen: true))
        XCTAssertFalse(startProfileMayRun(paymentGatewayOpen: true))
        XCTAssertFalse(appResumeMayCheckCredit(
            profileBusy: false, notificationOpenPending: false, paymentGatewayOpen: true
        ))
        XCTAssertTrue(notificationTabMayApply(paymentGatewayOpen: false))
        XCTAssertTrue(appResumeMayCheckCredit(
            profileBusy: false, notificationOpenPending: false, paymentGatewayOpen: false
        ))
    }

    func testWipeCancelsConnectTask() {
        XCTAssertTrue(wipeClearsConnectTask())
        XCTAssertTrue(connectWorkStillCurrent(captured: 4, current: 4))
        // После wipe поколение сдвигается, запоздалый ответ формы не публикуется.
        XCTAssertFalse(connectWorkStillCurrent(captured: 4, current: 5))
    }
}
