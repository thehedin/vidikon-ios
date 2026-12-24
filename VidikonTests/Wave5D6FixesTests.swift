import XCTest
@testable import Vidikon

final class Wave5D6FixesTests: XCTestCase {
    func testStaleCookieWriteDoesNotSurviveClearSession() {
        let client = CabinetClient()
        let cookie = StoredCookie(
            name: "sid",
            value: "old-session",
            domain: "cabinet.vidikon.tv",
            path: "/",
            expires: nil,
            secure: true,
            hostOnly: true
        )
        let started = client.cookieGenerationForTest()
        client.storeCookieForTest(cookie, generation: started)
        XCTAssertEqual(client.cookieCountForTest(), 1)

        client.clearSession()
        XCTAssertEqual(client.cookieCountForTest(), 0)
        XCTAssertGreaterThan(client.sessionStampForTest(), 0)

        // Ответ запроса, начатого до выхода, не должен вернуть cookie.
        client.storeCookieForTest(cookie, generation: started)
        XCTAssertEqual(client.cookieCountForTest(), 0)
        XCTAssertFalse(cookieWriteStillCurrent(
            requestGeneration: started,
            jarGeneration: client.cookieGenerationForTest()
        ))

        let fresh = client.cookieGenerationForTest()
        client.storeCookieForTest(
            StoredCookie(
                name: "sid",
                value: "new-session",
                domain: "cabinet.vidikon.tv",
                path: "/",
                expires: nil,
                secure: true,
                hostOnly: true
            ),
            generation: fresh
        )
        XCTAssertEqual(client.cookieCountForTest(), 1)
    }

    func testReloginRequiresLoginForm() {
        let login = CabinetPage(
            html: "<html><body><input name=\"LoginForm[login]\"></body></html>",
            url: "https://cabinet.vidikon.tv/"
        )
        let cabinet = CabinetPage(
            html: "<html><body><div class=\"balance\">10</div></body></html>",
            url: "https://cabinet.vidikon.tv/api.php?r=account/index"
        )
        XCTAssertTrue(reloginShowsLoginForm(login))
        XCTAssertFalse(reloginShowsLoginForm(cabinet))
        XCTAssertTrue(reloginShowsLoginForm(CabinetPage(
            html: "<html></html>",
            url: "https://cabinet.vidikon.tv/api.php?r=site/login"
        )))
    }

    func testPendingWriteRequiresCurrentSessionStamp() {
        XCTAssertTrue(pendingWriteStillCurrent(capturedStamp: 4, sessionStamp: 4))
        XCTAssertFalse(pendingWriteStillCurrent(capturedStamp: 4, sessionStamp: 5))
        XCTAssertFalse(pendingChangeBelongsToSession(tokenStamp: 4, sessionStamp: 5))
    }

    func testUnchangedTariffDoesNotPassStep1Heuristic() throws {
        let step1 = try Fixtures.html("tariff_step1")
        let url = "https://cabinet.vidikon.tv/api.php?r=internet/tariffChanging&step=1"
        XCTAssertTrue(tariffChangeSucceeded(step1, url: url))

        let unchanged = step1.replacingOccurrences(
            of: "<body class=\"\">",
            with: "<body class=\"\"><div class=\"page-message\">Тариф не изменён</div>"
        )
        XCTAssertTrue(unchanged.contains("Тариф не изменён"))
        XCTAssertFalse(parseTariffChangeAccounts(unchanged).isEmpty)
        XCTAssertTrue(tariffChangeUnchangedText(unchanged))
        XCTAssertFalse(tariffChangeSucceeded(unchanged, url: url))

        let unchangedPlain = step1.replacingOccurrences(
            of: "<body class=\"\">",
            with: "<body class=\"\"><div class=\"alert\">Тариф не изменен</div>"
        )
        XCTAssertFalse(tariffChangeSucceeded(unchangedPlain, url: url))
    }

    func testMarketPaginationUsesRawItemCount() {
        let client = MarketClient()
        var items: [String] = ["{}"]
        for id in 1..<100 {
            items.append("{\"id\":\(id),\"title\":\"Тариф \(id)\"}")
        }
        let body = "{\"response\":{\"items\":[\(items.joined(separator: ","))]}}"
        XCTAssertEqual(client.parseAlbums(body).count, 99)
        XCTAssertEqual(client.parseProducts(body).count, 99)
        XCTAssertEqual(client.rawItemCount(body), 100)
        XCTAssertTrue(marketPageHasMore(rawCount: client.rawItemCount(body), pageSize: 100))
        XCTAssertFalse(marketPageHasMore(rawCount: 99, pageSize: 100))
    }

    func testVkCachePresentIsNotWallGet() {
        XCTAssertTrue(vkWallCachePresent("{\"apiPrefetchCache\":[]}"))
        XCTAssertFalse(vkWallGetPresent("{\"apiPrefetchCache\":[]}"))
        XCTAssertFalse(vkWallGetPresent(
            "{\"apiPrefetchCache\":[{\"method\":\"groups.getById\",\"response\":{\"items\":[]}}]}"
        ))
        XCTAssertTrue(vkWallGetPresent(
            "{\"apiPrefetchCache\":[{\"method\":\"wall.get\",\"response\":{\"items\":[]}}]}"
        ))
        XCTAssertFalse(vkWallGetPresent("<html><body>empty</body></html>"))
    }

    func testConnectGuardRequiresHTTPSAndRejectsDowngrade() {
        XCTAssertTrue(ConnectClient.isProviderURL(URL(string: "https://vidikon.tv/internet/")))
        XCTAssertTrue(ConnectClient.isProviderURL(URL(string: "https://www.vidikon.tv/wp-admin/admin-ajax.php")))
        XCTAssertTrue(ConnectClient.isProviderURL(URL(string: "https://vidikon.tv:443/")))
        XCTAssertFalse(ConnectClient.isProviderURL(URL(string: "http://vidikon.tv/internet/")))
        XCTAssertFalse(ConnectClient.isProviderURL(URL(string: "http://www.vidikon.tv/")))
        XCTAssertFalse(ConnectClient.isProviderURL(URL(string: "https://evil.example/")))
        XCTAssertFalse(ConnectClient.isProviderURL(URL(string: "https://vidikon.tv:8443/")))
        XCTAssertFalse(ConnectClient.isProviderURL(nil))
        XCTAssertTrue(ConnectClient.isProviderHost("vidikon.tv"))
    }
}
