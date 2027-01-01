import XCTest
@testable import Vidikon

final class PhoneMaskTests: XCTestCase {
    func testExtractedFormatMatchesConnectClient() {
        let samples = [
            "", "9", "99", "7", "8", "78", "89", "+7", "+79",
            "89999999999", "9999999999", "79999999999", "+7 999 999 99 99",
        ]
        for sample in samples {
            XCTAssertEqual(ConnectClient.formatPhone(sample), PhoneMask.format(sample), sample)
        }
    }

    func testFirstDigitNineFormatsAndPlacesCursorAtEnd() {
        let edit = typeAtEnd(PhoneMask.Edit(text: "", cursor: 0), "9")
        XCTAssertEqual("+7 9", edit.text)
        XCTAssertEqual(edit.text.utf16.count, edit.cursor)
    }

    func testTypingFullNumberDigitByDigitKeepsCursorAtEnd() {
        var edit = PhoneMask.Edit(text: "", cursor: 0)
        for digit in "9991234567" {
            edit = typeAtEnd(edit, digit)
            XCTAssertEqual(edit.text.utf16.count, edit.cursor, String(digit))
        }
        XCTAssertEqual("+7 999 123 45 67", edit.text)
        XCTAssertEqual(edit.text.utf16.count, edit.cursor)
    }

    func testFirstDigitSevenKeepsCurrentMask() {
        let first = typeAtEnd(PhoneMask.Edit(text: "", cursor: 0), "7")
        XCTAssertEqual(ConnectClient.formatPhone("7"), first.text)
        XCTAssertEqual("+7", first.text)
        XCTAssertEqual(first.text.utf16.count, first.cursor)

        let next = typeAtEnd(first, "9")
        XCTAssertEqual("+7 9", next.text)
        XCTAssertEqual(next.text.utf16.count, next.cursor)
    }

    func testFirstDigitEightKeepsCurrentMask() {
        let first = typeAtEnd(PhoneMask.Edit(text: "", cursor: 0), "8")
        XCTAssertEqual(ConnectClient.formatPhone("8"), first.text)
        XCTAssertEqual("+7", first.text)
        XCTAssertEqual(first.text.utf16.count, first.cursor)

        let next = typeAtEnd(first, "9")
        XCTAssertEqual("+7 9", next.text)
        XCTAssertEqual(next.text.utf16.count, next.cursor)
    }

    func testBackspaceFromEndKeepsCursorAtEnd() {
        var edit = PhoneMask.Edit(text: "", cursor: 0)
        for digit in "9991234567" {
            edit = typeAtEnd(edit, digit)
        }
        XCTAssertEqual("+7 999 123 45 67", edit.text)

        edit = backspaceAtEnd(edit)
        XCTAssertEqual("+7 999 123 45 6", edit.text)
        XCTAssertEqual(edit.text.utf16.count, edit.cursor)

        edit = backspaceAtEnd(edit)
        XCTAssertEqual("+7 999 123 45", edit.text)
        XCTAssertEqual(edit.text.utf16.count, edit.cursor)
    }

    func testPasteNormalizesAndPlacesCursorAtEnd() {
        let pastes = ["89991234567", "+79991234567", "9991234567"]
        for paste in pastes {
            let edit = PhoneMask.apply(proposed: paste, cursor: paste.utf16.count)
            XCTAssertEqual(ConnectClient.formatPhone(paste), edit.text, paste)
            XCTAssertEqual("+7 999 123 45 67", edit.text, paste)
            XCTAssertEqual(edit.text.utf16.count, edit.cursor, paste)
        }
    }

    func testMiddleEditKeepsCursorAtEdit() {
        let start = "+7 999 123 45 67"
        // Каретка после первой цифры абонента: «+7 9|99 123 45 67».
        let cursor = 4
        let proposed = insert(start, at: cursor, "0")
        let edit = PhoneMask.apply(proposed: proposed, cursor: cursor + 1)
        XCTAssertEqual("+7 909 912 34 56", edit.text)
        // Вставленный «0» остаётся слева от каретки, хвост справа не съезжает.
        XCTAssertEqual(5, edit.cursor)
        XCTAssertEqual("0", digit(before: edit.cursor, in: edit.text))
    }

    private func typeAtEnd(_ edit: PhoneMask.Edit, _ digit: Character) -> PhoneMask.Edit {
        let proposed = insert(edit.text, at: edit.cursor, String(digit))
        return PhoneMask.apply(proposed: proposed, cursor: edit.cursor + 1)
    }

    private func backspaceAtEnd(_ edit: PhoneMask.Edit) -> PhoneMask.Edit {
        XCTAssertGreaterThan(edit.text.utf16.count, 0)
        let proposed = String(edit.text.dropLast())
        return PhoneMask.apply(proposed: proposed, cursor: proposed.utf16.count)
    }

    private func insert(_ text: String, at cursor: Int, _ chunk: String) -> String {
        let index = String.Index(utf16Offset: cursor, in: text)
        return String(text[..<index]) + chunk + String(text[index...])
    }

    private func digit(before cursor: Int, in text: String) -> String {
        let index = String.Index(utf16Offset: cursor, in: text)
        return String(text[..<index].last { $0.isNumber } ?? " ")
    }
}
