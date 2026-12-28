import XCTest
@testable import Vidikon

final class Wave5D3FixesTests: XCTestCase {
    func testSensitiveWorkDoesNotStartDuringProfileSwitchOrLogin() {
        XCTAssertTrue(sensitiveSessionWorkMayStart(profileBusy: false, loading: false))
        XCTAssertFalse(sensitiveSessionWorkMayStart(profileBusy: true, loading: false))
        XCTAssertFalse(sensitiveSessionWorkMayStart(profileBusy: false, loading: true))
        XCTAssertFalse(sensitiveSessionWorkMayStart(profileBusy: true, loading: true))
    }

    func testPublishRequiresSameGenerationAndEpoch() {
        XCTAssertTrue(sessionWorkMayPublish(
            capturedGeneration: 4,
            currentGeneration: 4,
            capturedEpoch: 2,
            currentEpoch: 2,
            cancelled: false
        ))
        XCTAssertFalse(sessionWorkMayPublish(
            capturedGeneration: 4,
            currentGeneration: 5,
            capturedEpoch: 2,
            currentEpoch: 2,
            cancelled: false
        ))
        XCTAssertFalse(sessionWorkMayPublish(
            capturedGeneration: 4,
            currentGeneration: 4,
            capturedEpoch: 2,
            currentEpoch: 3,
            cancelled: false
        ))
        XCTAssertFalse(sessionWorkMayPublish(
            capturedGeneration: 4,
            currentGeneration: 4,
            capturedEpoch: 2,
            currentEpoch: 2,
            cancelled: true
        ))
    }

    func testProfileSwitchWaitsWhilePaymentGatewayIsOpen() {
        XCTAssertTrue(profileSwitchMayStartNow(paymentGatewayOpen: false))
        XCTAssertFalse(profileSwitchMayStartNow(paymentGatewayOpen: true))
    }

    func testAppResumeDoesNotCheckCreditDuringProfileSwitch() {
        XCTAssertTrue(appResumeMayCheckCredit(
            profileBusy: false,
            notificationOpenPending: false,
            paymentGatewayOpen: false
        ))
        XCTAssertFalse(appResumeMayCheckCredit(
            profileBusy: true,
            notificationOpenPending: false,
            paymentGatewayOpen: false
        ))
        XCTAssertFalse(appResumeMayCheckCredit(
            profileBusy: false,
            notificationOpenPending: true,
            paymentGatewayOpen: false
        ))
        XCTAssertFalse(appResumeMayCheckCredit(
            profileBusy: false,
            notificationOpenPending: false,
            paymentGatewayOpen: true
        ))
    }

    func testStartupDoesNotWriteKeychainAfterGenerationChangeOrWipe() {
        XCTAssertTrue(startupMayWriteKeychain(
            capturedGeneration: 0,
            currentGeneration: 0,
            wipePending: false
        ))
        XCTAssertFalse(startupMayWriteKeychain(
            capturedGeneration: 0,
            currentGeneration: 1,
            wipePending: false
        ))
        XCTAssertFalse(startupMayWriteKeychain(
            capturedGeneration: 0,
            currentGeneration: 0,
            wipePending: true
        ))
        let epoch = StartupEpoch()
        XCTAssertEqual(epoch.get(), 0)
        epoch.set(3)
        XCTAssertEqual(epoch.get(), 3)
        XCTAssertFalse(startupMayWriteKeychain(
            capturedGeneration: 0,
            currentGeneration: epoch.get(),
            wipePending: false
        ))
    }
}
