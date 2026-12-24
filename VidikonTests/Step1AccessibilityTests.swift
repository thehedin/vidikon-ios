import XCTest
@testable import Vidikon

final class Step1AccessibilityTests: XCTestCase {
    func testBaseUIHiddenWhenLockPaymentOrSceneInactive() {
        XCTAssertFalse(baseUIHiddenFromAccessibility(
            locked: false,
            corrupted: false,
            paymentGatewayOpen: false,
            paymentResultVisible: false,
            sceneActive: true
        ))
        XCTAssertTrue(baseUIHiddenFromAccessibility(
            locked: true,
            corrupted: false,
            paymentGatewayOpen: false,
            paymentResultVisible: false,
            sceneActive: true
        ))
        XCTAssertTrue(baseUIHiddenFromAccessibility(
            locked: false,
            corrupted: true,
            paymentGatewayOpen: false,
            paymentResultVisible: false,
            sceneActive: true
        ))
        XCTAssertTrue(baseUIHiddenFromAccessibility(
            locked: false,
            corrupted: false,
            paymentGatewayOpen: true,
            paymentResultVisible: false,
            sceneActive: true
        ))
        XCTAssertTrue(baseUIHiddenFromAccessibility(
            locked: false,
            corrupted: false,
            paymentGatewayOpen: false,
            paymentResultVisible: true,
            sceneActive: true
        ))
        XCTAssertTrue(baseUIHiddenFromAccessibility(
            locked: false,
            corrupted: false,
            paymentGatewayOpen: false,
            paymentResultVisible: false,
            sceneActive: false
        ))
    }

    func testPaymentOverlaysStayAccessibleUntilCovered() {
        XCTAssertFalse(paymentOverlayHiddenFromAccessibility(
            locked: false,
            corrupted: false,
            sceneActive: true,
            coveredByLaterOverlay: false
        ))
        XCTAssertTrue(paymentOverlayHiddenFromAccessibility(
            locked: true,
            corrupted: false,
            sceneActive: true,
            coveredByLaterOverlay: false
        ))
        XCTAssertTrue(paymentOverlayHiddenFromAccessibility(
            locked: false,
            corrupted: true,
            sceneActive: true,
            coveredByLaterOverlay: false
        ))
        XCTAssertTrue(paymentOverlayHiddenFromAccessibility(
            locked: false,
            corrupted: false,
            sceneActive: false,
            coveredByLaterOverlay: false
        ))
        XCTAssertTrue(paymentOverlayHiddenFromAccessibility(
            locked: false,
            corrupted: false,
            sceneActive: true,
            coveredByLaterOverlay: true
        ))
    }

    func testInactiveSceneHidesRootFromAccessibility() {
        XCTAssertTrue(rootHiddenFromAccessibility(sceneActive: false))
        XCTAssertFalse(rootHiddenFromAccessibility(sceneActive: true))
        // Занавес по-прежнему только при включённой или повреждённой защите.
        XCTAssertTrue(privacyCurtainVisible(sceneActive: false, pinEnabled: true, corrupted: false))
        XCTAssertFalse(privacyCurtainVisible(sceneActive: false, pinEnabled: false, corrupted: false))
    }
}
