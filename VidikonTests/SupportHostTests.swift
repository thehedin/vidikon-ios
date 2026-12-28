import XCTest
@testable import Vidikon

@MainActor
final class SupportHostTests: XCTestCase {
    /// WebView формы поддержки один и тот же при каждом показе вкладки
    /// «Помощь» и при смене абонента (с очисткой и перезагрузкой): состояние
    /// формы не теряется при переключении вкладок.
    func testReusesSameWebViewAcrossTabSwitches() {
        let host = SupportWebViewHost()
        let first = host.ensure(profileKey: "p1")
        let again = host.ensure(profileKey: "p1")
        XCTAssertTrue(first === again)
        let afterSwitch = host.ensure(profileKey: "p2")
        XCTAssertFalse(afterSwitch === first)
        XCTAssertFalse(host.canGoBack)
        XCTAssertEqual(host.loadedProfileKeyForTest(), "p2")
    }

    /// Выход из кабинета освобождает WebView: следующий показ — новая сессия
    /// формы, canGoBack сброшен.
    func testDestroyReleasesWebViewAndBackState() {
        let host = SupportWebViewHost()
        let first = host.ensure(profileKey: "p1")
        host.destroy()
        XCTAssertFalse(host.canGoBack)
        let recreated = host.ensure(profileKey: "p1")
        XCTAssertFalse(recreated === first)
    }
}
