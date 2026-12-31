import XCTest
@testable import Vidikon

/**
 * Разбор форм сайта «Подключить» и «Проверка возможности подключения»:
 * список улиц (action=city), inline-база AddressDB, ответы Elementor,
 * антибот Beget и телефонная маска.
 */
final class ConnectClientTests: XCTestCase {
    private let client = ConnectClient()

    // --- Улицы ---

    func testParsesStreetsFromCityResponse() throws {
        let streets = try client.parseStreets(try Fixtures.json("connect_streets"))
        XCTAssertEqual(
            ["пл Соборная", "б-р Народный", "п Элеватор", "ул Гагарина", "ш Касимовское"],
            streets,
        )
    }

    func testEmptyAndBrokenStreetsBodyThrowsLoadError() throws {
        for body in ["", "{\"error\":{}}", "not json"] {
            XCTAssertThrowsError(try client.parseStreets(body)) { error in
                XCTAssertEqual("Не удалось загрузить список улиц", (error as? ConnectError)?.message)
            }
        }
        XCTAssertTrue(try client.parseStreets("[]").isEmpty)
    }

    // --- База адресов ---

    func testParsesAddressDbFromPageHTML() throws {
        let db = client.parseAddressDb(fromHTML: try Fixtures.html("connect_address_db"))
        XCTAssertNotNil(db)
        XCTAssertEqual(3, db?.entries.count)
        XCTAssertEqual(["дом 73", "дом 41 корпус 2", "дом 48"], db?.entries["Гагарина"])
        XCTAssertEqual(["дом 12", "дом 14"], db?.entries["б-р Народный"])
    }

    func testHousesForStreetStripsOnlyUlPrefix() throws {
        let db = try XCTUnwrap(client.parseAddressDb(fromHTML: try Fixtures.html("connect_address_db")))
        // «ул Гагарина» → ключ «Гагарина».
        XCTAssertEqual(["дом 73", "дом 41 корпус 2", "дом 48"], db.houses(forStreet: "ул Гагарина"))
        // Остальные типы остаются в ключе как есть.
        XCTAssertEqual(["дом 12", "дом 14"], db.houses(forStreet: "б-р Народный"))
        // Неизвестная улица — пусто.
        XCTAssertTrue(db.houses(forStreet: "ул Несуществующая").isEmpty)
    }

    func testAddressDbWithoutScriptIsNil() {
        XCTAssertNil(client.parseAddressDb(fromHTML: "<html><body>нет скрипта</body></html>"))
        XCTAssertNil(client.parseAddressDb(fromHTML: "<script>const AddressDB = {}</script>"))
    }

    // --- Антибот Beget ---

    func testDetectsBegetChallenge() throws {
        XCTAssertTrue(client.isBegetChallenge(try Fixtures.html("connect_beget_challenge")))
        XCTAssertFalse(client.isBegetChallenge(try Fixtures.json("connect_form_success")))
        XCTAssertFalse(client.isBegetChallenge(""))
    }

    // --- Поля форм ---

    func testCheckFieldsMatchSiteForm() {
        let fields = Dictionary(uniqueKeysWithValues: client.checkFields(
            street: "ул Гагарина",
            building: "дом 73",
            flat: "5",
            name: "Иван",
            phone: "+7 999 999 99 99",
            captchaToken: "tok",
        ))
        XCTAssertEqual("elementor_pro_forms_send_form", fields["action"])
        XCTAssertEqual("1745", fields["post_id"])
        XCTAssertEqual("9eeafa3", fields["form_id"])
        XCTAssertEqual("1745", fields["queried_id"])
        XCTAssertEqual("ул Гагарина", fields["form_fields[adress]"])
        XCTAssertEqual("дом 73", fields["form_fields[build]"])
        XCTAssertEqual("5", fields["form_fields[flat]"])
        XCTAssertEqual("Иван", fields["form_fields[name]"])
        XCTAssertEqual("+7 999 999 99 99", fields["form_fields[phone_connect]"])
        XCTAssertEqual("on", fields["form_fields[field_d238af7]"])
        XCTAssertEqual("tok", fields["g-recaptcha-response"])
    }

    func testLeadFieldsMatchSitePopupForm() {
        let fields = Dictionary(uniqueKeysWithValues: client.leadFields(
            name: "Иван",
            phone: "+7 999 999 99 99",
            captchaToken: "tok",
        ))
        XCTAssertEqual("elementor_pro_forms_send_form", fields["action"])
        XCTAssertEqual("1579", fields["post_id"])
        XCTAssertEqual("a33b494", fields["form_id"])
        XCTAssertEqual("1745", fields["queried_id"])
        XCTAssertEqual("Иван", fields["form_fields[name]"])
        XCTAssertEqual("+7 999 999 99 99", fields["form_fields[phone]"])
        XCTAssertEqual("on", fields["form_fields[field_3500ad6]"])
        XCTAssertEqual("tok", fields["g-recaptcha-response"])
    }

    // --- Ответы Elementor ---

    func testParsesSuccessResponse() throws {
        let result = client.parseFormResponse(try Fixtures.json("connect_form_success"))
        XCTAssertTrue(result.success)
        XCTAssertEqual("The form was sent successfully.", result.message)
    }

    func testParsesCaptchaErrorResponse() throws {
        let result = client.parseFormResponse(try Fixtures.json("connect_form_captcha_error"))
        XCTAssertFalse(result.success)
        XCTAssertEqual("Произошла ошибка.", result.message)
    }

    func testBrokenResponseIsFailure() {
        let result = client.parseFormResponse("not json")
        XCTAssertFalse(result.success)
        XCTAssertNil(result.message)
    }

    // --- Телефонная маска ---

    func testPhoneMaskMatchesSite() {
        XCTAssertEqual("+7", ConnectClient.formatPhone(""))
        XCTAssertEqual("+7 9", ConnectClient.formatPhone("9"))
        XCTAssertEqual("+7 99", ConnectClient.formatPhone("99"))
        XCTAssertEqual("+7 999 999 99 99", ConnectClient.formatPhone("89999999999"))
        XCTAssertEqual("+7 999 999 99 99", ConnectClient.formatPhone("9999999999"))
        XCTAssertEqual("+7 999 999 99 99", ConnectClient.formatPhone("79999999999"))
        // Лишние цифры обрезаются.
        XCTAssertEqual("+7 999 999 99 99", ConnectClient.formatPhone("99999999999999"))
    }

    func testPhoneCompleteRequiresElevenDigits() {
        XCTAssertTrue(ConnectClient.isPhoneComplete("+7 999 999 99 99"))
        XCTAssertFalse(ConnectClient.isPhoneComplete("+7 999 999 99"))
    }

    // --- Имя для приветствия ---

    func testGreetingNameTakesGivenNameFromContractFio() {
        XCTAssertEqual("Иван", greetingName("Иванов Иван Иванович"))
        XCTAssertEqual("Иван", greetingName("  Иванов   Иван "))
        XCTAssertEqual("Иванов", greetingName("Иванов"))
        XCTAssertNil(greetingName(nil))
        XCTAssertNil(greetingName("   "))
    }

    // --- Токен капчи ---

    func testMintResultParserExtractsToken() {
        let token = "0cAIVhkDED-test-token"
        XCTAssertEqual(token, CaptchaTokenProvider.parseMintResult(
            "{\"ok\":true,\"token\":\"\(token)\"}",
        ))
    }

    func testMintResultParserRejectsFailures() {
        XCTAssertNil(CaptchaTokenProvider.parseMintResult("{\"ok\":false,\"error\":\"x\"}"))
        XCTAssertNil(CaptchaTokenProvider.parseMintResult("garbage"))
        XCTAssertNil(CaptchaTokenProvider.parseMintResult(42))
    }
}
