import XCTest
@testable import Vidikon

final class BalanceBlockTests: XCTestCase {
    func testParsesLiveCabinetBalanceBlockLine() {
        let parsed = parseBalanceBlock("Заблокирована из-за баланса")
        XCTAssertTrue(parsed.blocked)
        XCTAssertNil(parsed.statedAmount)
    }

    func testParsesBalanceBlockLineInsideAccountHTML() {
        let html = """
        <html><body>
        <table><tr><td class="state">Заблокирована из-за баланса</td></tr></table>
        </body></html>
        """
        let parsed = parseBalanceBlock(html)
        XCTAssertTrue(parsed.blocked)
        XCTAssertNil(parsed.statedAmount)
    }

    func testParsesStatedResumeAmountFromBlockLine() {
        let line = "Блокировка по балансу, необходимо пополнить счет на 335 рублей для возобновления услуг"
        let parsed = parseBalanceBlock(line)
        XCTAssertTrue(parsed.blocked)
        XCTAssertEqual(parsed.statedAmount!, 335, accuracy: 0.001)
    }

    func testParsesStatedAmountWithKopecks() {
        let line = "Заблокирована из-за баланса. Необходимо пополнить счет на 335,50 руб."
        XCTAssertEqual(parseBalanceBlockAmount(from: line)!, 335.50, accuracy: 0.001)
    }

    func testActiveStatusIsNotBalanceBlock() {
        XCTAssertFalse(parseBalanceBlock("Активна").blocked)
        XCTAssertNil(parseBalanceBlockAmount(from: "Активна"))
    }

    func testVoluntaryBlockIsNotBalanceBlock() {
        XCTAssertFalse(parseBalanceBlock("Добровольная блокировка").blocked)
        XCTAssertFalse(isBalanceBlockedLine("Запланированные блокировки"))
    }

    func testVgroupsNestedStateIsBalanceBlocked() throws {
        let payload = """
        {"body":[{"login":"demo","tarifdescr":"T","rent":"720,00 руб.","state":{"state":"Заблокирована из-за баланса","blocked":4},"address":"x"}]}
        """
        let rows = try parseVgroups(payload)
        XCTAssertEqual(rows.first?.status, "Заблокирована из-за баланса")
        XCTAssertTrue(accountsBalanceBlocked(rows))
        XCTAssertNil(parseBalanceBlockAmount(from: rows.first?.status))
    }

    func testResumeAmountIsShortfallNotRentAndNotBalance() throws {
        let payload = """
        {"body":[{"login":"demo","rent":"720,00 руб.","state":{"state":"Заблокирована из-за баланса","blocked":4}}]}
        """
        let rows = try parseVgroups(payload)
        let amount = resolvedBalanceBlockAmount(
            line: rows.first?.status,
            balance: "385,00",
            accounts: rows
        )
        XCTAssertEqual(amount!, 335, accuracy: 0.001)
        XCTAssertNotEqual(amount!, 720, accuracy: 0.001)
        XCTAssertNotEqual(amount!, 385, accuracy: 0.001)
    }

    func testStatedLineAmountWinsOverShortfall() {
        let accounts = [
            ServiceAccount(rent: "720,00", status: "Заблокирована из-за баланса"),
        ]
        let amount = resolvedBalanceBlockAmount(
            line: "Блокировка по балансу, необходимо пополнить счет на 100 рублей для возобновления услуг",
            balance: "385,00",
            accounts: accounts
        )
        XCTAssertEqual(amount!, 100, accuracy: 0.001)
    }

    func testHomeNoticeUsesExactWording() {
        XCTAssertEqual(
            balanceBlockHomeNotice(amount: 335),
            "Блокировка по балансу, необходимо пополнить счет на 335 рублей для возобновления услуг"
        )
    }

    func testUnblockedAccountHasNoResumeAmount() {
        let accounts = [ServiceAccount(rent: "720,00", status: "Активна")]
        XCTAssertFalse(accountsBalanceBlocked(accounts))
        XCTAssertNil(resolvedBalanceBlockAmount(line: "Активна", balance: "385,00", accounts: accounts))
    }
}
