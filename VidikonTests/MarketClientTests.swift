import XCTest
@testable import Vidikon

/// Проверка разбора каталога VK-маркета (подборки, товары, токен страницы).
final class MarketClientTests: XCTestCase {
    private let client = MarketClient()

    func testExtractsAnonymousTokenFromPageHTML() throws {
        let html = try Fixtures.html("market_page")
        XCTAssertEqual(
            "anonym.FakeAnonymToken-ABC_123.payload.FakeSig",
            client.parseAnonymousToken(html)
        )
    }

    func testPageWithoutConfigGivesNoToken() throws {
        XCTAssertNil(client.parseAnonymousToken(try Fixtures.html("market_page_no_token")))
        XCTAssertNil(client.parseAnonymousToken(""))
    }

    func testParsesAlbums() throws {
        let albums = client.parseAlbums(try Fixtures.json("market_albums"))
        XCTAssertEqual(2, albums.count)
        XCTAssertEqual("3", albums[0].id)
        XCTAssertEqual("Интернет + ТВ", albums[0].title)
        XCTAssertEqual(2, albums[0].productCount)
        // Обложкой становится самый крупный из размеров.
        XCTAssertEqual("https://img.test/x.jpg", albums[0].coverURL)
        XCTAssertEqual("1", albums[1].id)
        XCTAssertEqual("Интернет", albums[1].title)
        XCTAssertEqual("https://img.test/s1.jpg", albums[1].coverURL)
    }

    func testParsesProducts() throws {
        let products = client.parseProducts(try Fixtures.json("market_products"))
        XCTAssertEqual(2, products.count)
        XCTAssertEqual("9042912", products[0].id)
        XCTAssertEqual("Интернет-800 + ТВ", products[0].title)
        XCTAssertEqual("1,100 ₽", products[0].price)
        // Переносы строк описания сохраняются как есть.
        XCTAssertTrue(products[0].description?.contains("Бесплатные бонусы:\n- ночное ускорение") == true)
        XCTAssertEqual("https://img.test/t150.jpg", products[0].imageURL)
        // Товар без фото не должен ломать разбор.
        XCTAssertEqual("2176688", products[1].id)
        XCTAssertEqual("169 ₽", products[1].price)
        XCTAssertNil(products[1].imageURL)
    }

    func testErrorResponseGivesEmptyLists() throws {
        XCTAssertTrue(client.parseAlbums(#"{"error":{"error_code":5,"error_msg":"Auth"}}"#).isEmpty)
        XCTAssertTrue(client.parseProducts(#"{"error":{"error_code":5,"error_msg":"Auth"}}"#).isEmpty)
        XCTAssertTrue(client.parseAlbums("не json").isEmpty)
        XCTAssertTrue(client.parseProducts("не json").isEmpty)
        XCTAssertFalse(marketResponseHasItems(#"{"error":{"error_code":5,"error_msg":"Auth"}}"#))
        XCTAssertFalse(marketResponseHasItems("{}"))
        XCTAssertTrue(marketResponseHasItems(#"{"response":{"items":[]}}"#))
    }

    func testItemsWithoutIDAreSkipped() {
        XCTAssertTrue(client.parseProducts(#"{"response":{"items":[{}]}}"#).isEmpty)
        // bestImageURL на пустом входе тоже не должен падать.
        XCTAssertNil(client.bestImageURL(nil))
    }

    func testProductImageFromNestedThumbs() {
        // Второй формат VK: thumbs — массив массивов размеров.
        let product = client.parseProducts(
            #"{"response":{"items":[{"id":7,"title":"ТВ","thumbs":[[{"width":75,"height":90,"url":"https://img.test/n75.jpg"},{"width":300,"height":360,"url":"https://img.test/n300.jpg"}]]}]}}"#
        ).first
        XCTAssertEqual("https://img.test/n300.jpg", product?.imageURL)
    }
}
