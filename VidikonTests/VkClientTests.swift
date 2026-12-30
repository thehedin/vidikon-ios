import XCTest
@testable import Vidikon

final class VkClientTests: XCTestCase {
    private let client = VkClient()

    func testParsesLastFivePosts() throws {
        let posts = client.parseWallPosts(try Fixtures.html("section_vk_wall"), limit: 5)
        XCTAssertEqual(posts.count, 5)
        XCTAssertTrue(posts.allSatisfy { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        XCTAssertTrue(posts.allSatisfy { $0.date.range(of: #"^\d{2}\.\d{2}\.\d{4}$"#, options: .regularExpression) != nil })
        XCTAssertTrue(posts.allSatisfy { !$0.text.contains("[#alias") })
        XCTAssertTrue(posts.allSatisfy { !$0.text.contains("&#") })
        XCTAssertTrue(posts.contains { !$0.links.isEmpty })
        XCTAssertTrue(posts.contains { !$0.images.isEmpty })
    }

    func testExtractsFinalUrlFromAwayPage() {
        let html = #"<input id="redir" type="hidden" value="https://t.me/vidikontv_bot" />"#
        let target = client.extractRedirectTarget(html: html, requestURL: URL(string: "https://away.vk.ru/away.php?rh=test")!)
        XCTAssertEqual(target, "https://t.me/vidikontv_bot")
    }

    func testDecodesHtmlEntitiesInRedirectTarget() {
        let html = #"<input id="redir" type="hidden" value="https://t.me/bot?a=1&amp;b=2" />"#
        let target = client.extractRedirectTarget(html: html, requestURL: URL(string: "https://away.vk.ru/away.php?rh=test")!)
        XCTAssertEqual(target, "https://t.me/bot?a=1&b=2")
    }

    func testExtractsFinalUrlFromRedirectQuery() {
        let target = client.extractRedirectTarget(
            html: "",
            requestURL: URL(string: "https://vk.ru/away.php?cc_key=csmXHY&to=https%3A%2F%2Fmax.ru%2Fid6231037545_bot")!
        )
        XCTAssertEqual(target, "https://max.ru/id6231037545_bot")
    }

    func testExtractsFinalUrlFromMetaRefresh() {
        let html = #"<meta http-equiv="refresh" content="0; url='https://t.me/bot?a=1&amp;b=2'">"#
        let target = client.extractRedirectTarget(html: html, requestURL: URL(string: "https://away.vk.ru/away.php?rh=test")!)
        XCTAssertEqual(target, "https://t.me/bot?a=1&b=2")
    }

    func testManualRedirectsStopAtFirstForeignHost() {
        XCTAssertEqual(
            client.redirectTarget(status: 302, location: "https://away.vk.ru/away.php?rh=1", requestURL: URL(string: "https://vk.cc/csmXHY")!),
            "https://away.vk.ru/away.php?rh=1"
        )
        XCTAssertEqual(
            client.redirectTarget(status: 302, location: "https://t.me/vidikontv_bot", requestURL: URL(string: "https://away.vk.ru/away.php")!),
            "https://t.me/vidikontv_bot"
        )
        XCTAssertEqual(
            client.redirectTarget(status: 302, location: "/away.php?rh=2", requestURL: URL(string: "https://vk.cc/abc")!),
            "https://vk.cc/away.php?rh=2"
        )
        XCTAssertNil(client.redirectTarget(status: 200, location: nil, requestURL: URL(string: "https://vk.com/feed")!))
    }

    func testResolvesOnlyRedirectLinks() {
        XCTAssertTrue(client.needsResolution("https://vk.cc/abc123"))
        XCTAssertTrue(client.needsResolution("https://away.vk.ru/away.php?rh=test"))
        XCTAssertTrue(client.needsResolution("https://vk.com/away.php?to=https%3A%2F%2Ft.me"))
        XCTAssertTrue(client.needsResolution("https://m.vk.com/away.php?to=x"))
        XCTAssertTrue(client.needsResolution("https://vkontakte.ru/away.php?cc_key=x&to=https%3A%2F%2Ft.me"))
        XCTAssertFalse(client.needsResolution("https://vk.com/vidikontv"))
        XCTAssertFalse(client.needsResolution("https://vk.com/wall-123_456"))
        XCTAssertFalse(client.needsResolution("https://vkontakte.ru/vidikontv"))
        XCTAssertFalse(client.needsResolution("https://t.me/vidikontv_bot"))
        XCTAssertFalse(client.needsResolution("https://away.vk.example.com/away.php?rh=test"))
        XCTAssertFalse(client.needsResolution("https://notvk.com/away.php?to=x"))
    }

    func testAwayLinkTargetComesFromItsOwnParameter() {
        let url = URL(string: "https://vkontakte.ru/away.php?cc_key=csmXHY&to=https%3A%2F%2Ft.me%2Fvidikontv_bot")!
        XCTAssertEqual(client.awayTarget(from: url), "https://t.me/vidikontv_bot")
        XCTAssertNil(client.awayTarget(from: URL(string: "https://vkontakte.ru/feed?to=https%3A%2F%2Ft.me")!))
        XCTAssertNil(client.awayTarget(from: URL(string: "https://vkontakte.ru/away.php?to=javascript%3Aalert(1)")!))
    }

    func testStripsMentionMarkupAndLinksIt() {
        let html = """
        {"apiPrefetchCache":[{"method":"wall.get","response":{"items":[
          {"id":1,"date":1764000000,"text":"Привет, [club123|Видикон] и [id42|Иван]!"}
        ]}}]}
        """
        let posts = client.parseWallPosts(html, limit: 5)
        XCTAssertEqual(posts.count, 1)
        XCTAssertEqual(posts[0].text, "Привет, Видикон и Иван!")
        XCTAssertTrue(posts[0].links.contains { $0.url == "https://vk.com/club123" })
        XCTAssertTrue(posts[0].links.contains { $0.url == "https://vk.com/id42" })
    }

    func testWallPostDateUsesMoscowDay() {
        // 31 декабря 2024 23:00 UTC — в Москве уже 1 января 2025.
        let html = """
        {"apiPrefetchCache":[{"method":"wall.get","response":{"items":[
          {"id":1,"date":1735686000,"text":"Новогодний пост"}
        ]}}]}
        """
        let posts = client.parseWallPosts(html, limit: 5)
        XCTAssertEqual(posts.count, 1)
        XCTAssertEqual(posts[0].date, "01.01.2025")
    }

    func testKeepsCaptionsOfRegularLinksAndMentions() {
        let post = VkPost(
            id: 7,
            date: "01.01.2026",
            text: "Сайт и Видикон и короткая",
            links: [
                VkLink(start: 0, end: 4, url: "https://example.com/page"),
                VkLink(start: 7, end: 14, url: "https://vk.com/club123"),
                VkLink(start: 17, end: 25, url: "https://vk.cc/abc123"),
            ]
        )
        let result = client.applyResolvedLinks(
            [post],
            resolved: ["https://vk.cc/abc123": "https://t.me/vidikontv_bot?x=1"]
        )[0]
        XCTAssertEqual(result.text, "Сайт и Видикон и t.me/vidikontv_bot")
        XCTAssertEqual(result.links[0].url, "https://example.com/page")
        XCTAssertEqual(result.links[1].url, "https://vk.com/club123")
        XCTAssertEqual(result.links[2].url, "https://t.me/vidikontv_bot?x=1")
        let ns = result.text as NSString
        let label = ns.substring(with: NSRange(location: result.links[2].start, length: result.links[2].end - result.links[2].start))
        XCTAssertEqual(label, "t.me/vidikontv_bot")
    }

    func testFallsBackToOriginalWhenAwayTargetIsUnknown() {
        XCTAssertEqual(
            client.fallbackResolvedTarget(
                html: "",
                requestURL: URL(string: "https://away.vk.ru/away.php?rh=unknown")!,
                original: "https://vk.cc/abc123"
            ),
            "https://vk.cc/abc123"
        )
    }

    func testKeepsFinalUrlWhenRedirectAlreadyResolved() {
        XCTAssertEqual(
            client.fallbackResolvedTarget(
                html: "",
                requestURL: URL(string: "https://t.me/vidikontv_bot")!,
                original: "https://vk.cc/abc123"
            ),
            "https://t.me/vidikontv_bot"
        )
    }

    func testPreferRedirectTargetOverOriginal() {
        let html = #"<input id="redir" type="hidden" value="https://max.ru/id6231037545_bot" />"#
        XCTAssertEqual(
            client.fallbackResolvedTarget(
                html: html,
                requestURL: URL(string: "https://away.vk.ru/away.php?rh=test")!,
                original: "https://vk.cc/abc123"
            ),
            "https://max.ru/id6231037545_bot"
        )
    }

    func testIgnoresIntermediateRedirectFromAwayPage() {
        let html = #"<input id="redir" type="hidden" value="https://away.vk.ru/away.php?x=1" />"#
        XCTAssertEqual(
            client.fallbackResolvedTarget(
                html: html,
                requestURL: URL(string: "https://away.vk.ru/away.php?rh=test")!,
                original: "https://vk.cc/abc123"
            ),
            "https://vk.cc/abc123"
        )
    }

    func testSkipsTextlessPostsBeforeApplyingLimit() {
        let html = """
        {"apiPrefetchCache":[{"method":"wall.get","response":{"items":[
          {"id":3,"date":1764000300,"text":"Свежий пост"},
          {"id":2,"date":1764000200,"text":""},
          {"id":1,"date":1764000100,"text":"Старый пост"}
        ]}}]}
        """
        XCTAssertEqual(client.parseWallPosts(html, limit: 2).map(\.id), [3, 1])
    }

    func testSurvivesNullAttachmentsAndSizes() {
        let html = """
        {"apiPrefetchCache":[{"method":"wall.get","response":{"items":[
          {"id":1,"date":1764000000,"text":"Пост с вложением","attachments":null},
          {"id":2,"date":1764000100,"text":"Фото","attachments":[
            {"type":"photo","photo":{"sizes":null}},
            {"type":"photo","photo":null}
          ]}
        ]}}]}
        """
        let posts = client.parseWallPosts(html, limit: 5)
        XCTAssertEqual(posts.count, 2)
        XCTAssertTrue(posts.allSatisfy { $0.images.isEmpty })
    }

    func testParsesWallPageFromVkRuAssignmentFormat() {
        let html = """
        <script>
        window.cur.apiPrefetchCache = [
          {"method":"groups.getWallTabs","response":{"tabs":[]}},
          {"method":"wall.get","response":{"items":[
            {"id":18888,"date":1798445460,"text":"Новые адреса","attachments":[]}
          ]}}
        ];
        </script>
        """
        let posts = client.parseWallPosts(html, limit: 5)
        XCTAssertEqual(posts.map(\.id), [18888])
        XCTAssertTrue(vkWallGetPresent(html))
    }

    func testIgnoresJsIndexOfNoiseBeforeRealCache() {
        let html = """
        <script>if(n.textContent.indexOf("apiPrefetchCache"))return!0;</script>
        <script>window.cur.apiPrefetchCache = [{"method":"wall.get","response":{"items":[
          {"id":1,"date":1798445460,"text":"Пост","attachments":[]}
        ]}}];</script>
        """
        XCTAssertEqual(client.parseWallPosts(html, limit: 5).map(\.id), [1])
    }

    func testParsesWallPageWithOtherCacheEntriesBeforeWallGet() {
        let html = """
        {"apiPrefetchCache":[
          {"method":"groups.getWallTabs","response":{"tabs":[]}},
          {"method":"wall.get","response":{"items":[
            {"id":18888,"date":1798445460,"text":"Новые адреса","attachments":[]}
          ]}}
        ]}
        """
        let posts = client.parseWallPosts(html, limit: 5)
        XCTAssertEqual(posts.map(\.id), [18888])
        XCTAssertEqual(posts.first?.text, "Новые адреса")
    }

    func testSurvivesMalformedJson() {
        XCTAssertTrue(client.parseWallPosts("{not valid json", limit: 5).isEmpty)
    }

    func testSkipsOnlyBrokenPost() {
        let html = """
        {"apiPrefetchCache":[{"method":"wall.get","response":{"items":[
          {"id":1,"date":"not-a-number","text":"Битый"},
          {"id":2,"date":1764000200,"text":"Нормальный"}
        ]}}]}
        """
        XCTAssertEqual(client.parseWallPosts(html, limit: 5).map(\.id), [2])
    }
}
