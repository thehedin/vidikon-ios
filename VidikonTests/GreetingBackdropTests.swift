import XCTest
@testable import Vidikon

final class GreetingBackdropTests: XCTestCase {
    func testManualLoginKeepsLoginUnderGreetingUntilExit() {
        XCTAssertEqual(greetingBackdrop(fromAutoLogin: false, exiting: false), .login)
    }

    func testAutoLoginKeepsSplashUnderGreetingUntilExit() {
        XCTAssertEqual(greetingBackdrop(fromAutoLogin: true, exiting: false), .splash)
    }

    func testGreetingExitShowsHomeInsteadOfLogin() {
        XCTAssertEqual(greetingBackdrop(fromAutoLogin: false, exiting: true), .home)
        XCTAssertEqual(greetingBackdrop(fromAutoLogin: true, exiting: true), .home)
    }
}
