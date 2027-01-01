import XCTest
@testable import Vidikon

final class BalanceBlockNoticeTests: XCTestCase {
    private let blocked = ServiceAccount(rent: "720,00", status: "Заблокирована из-за баланса")
    private let active = ServiceAccount(rent: "720,00", status: "Активна")
    private let administrative = ServiceAccount(rent: "720,00", status: "Административная блокировка")
    private let voluntary = ServiceAccount(rent: "720,00", status: "Добровольная блокировка")

    func testFirstOfMonthBalanceBlockSendsOneNotice() {
        let decision = balanceBlockNoticeDecision(
            day: 1,
            month: 1,
            year: 2027,
            balance: "385,00",
            accounts: [blocked],
            notifiedCycle: nil
        )
        XCTAssertTrue(decision.notify)
        XCTAssertEqual(decision.amount!, 335, accuracy: 0.001)
        XCTAssertEqual(
            decision.text,
            "Услуги заблокированы необходимо пополнить счёт на 335 рублей"
        )
        XCTAssertEqual(decision.cycle, "2027-01")
    }

    func testOtherDaysSendNothing() {
        for day in [2, 10, 20, 31] {
            let decision = balanceBlockNoticeDecision(
                day: day,
                month: 1,
                year: 2027,
                balance: "385,00",
                accounts: [blocked],
                notifiedCycle: nil
            )
            XCTAssertFalse(decision.notify, "day \(day)")
            XCTAssertNil(decision.amount)
            XCTAssertNil(decision.text)
        }
    }

    func testAdministrativeBlockSendsNothing() {
        XCTAssertTrue(isAdministrativeBlockLine(administrative.status))
        XCTAssertFalse(isBalanceBlockedLine(administrative.status))
        let decision = balanceBlockNoticeDecision(
            day: 1,
            month: 1,
            year: 2027,
            balance: "385,00",
            accounts: [administrative],
            notifiedCycle: nil
        )
        XCTAssertFalse(decision.notify)
        XCTAssertNil(decision.text)
    }

    func testVoluntaryBlockSendsNothing() {
        XCTAssertTrue(isVoluntaryBlockLine(voluntary.status))
        XCTAssertFalse(isBalanceBlockedLine(voluntary.status))
        let decision = balanceBlockNoticeDecision(
            day: 1,
            month: 1,
            year: 2027,
            balance: "385,00",
            accounts: [voluntary],
            notifiedCycle: nil
        )
        XCTAssertFalse(decision.notify)
        XCTAssertNil(decision.text)
    }

    func testNoBalanceBlockSendsNothing() {
        let decision = balanceBlockNoticeDecision(
            day: 1,
            month: 1,
            year: 2027,
            balance: "800,00",
            accounts: [active],
            notifiedCycle: nil
        )
        XCTAssertFalse(decision.notify)
        XCTAssertNil(decision.text)
    }

    func testAlreadyNotifiedThisMonthSendsNothing() {
        let first = balanceBlockNoticeDecision(
            day: 1,
            month: 1,
            year: 2027,
            balance: "385,00",
            accounts: [blocked],
            notifiedCycle: nil
        )
        XCTAssertTrue(first.notify)
        let again = balanceBlockNoticeDecision(
            day: 1,
            month: 1,
            year: 2027,
            balance: "385,00",
            accounts: [blocked],
            notifiedCycle: first.cycle
        )
        XCTAssertFalse(again.notify)
        XCTAssertNil(again.text)
    }

    func testAmountIsThisAccountShortfallNotHardcoded() {
        let first = balanceBlockNoticeDecision(
            day: 1,
            month: 1,
            year: 2027,
            balance: "385,00",
            accounts: [blocked],
            notifiedCycle: nil
        )
        let other = balanceBlockNoticeDecision(
            day: 1,
            month: 1,
            year: 2027,
            balance: "100,00",
            accounts: [ServiceAccount(rent: "500,00", status: "Заблокирована из-за баланса")],
            notifiedCycle: nil
        )
        XCTAssertEqual(first.amount!, 335, accuracy: 0.001)
        XCTAssertEqual(other.amount!, 400, accuracy: 0.001)
        XCTAssertEqual(
            other.text,
            "Услуги заблокированы необходимо пополнить счёт на 400 рублей"
        )
        XCTAssertNotEqual(first.amount!, other.amount!)
        XCTAssertEqual(
            first.amount!,
            resolvedBalanceBlockAmount(line: nil, balance: "385,00", accounts: [blocked])!,
            accuracy: 0.001
        )
    }

    func testStatedCabinetAmountWinsForThisAccount() {
        let account = ServiceAccount(
            rent: "720,00",
            status: "Блокировка по балансу, необходимо пополнить счет на 210 рублей для возобновления услуг"
        )
        let decision = balanceBlockNoticeDecision(
            day: 1,
            month: 1,
            year: 2027,
            balance: "385,00",
            accounts: [account],
            notifiedCycle: nil
        )
        XCTAssertTrue(decision.notify)
        XCTAssertEqual(decision.amount!, 210, accuracy: 0.001)
        XCTAssertEqual(
            decision.text,
            "Услуги заблокированы необходимо пополнить счёт на 210 рублей"
        )
    }

    func testTapOpensHomeTopUpWithRequiredAmount() {
        let tap = balanceBlockNoticeTap(amount: 335)
        XCTAssertEqual(tap.tab, .balance)
        XCTAssertTrue(tap.openTopUpForm)
        XCTAssertEqual(tap.suggestedAmount, "335")
        let other = balanceBlockNoticeTap(amount: 400)
        XCTAssertEqual(other.suggestedAmount, "400")
        XCTAssertEqual(balanceBlockNoticeTap(amount: 210.5).suggestedAmount, "210.50")
    }

    func testSyncChecksBalanceBlockOnlyOnTheFirst() {
        var calendar = moscowCabinetCalendar()
        let first = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 9))!
        let later = calendar.date(from: DateComponents(year: 2027, month: 1, day: 2, hour: 9))!
        let onFirst = syncDecision(
            now: first,
            preferences: NotificationPreferences(),
            notificationsEnabled: true,
            hasSubscriber: true,
            lastNewsCheckAt: 0,
            lastPaymentCheckAt: 0,
            lastBalanceCheckAt: 0,
            balanceNotifiedCycle: nil,
            lastBalanceBlockCheckAt: 0,
            balanceBlockNotifiedCycle: nil,
            calendar: calendar
        )
        XCTAssertTrue(onFirst.checkBalanceBlock)
        XCTAssertFalse(onFirst.checkBalance)
        let onSecond = syncDecision(
            now: later,
            preferences: NotificationPreferences(),
            notificationsEnabled: true,
            hasSubscriber: true,
            lastNewsCheckAt: 0,
            lastPaymentCheckAt: 0,
            lastBalanceCheckAt: 0,
            balanceNotifiedCycle: nil,
            lastBalanceBlockCheckAt: 0,
            balanceBlockNotifiedCycle: nil,
            calendar: calendar
        )
        XCTAssertFalse(onSecond.checkBalanceBlock)
        let already = syncDecision(
            now: first,
            preferences: NotificationPreferences(),
            notificationsEnabled: true,
            hasSubscriber: true,
            lastNewsCheckAt: 0,
            lastPaymentCheckAt: 0,
            lastBalanceCheckAt: 0,
            balanceNotifiedCycle: nil,
            lastBalanceBlockCheckAt: 0,
            balanceBlockNotifiedCycle: "2027-01",
            calendar: calendar
        )
        XCTAssertFalse(already.checkBalanceBlock)
    }

    func testHomeNoticeWordingIsUnchanged() {
        XCTAssertEqual(
            balanceBlockHomeNotice(amount: 335),
            "Блокировка по балансу, необходимо пополнить счет на 335 рублей для возобновления услуг"
        )
    }
}
