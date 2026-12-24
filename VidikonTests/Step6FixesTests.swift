import XCTest
@testable import Vidikon

final class Step6FixesTests: XCTestCase {
    func testDecodeBodyPrefersBOMOverHeaderCharset() {
        var bom = Data([0xEF, 0xBB, 0xBF])
        bom.append(Data("привет".utf8))
        let declared1251 = HTTPURLResponse(
            url: URL(string: "https://cabinet.vidikon.tv/")!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/html; charset=windows-1251"]
        )!
        XCTAssertEqual(decodeBody(bom, response: declared1251), "привет")
    }

    func testFormEscapeEncodesNonASCII() {
        XCTAssertEqual(formEscape("Ab-9._*"), "Ab-9._*")
        XCTAssertEqual(formEscape("a b"), "a+b")
        let escaped = formEscape("пароль")
        XCTAssertFalse(escaped.contains("п"))
        XCTAssertTrue(escaped.contains("%"))
        XCTAssertEqual(formEscape("пароль"), "пароль".addingPercentEncoding(
            withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._*")
        ))
    }

    func testCookiesAcceptedOnlyForCabinetAndProvider() {
        XCTAssertTrue(cookieDomainAllowed("cabinet.vidikon.tv"))
        XCTAssertTrue(cookieDomainAllowed("vidikon.tv"))
        XCTAssertTrue(cookieDomainAllowed(".vidikon.tv"))
        XCTAssertFalse(cookieDomainAllowed("vk.ru"))
        XCTAssertFalse(cookieDomainAllowed("paymaster.ru"))
        XCTAssertFalse(cookieDomainAllowed("evil.example"))

        let cabinet = URL(string: "https://cabinet.vidikon.tv/")!
        let allowed = cookiesFrom(
            response: cookieResponse(url: cabinet, setCookie: "sid=ok; Domain=vidikon.tv; Path=/"),
            url: cabinet
        )
        XCTAssertEqual(allowed.map(\.name), ["sid"])
        let foreign = URL(string: "https://evil.example/")!
        let rejected = cookiesFrom(
            response: cookieResponse(url: foreign, setCookie: "sid=no; Path=/"),
            url: foreign
        )
        XCTAssertTrue(rejected.isEmpty)
    }

    func testExpiresAttributeStartsOnlyAfterSemicolon() {
        let glued = "sid=expires=keep, other=2; Path=/"
        let parts = splitSetCookieHeader(glued)
        XCTAssertEqual(parts.count, 2)
        XCTAssertTrue(parts[0].contains("expires=keep"))
        XCTAssertTrue(parts[1].hasPrefix("other=2"))

        let dated = "sid=1; Expires=Wed, 21 Oct 2015 07:28:00 GMT, other=2"
        let datedParts = splitSetCookieHeader(dated)
        XCTAssertEqual(datedParts.count, 2)
        XCTAssertTrue(datedParts[0].contains("21 Oct 2015"))
        XCTAssertTrue(datedParts[1].hasPrefix("other=2"))
    }

    func testMarketRequiresHTTPSPort443AndPaginatesByCount() {
        XCTAssertTrue(isSecureHTTPSURL(URL(string: "https://vk.ru/market-39755887")))
        XCTAssertTrue(isSecureHTTPSURL(URL(string: "https://web.api.vk.ru:443/method/market.get")))
        XCTAssertFalse(isSecureHTTPSURL(URL(string: "http://vk.ru/market-39755887")))
        XCTAssertFalse(isSecureHTTPSURL(URL(string: "https://vk.ru:8443/market-39755887")))
        XCTAssertTrue(ConnectClient.isProviderURL(URL(string: "https://vidikon.tv:443/")))
        XCTAssertFalse(ConnectClient.isProviderURL(URL(string: "https://vidikon.tv:8443/")))

        let client = MarketClient()
        let body = #"{"response":{"count":150,"items":[{"id":1},{"id":2}]}}"#
        XCTAssertEqual(client.rawItemCount(body), 2)
        XCTAssertEqual(client.rawResponseCount(body), 150)
        XCTAssertTrue(marketPageHasMore(rawCount: 100, totalCount: 150, offset: 0, pageSize: 100))
        XCTAssertFalse(marketPageHasMore(rawCount: 50, totalCount: 150, offset: 100, pageSize: 100))
        XCTAssertFalse(marketPageHasMore(rawCount: 100, totalCount: 100, offset: 0, pageSize: 100))
        XCTAssertTrue(marketPageHasMore(rawCount: 100, pageSize: 100))
    }

    func testExactAmountRanksBeforeDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
        let started = calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 10))!
        let startedAt = Int64(started.timeIntervalSince1970 * 1000)
        let payments = [
            Payment(date: "15 декабря 2026", amount: "100,00", paymentId: "21"),
            Payment(date: "16 декабря 2026", amount: "250,00", paymentId: "22"),
        ]
        XCTAssertEqual(
            matchPendingPayment(payments: payments, seenKeys: [], startedAt: startedAt, expectedSum: "250,00")?.paymentId,
            "22"
        )
    }

    func testMoscowCalendarForBalanceMonth() {
        let calendar = moscowCabinetCalendar()
        XCTAssertEqual(calendar.identifier, .gregorian)
        XCTAssertEqual(calendar.timeZone.identifier, "Europe/Moscow")
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        // 31 декабря 22:30 UTC — в Москве уже 1 января.
        let nye = utc.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 22, minute: 30))!
        let parts = calendar.dateComponents([.year, .month, .day], from: nye)
        XCTAssertEqual(parts.year, 2027)
        XCTAssertEqual(parts.month, 1)
        XCTAssertEqual(parts.day, 1)
    }

    func testStandardFallbackClearsOnlyOwnKeys() {
        let defaults = UserDefaults.standard
        let foreign = "vidikon.step6.foreign.keep"
        defaults.set("keep-me", forKey: foreign)
        defaults.set(true, forKey: NotificationKeys.prefMaster)
        defaults.set(["id:1"], forKey: "seen_payments@step6")
        let store = NotificationStateStore(defaults: defaults)
        XCTAssertTrue(store.clear())
        XCTAssertEqual(defaults.string(forKey: foreign), "keep-me")
        XCTAssertNil(defaults.object(forKey: NotificationKeys.prefMaster))
        XCTAssertNil(defaults.object(forKey: "seen_payments@step6"))
        defaults.removeObject(forKey: foreign)
    }

    func testCabinetDayDoesNotShiftThroughUTC() {
        let pacific = cabinetCivilCalendar(TimeZone(identifier: "America/Los_Angeles")!)
        let parsed = dateFromCabinetDay("25.12.2026", calendar: pacific)!
        XCTAssertEqual(cabinetDayString(parsed, calendar: pacific), "25.12.2026")
        let parts = pacific.dateComponents([.year, .month, .day, .hour], from: parsed)
        XCTAssertEqual(parts.day, 25)
        XCTAssertEqual(parts.hour, 0)

        // UTC-полночь той же даты в Тихом океане — ещё 24 декабря.
        let utcMillis = voluntaryStartDateMillis("25.12.2026")!
        let utcMidnight = Date(timeIntervalSince1970: TimeInterval(utcMillis) / 1000)
        XCTAssertEqual(cabinetDayString(utcMidnight, calendar: pacific), "24.12.2026")

        let iso = dateFromIsoDay("2026-12-25", calendar: pacific)!
        XCTAssertEqual(isoDayString(iso, calendar: pacific), "2026-12-25")
    }

    private func cookieResponse(url: URL, setCookie: String) -> HTTPURLResponse {
        HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Set-Cookie": setCookie]
        )!
    }
}
