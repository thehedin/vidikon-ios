import XCTest
@testable import Vidikon

final class MoneyTests: XCTestCase {
    func testParsesCabinetAmounts() {
        XCTAssertEqual(parseMoney("600,00  руб.")!, 600, accuracy: 0.001)
        XCTAssertEqual(parseMoney("1 234,56 руб.")!, 1234.56, accuracy: 0.001)
        XCTAssertEqual(parseMoney("1.234,56")!, 1234.56, accuracy: 0.001)
        XCTAssertEqual(parseMoney("1,234.56")!, 1234.56, accuracy: 0.001)
        XCTAssertEqual(parseMoney("1.234")!, 1234, accuracy: 0.001)
        XCTAssertEqual(parseMoney("1.234.567")!, 1_234_567, accuracy: 0.001)
        XCTAssertEqual(parseMoney("−150")!, -150, accuracy: 0.001)
        XCTAssertEqual(parseMoney(",50")!, 0.5, accuracy: 0.001)
        XCTAssertEqual(parseMoney(".50")!, 0.5, accuracy: 0.001)
        XCTAssertEqual(parseMoney("-,50")!, -0.5, accuracy: 0.001)
        XCTAssertEqual(parseMoney("руб. 600")!, 600, accuracy: 0.001)
        XCTAssertEqual(parseMoney("р. 600,50")!, 600.5, accuracy: 0.001)
    }

    func testFormatsRublesWithPlural() {
        XCTAssertEqual(formatRubles(600), "600 рублей")
        XCTAssertEqual(formatRubles(1), "1 рубль")
        XCTAssertEqual(formatRubles(2), "2 рубля")
        XCTAssertEqual(formatRubles(12.5), "12,50 рубля")
        XCTAssertEqual(formatRubles(21), "21 рубль")
        XCTAssertEqual(formatRubles(-1), "-1 рубль")
    }

    func testNormalizesAmountsForCabinet() {
        XCTAssertEqual(cabinetAmount("600,00  руб."), "600")
        XCTAssertEqual(cabinetAmount("1 234,56"), "1234.56")
        XCTAssertEqual(cabinetAmount("12,50"), "12.50")
        XCTAssertEqual(cabinetAmount(",50"), "0.50")
        XCTAssertEqual(cabinetAmount("150"), "150")
        XCTAssertEqual(cabinetAmount("1.234"), "1234")
        XCTAssertEqual(cabinetAmount("1,005"), "1.01")
        XCTAssertEqual(cabinetAmount("2,675"), "2.68")
        XCTAssertNil(cabinetAmount("нет данных"))
        XCTAssertNil(cabinetAmount("-10"))
        XCTAssertNil(cabinetAmount("0"))
        XCTAssertNil(cabinetAmount("−150"))
    }

    func testIgnoresEmptyAndBrokenValues() {
        XCTAssertNil(parseMoney(nil))
        XCTAssertNil(parseMoney("  "))
        XCTAssertNil(parseMoney("нет данных"))
    }

    func testAmountInputUsesDot() {
        XCTAssertEqual(amountInput(600), "600")
        XCTAssertEqual(amountInput(12.5), "12.50")
    }
}
