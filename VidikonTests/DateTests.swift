import XCTest
@testable import Vidikon

final class DateTests: XCTestCase {
    func testCountsEndDateFromSelectedStart() {
        XCTAssertEqual(voluntaryEndDate("25.11.2026", durationDays: 7), "02.12.2026")
        XCTAssertEqual(voluntaryEndDate("31.01.2026", durationDays: 7), "07.02.2026")
    }

    func testKeepsCabinetFormatForRequestAndDisplay() {
        XCTAssertEqual(voluntaryEndDate("24.12.2026", durationDays: 7), "31.12.2026")
        XCTAssertEqual(voluntaryEndDate("25.12.2026", durationDays: 7), "01.01.2027")
    }

    func testKeepsEmptyAndUnknownDatesUntouched() {
        XCTAssertEqual(voluntaryEndDate("", durationDays: 7), "")
        XCTAssertEqual(voluntaryEndDate("не дата", durationDays: 7), "")
    }

    func testDurationBounds() {
        XCTAssertFalse(voluntaryDurationAllowed(6))
        XCTAssertTrue(voluntaryDurationAllowed(7))
        XCTAssertTrue(voluntaryDurationAllowed(31))
        XCTAssertFalse(voluntaryDurationAllowed(32))
    }

    func testStartDateBounds() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = calendar.date(from: DateComponents(year: 2026, month: 12, day: 11))!
        XCTAssertFalse(voluntaryStartDateAllowed("11.12.2026", today: today, calendar: calendar))
        XCTAssertTrue(voluntaryStartDateAllowed("12.12.2026", today: today, calendar: calendar))
        XCTAssertTrue(voluntaryStartDateAllowed("21.12.2026", today: today, calendar: calendar))
        XCTAssertFalse(voluntaryStartDateAllowed("22.12.2026", today: today, calendar: calendar))
        XCTAssertFalse(voluntaryStartDateAllowed("не дата", today: today, calendar: calendar))
    }

    func testHistoryPeriodGate() {
        XCTAssertTrue(historyPeriodValid(from: "2026-01-01", to: "2026-03-01"))
        XCTAssertTrue(historyPeriodValid(from: "2026-01-01", to: "2026-01-01"))
        XCTAssertFalse(historyPeriodValid(from: "2026-03-01", to: "2026-01-01"))
        XCTAssertFalse(historyPeriodValid(from: "2026-13-01", to: "2026-12-01"))
        XCTAssertFalse(historyPeriodValid(from: "2026-02-30", to: "2026-12-01"))
        XCTAssertFalse(historyPeriodValid(from: "01.01.2026", to: "2026-12-01"))
        XCTAssertFalse(historyPeriodValid(from: "", to: ""))
    }

    func testStartDateRangeMatchesCabinetBounds() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = calendar.date(from: DateComponents(year: 2026, month: 12, day: 11))!
        let range = voluntaryStartDateRange(today: today, calendar: calendar)
        let millis: (String) -> Date = { raw in
            Date(timeIntervalSince1970: TimeInterval(voluntaryStartDateMillis(raw)!) / 1000)
        }
        // «С завтрашнего дня по сегодня+10» — те же границы, что у allowed().
        XCTAssertEqual(range.lowerBound, millis("12.12.2026"))
        XCTAssertEqual(range.upperBound, millis("21.12.2026"))
        XCTAssertFalse(range.contains(millis("11.12.2026")))
        XCTAssertFalse(range.contains(millis("22.12.2026")))
    }

    func testPluralDays() {
        XCTAssertEqual(pluralDays(1), "день")
        XCTAssertEqual(pluralDays(2), "дня")
        XCTAssertEqual(pluralDays(5), "дней")
        XCTAssertEqual(pluralDays(11), "дней")
        XCTAssertEqual(pluralDays(21), "день")
        XCTAssertEqual(pluralDays(22), "дня")
    }

    func testDaysUntilNextCharge() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let december = calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 15))!
        XCTAssertEqual(daysUntilNextCharge(now: december, calendar: calendar), 21)
        let lastDay = calendar.date(from: DateComponents(year: 2026, month: 1, day: 31))!
        XCTAssertEqual(daysUntilNextCharge(now: lastDay, calendar: calendar), 1)
    }

    func testCabinetDatesUseMoscowWithoutDeviceFallback() {
        XCTAssertEqual(moscowTimeZone().identifier, "Europe/Moscow")
        XCTAssertEqual(moscowCabinetCalendar().timeZone.identifier, "Europe/Moscow")
        XCTAssertEqual(cabinetCivilCalendar().timeZone.identifier, "Europe/Moscow")
        XCTAssertEqual(CabinetUIState.cabinetCalendar().timeZone.identifier, "Europe/Moscow")

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        // 31 декабря 22:30 UTC — в Москве уже 1 января, до февральского списания 31 день.
        let nye = utc.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 22, minute: 30))!
        XCTAssertEqual(daysUntilNextCharge(now: nye), 31)
        XCTAssertEqual(CabinetUIState.defaultPeriod(now: nye).1, "2027-01-01")
        XCTAssertEqual(isoDayString(nye), "2027-01-01")
        XCTAssertEqual(cabinetDayString(nye), "01.01.2027")
    }

    func testParsesRussianMonthNames() {
        XCTAssertEqual(parseCabinetDate("28 сентября 2026"), CabinetDate(day: 28, month: 9, year: 2026))
        XCTAssertEqual(parseCabinetDate("1 января 2026"), CabinetDate(day: 1, month: 1, year: 2026))
        XCTAssertEqual(parseCabinetDate("31 декабря 2025"), CabinetDate(day: 31, month: 12, year: 2025))
    }

    func testParsesNumericDates() {
        XCTAssertEqual(parseCabinetDate("28.09.2026"), CabinetDate(day: 28, month: 9, year: 2026))
        XCTAssertEqual(parseCabinetDate("28/09/2026"), CabinetDate(day: 28, month: 9, year: 2026))
        XCTAssertEqual(parseCabinetDate("2026-09-28"), CabinetDate(day: 28, month: 9, year: 2026))
        XCTAssertEqual(parseCabinetDate("28.09.26"), CabinetDate(day: 28, month: 9, year: 2026))
    }

    func testIgnoresUnknownDateFormats() {
        XCTAssertNil(parseCabinetDate(nil))
        XCTAssertNil(parseCabinetDate("вчера"))
        XCTAssertNil(parseCabinetDate("28 мартобря 2026"))
    }
}
