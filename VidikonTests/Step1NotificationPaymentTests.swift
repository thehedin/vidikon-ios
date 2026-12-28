import XCTest
@testable import Vidikon

final class Step1NotificationPaymentTests: XCTestCase {
    func testSessionBusyIncludesTariffMarketAndPaymentWindow() {
        var state = CabinetUIState()
        XCTAssertFalse(state.sessionBusy)

        state.tariffListBusy = true
        XCTAssertTrue(state.sessionBusy)
        state.tariffListBusy = false

        state.tariffChangeBusy = true
        XCTAssertTrue(state.sessionBusy)
        state.tariffChangeBusy = false

        state.marketAlbumsBusy = true
        XCTAssertTrue(state.sessionBusy)
        state.marketAlbumsBusy = false

        state.marketProductsBusy = true
        XCTAssertTrue(state.sessionBusy)
        state.marketProductsBusy = false

        state.paymentGatewayUrl = "https://pay.example/gateway"
        XCTAssertTrue(state.sessionBusy)
    }

    func testDeepLinkIsNotReadyWhilePaymentWindowIsOpen() {
        XCTAssertFalse(notificationDeepLinkIsReady(
            locked: false,
            pendingToken: nil,
            profilesLoaded: true,
            sessionBusy: false,
            autoLoggingIn: false,
            paymentGatewayOpen: true
        ))
        XCTAssertFalse(notificationDeepLinkMayApply(
            ready: true,
            locked: false,
            paymentGatewayOpen: true
        ))
        XCTAssertFalse(notificationTabMayApply(paymentGatewayOpen: true))
        XCTAssertTrue(notificationDeepLinkIsReady(
            locked: false,
            pendingToken: nil,
            profilesLoaded: true,
            sessionBusy: false,
            autoLoggingIn: false,
            paymentGatewayOpen: false
        ))
        XCTAssertTrue(notificationDeepLinkMayApply(
            ready: true,
            locked: false,
            paymentGatewayOpen: false
        ))
        XCTAssertTrue(notificationTabMayApply(paymentGatewayOpen: false))
    }

    func testProfileSwitchAndStartStayClosedWhilePaymentWindowIsOpen() {
        XCTAssertFalse(profileSwitchMayStartNow(paymentGatewayOpen: true))
        XCTAssertFalse(startProfileMayRun(paymentGatewayOpen: true))
        XCTAssertTrue(profileSwitchMayStartNow(paymentGatewayOpen: false))
        XCTAssertTrue(startProfileMayRun(paymentGatewayOpen: false))
    }
}
