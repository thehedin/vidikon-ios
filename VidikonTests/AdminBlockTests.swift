import XCTest
@testable import Vidikon

final class AdminBlockTests: XCTestCase {
    private let disabled = ServiceAccount(rent: "720,00", status: "Отключено")
    private let disabledFeminine = ServiceAccount(rent: "720,00", status: "Отключена")
    private let disabledLower = ServiceAccount(rent: "720,00", status: "отключено")
    private let administrative = ServiceAccount(rent: "720,00", status: "Административная блокировка")
    private let blocked = ServiceAccount(rent: "720,00", status: "Заблокирована из-за баланса")
    private let active = ServiceAccount(rent: "720,00", status: "Активна")
    private let voluntary = ServiceAccount(rent: "720,00", status: "Добровольная блокировка")

    func testCabinetDisabledStatusIsAdminBlockNotBalanceBlock() {
        XCTAssertTrue(isAdministrativeBlockLine("Отключено"))
        XCTAssertTrue(isAdministrativeBlockLine("отключено"))
        XCTAssertTrue(isAdministrativeBlockLine("Отключена"))
        XCTAssertFalse(isBalanceBlockedLine("Отключено"))
        XCTAssertFalse(isBalanceBlockedLine("отключено"))
        XCTAssertFalse(isBalanceBlockedLine("Отключена"))
        XCTAssertTrue(accountsAdministrativelyDisabled([disabled]))
        XCTAssertTrue(accountsAdministrativelyDisabled([disabledFeminine]))
        XCTAssertTrue(accountsAdministrativelyDisabled([disabledLower]))
        XCTAssertFalse(accountsBalanceBlocked([disabled]))
        XCTAssertTrue(adminBlockHomeVisible(accounts: [disabled]))
        XCTAssertFalse(adminBlockHomeVisible(accounts: [disabled], snapshot: true))
    }

    func testBalanceBlockStaysDistinctFromAdminDisable() {
        XCTAssertTrue(isBalanceBlockedLine(blocked.status))
        XCTAssertFalse(isAdministrativeBlockLine(blocked.status))
        XCTAssertTrue(accountsBalanceBlocked([blocked]))
        XCTAssertFalse(accountsAdministrativelyDisabled([blocked]))
        XCTAssertFalse(adminBlockHomeVisible(accounts: [blocked]))
        XCTAssertTrue(availableInternetButtonVisible(accounts: [blocked]))
        XCTAssertFalse(availableInternetButtonVisible(accounts: [disabled]))
    }

    func testActiveAndVoluntaryAreNeitherBlock() {
        XCTAssertFalse(isAdministrativeBlockLine(active.status))
        XCTAssertFalse(isAdministrativeBlockLine(voluntary.status))
        XCTAssertFalse(accountsAdministrativelyDisabled([active]))
        XCTAssertFalse(accountsAdministrativelyDisabled([voluntary]))
        XCTAssertFalse(adminBlockHomeVisible(accounts: [active]))
        XCTAssertTrue(isAdministrativeBlockLine(administrative.status))
    }

    func testVgroupsDisabledStatusIsParsedAsAdminBlock() throws {
        let payload = """
        {"body":[{"login":"demo","tarifdescr":"T","rent":"720,00 руб.","state":{"state":"Отключена","blocked":10},"address":"x"}]}
        """
        let rows = try parseVgroups(payload)
        XCTAssertEqual(rows.first?.status, "Отключена")
        XCTAssertTrue(accountsAdministrativelyDisabled(rows))
        XCTAssertFalse(accountsBalanceBlocked(rows))
        XCTAssertFalse(availableInternetButtonVisible(accounts: rows))
    }

    func testAdminHomeCopyAndPhone() {
        XCTAssertEqual(adminBlockHomeNotice, "Учётная запись заблокирована")
        XCTAssertEqual(adminBlockResumePrefix, "Для возобновления услуг")
        XCTAssertEqual(adminBlockCallWord, "звоните")
        XCTAssertEqual(adminBlockResumeHint, "Для возобновления услуг звоните")
        XCTAssertEqual(adminBlockPhoneNumber, "+74912709709")
        XCTAssertEqual(adminBlockPhoneURL, "tel:+74912709709")
        XCTAssertFalse(adminBlockHomeNotice.contains("\n"))
        XCTAssertFalse(adminBlockResumeHint.contains("\n"))
        XCTAssertFalse(adminBlockHomeNotice.contains("администратором"))
        XCTAssertNotEqual(adminBlockHomeNotice, balanceBlockHomeNotice(amount: 335))
    }

    func testChargeForecastHiddenForAdminDisableAndBalanceBlock() {
        XCTAssertFalse(homeChargeForecastVisible(balanceBlocked: false, adminDisabled: true, showForecast: true))
        XCTAssertFalse(homeChargeForecastVisible(balanceBlocked: true, adminDisabled: false, showForecast: true))
        XCTAssertTrue(homeChargeForecastVisible(balanceBlocked: false, adminDisabled: false, showForecast: true))
        XCTAssertFalse(homeChargeForecastVisible(balanceBlocked: false, adminDisabled: false, showForecast: false))
    }
}
