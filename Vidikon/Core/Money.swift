import Foundation

func parseMoney(_ raw: String?) -> Double? {
    guard let raw else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return nil }
    let leadingSeparator = trimmed.hasPrefix(".") || trimmed.hasPrefix(",")
        || trimmed.hasPrefix("-.") || trimmed.hasPrefix("-,")
    var cleaned = raw
        .replacingOccurrences(of: "\u{00a0}", with: " ")
        .replacingOccurrences(of: "−", with: "-")
    cleaned = cleaned.replacingOccurrences(
        of: #"[^\d,.\-\s]"#,
        with: "",
        options: .regularExpression
    )
    cleaned = cleaned.replacingOccurrences(
        of: #"\s+"#,
        with: "",
        options: .regularExpression
    )
    while cleaned.hasSuffix(".") || cleaned.hasSuffix(",") {
        cleaned.removeLast()
    }
    if !leadingSeparator {
        while cleaned.hasPrefix(".") || cleaned.hasPrefix(",") {
            cleaned.removeFirst()
        }
    }
    if cleaned.isEmpty { return nil }
    if leadingSeparator {
        if cleaned.hasPrefix("-") {
            let rest = String(cleaned.dropFirst()).replacingOccurrences(of: ",", with: ".")
            cleaned = "-0" + rest
        } else {
            cleaned = "0" + cleaned.replacingOccurrences(of: ",", with: ".")
        }
    }
    if cleaned.contains(",") && cleaned.contains(".") {
        let lastComma = cleaned.lastIndex(of: ",")!
        let lastDot = cleaned.lastIndex(of: ".")!
        if lastComma > lastDot {
            cleaned = cleaned.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        } else {
            cleaned = cleaned.replacingOccurrences(of: ",", with: "")
        }
    } else if cleaned.range(of: #"^-?\d{1,3}(\.\d{3})+$"#, options: .regularExpression) != nil {
        cleaned = cleaned.replacingOccurrences(of: ".", with: "")
    } else {
        cleaned = cleaned.replacingOccurrences(of: ",", with: ".")
    }
    return Double(cleaned)
}

func cabinetAmount(_ raw: String?) -> String? {
    guard let value = parseMoney(raw), value > 0, value.isFinite else { return nil }
    let decimal = decimalFromJavaDouble(value)
    let rounded = roundHalfUp(decimal, scale: 2)
    if rounded <= 0 { return nil }
    if isIntegral(rounded) {
        return integerDigits(rounded)
    }
    return plainScale(rounded, scale: 2)
}

func pluralRubles(_ value: Double) -> String {
    let n = abs(Int64(value))
    let last = n % 10
    let lastTwo = n % 100
    if last == 1 && lastTwo != 11 { return "рубль" }
    if (2...4).contains(last) && !(12...14).contains(lastTwo) { return "рубля" }
    return "рублей"
}

func formatRubles(_ value: Double) -> String {
    let rounded = (value * 100).rounded() / 100.0
    let isWhole = rounded.truncatingRemainder(dividingBy: 1) == 0
    let number: String
    if isWhole {
        number = String(Int64(rounded))
    } else {
        number = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), rounded)
            .replacingOccurrences(of: ".", with: ",")
    }
    return "\(number) \(isWhole ? pluralRubles(rounded) : "рубля")"
}

func amountInput(_ value: Double) -> String {
    let rounded = (value * 100).rounded() / 100.0
    if rounded.truncatingRemainder(dividingBy: 1) == 0 {
        return String(Int64(rounded))
    }
    return String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), rounded)
}

func receiptEmailOrThrow(_ email: String) throws -> String {
    let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
        throw CabinetFailure(message: "Укажите email для чека")
    }
    return trimmed
}

private func decimalFromJavaDouble(_ value: Double) -> Decimal {
    let token = String(value)
    return Decimal(string: token, locale: Locale(identifier: "en_US_POSIX")) ?? Decimal(value)
}

private func roundHalfUp(_ value: Decimal, scale: Int) -> Decimal {
    if scale < 0 { return value }
    let negative = value < 0
    let absolute = negative ? -value : value
    let factor = powerOfTen(scale)
    let scaled = absolute * factor
    let whole = NSDecimalNumber(decimal: scaled).rounding(
        accordingToBehavior: NSDecimalNumberHandler(
            roundingMode: .down,
            scale: 0,
            raiseOnExactness: false,
            raiseOnOverflow: false,
            raiseOnUnderflow: false,
            raiseOnDivideByZero: false
        )
    ).decimalValue
    let fraction = scaled - whole
    let half = Decimal(sign: .plus, exponent: -1, significand: 5)
    let bumped = fraction >= half ? whole + 1 : whole
    let result = bumped / factor
    return negative ? -result : result
}

private func powerOfTen(_ scale: Int) -> Decimal {
    var value = Decimal(1)
    for _ in 0..<scale {
        value *= 10
    }
    return value
}

private func isIntegral(_ value: Decimal) -> Bool {
    var source = value
    var rounded = Decimal()
    NSDecimalRound(&rounded, &source, 0, .down)
    return rounded == value
}

private func integerDigits(_ value: Decimal) -> String {
    var source = value
    var rounded = Decimal()
    NSDecimalRound(&rounded, &source, 0, .plain)
    let formatter = NumberFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.numberStyle = .decimal
    formatter.usesGroupingSeparator = false
    formatter.maximumFractionDigits = 0
    formatter.minimumFractionDigits = 0
    return formatter.string(from: NSDecimalNumber(decimal: rounded))
        ?? NSDecimalNumber(decimal: rounded).stringValue
}

private func plainScale(_ value: Decimal, scale: Int) -> String {
    let factor = powerOfTen(scale)
    let scaled = NSDecimalNumber(decimal: value * factor).intValue
    let negative = scaled < 0
    let absolute = abs(scaled)
    let rubles = absolute / Int(pow(10.0, Double(scale)))
    let fraction = absolute % Int(pow(10.0, Double(scale)))
    let digits = String(format: "%0*d", scale, fraction)
    return (negative ? "-" : "") + "\(rubles).\(digits)"
}
