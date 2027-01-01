import Foundation

/**
 * Телефонная маска сайта и позиция курсора после правки.
 * Формат совпадает с прежним `ConnectClient.formatPhone`.
 */
enum PhoneMask {
    struct Edit: Equatable {
        var text: String
        /// Смещение каретки в UTF-16, как у `UITextField.selectedTextRange`.
        var cursor: Int
    }

    /** Маска сайта: +7 999 999 99 99. */
    static func format(_ input: String) -> String {
        var digits = input.filter { $0.isNumber }
        // 8-ка или 7 в начале считаются кодом страны.
        if digits.hasPrefix("8") { digits = "7" + digits.dropFirst() }
        if !digits.isEmpty && !digits.hasPrefix("7") { digits = "7" + digits }
        digits = String(digits.prefix(11))
        var result = "+7"
        if digits.count > 1 { result += " " + String(digits.dropFirst().prefix(3)) }
        if digits.count > 4 { result += " " + String(digits.dropFirst(4).prefix(3)) }
        if digits.count > 7 { result += " " + String(digits.dropFirst(7).prefix(2)) }
        if digits.count > 9 { result += " " + String(digits.dropFirst(9).prefix(2)) }
        return result
    }

    /**
     * `proposed` — текст после нажатия, вставки или backspace;
     * `cursor` — каретка в этом тексте до форматирования.
     * Набор и вставка в конец оставляют каретку в конце.
     * Правка в середине держит каретку у той же цифры.
     */
    static func apply(proposed: String, cursor: Int) -> Edit {
        let length = proposed.utf16.count
        let clamped = min(max(cursor, 0), length)
        let formatted = format(proposed)
        if clamped >= length {
            return Edit(text: formatted, cursor: formatted.utf16.count)
        }
        let before = digitCount(in: proposed, utf16Limit: clamped)
        let mapped = mappedDigitIndex(proposed: proposed, digitsBeforeCursor: before)
        return Edit(text: formatted, cursor: utf16Offset(afterDigit: mapped, in: formatted))
    }

    private static func digitCount(in text: String, utf16Limit: Int) -> Int {
        let end = min(max(utf16Limit, 0), text.utf16.count)
        let index = String.Index(utf16Offset: end, in: text)
        return text[..<index].filter { $0.isNumber }.count
    }

    private static func mappedDigitIndex(proposed: String, digitsBeforeCursor: Int) -> Int {
        let digits = proposed.filter { $0.isNumber }
        if digitsBeforeCursor <= 0 || digits.isEmpty { return 0 }
        // Первая цифра не 7/8: маска сама дописывает код страны.
        if !digits.hasPrefix("7") && !digits.hasPrefix("8") {
            return digitsBeforeCursor + 1
        }
        return digitsBeforeCursor
    }

    private static func utf16Offset(afterDigit digitIndex: Int, in text: String) -> Int {
        if digitIndex <= 0 { return 0 }
        var seen = 0
        var offset = 0
        for character in text {
            let width = String(character).utf16.count
            offset += width
            if character.isNumber {
                seen += 1
                if seen == digitIndex { return offset }
            }
        }
        return text.utf16.count
    }
}
