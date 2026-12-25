import Foundation

func pluralDays(_ days: Int) -> String {
    let last = days % 10
    let lastTwo = days % 100
    if last == 1 && lastTwo != 11 { return "день" }
    if (2...4).contains(last) && !(12...14).contains(lastTwo) { return "дня" }
    return "дней"
}

func moscowTimeZone() -> TimeZone {
    // Пояс кабинета всегда московский: запасной пояс устройства сдвинул бы сутки.
    TimeZone(identifier: "Europe/Moscow")!
}

/// Календарь баланса и месяца: сутки кабинета московские, не пояс устройства.
func moscowCabinetCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = moscowTimeZone()
    calendar.locale = Locale(identifier: "en_US_POSIX")
    return calendar
}

func daysUntilNextCharge(now: Date = Date(), calendar input: Calendar = moscowCabinetCalendar()) -> Int {
    let calendar = input
    let parts = calendar.dateComponents([.year, .month, .day], from: now)
    guard let year = parts.year, let month = parts.month, let day = parts.day,
          let start = calendar.date(from: DateComponents(year: year, month: month, day: day)),
          let monthStart = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
          let next = calendar.date(byAdding: .month, value: 1, to: monthStart)
    else { return 1 }
    let diff = next.timeIntervalSince(start)
    return max(1, Int((diff / 86_400).rounded()))
}

private func makeCabinetDateFormatter() -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "dd.MM.yyyy"
    formatter.isLenient = false
    return formatter
}

func voluntaryEndDate(_ startDate: String, durationDays: Int) -> String {
    let formatter = makeCabinetDateFormatter()
    guard let date = formatter.date(from: startDate) else { return "" }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    calendar.locale = Locale(identifier: "en_US_POSIX")
    guard let end = calendar.date(byAdding: .day, value: durationDays, to: date) else { return "" }
    return formatter.string(from: end)
}

func voluntaryStartDateMillis(_ date: String) -> Int64? {
    guard let parsed = makeCabinetDateFormatter().date(from: date) else { return nil }
    return Int64((parsed.timeIntervalSince1970 * 1000).rounded())
}

/// Григорианский календарь в поясе Москвы: дата блокировки не должна
/// уезжать на сутки из-за UTC-полуночи или пояса устройства.
func cabinetCivilCalendar(_ timeZone: TimeZone = moscowTimeZone()) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    calendar.locale = Locale(identifier: "en_US_POSIX")
    return calendar
}

/// dd.MM.yyyy как полночь в поясе календаря, без перевода через UTC.
func dateFromCabinetDay(_ raw: String, calendar: Calendar = cabinetCivilCalendar()) -> Date? {
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = "dd.MM.yyyy"
    formatter.isLenient = false
    return formatter.date(from: raw)
}

func cabinetDayString(_ date: Date, calendar: Calendar = cabinetCivilCalendar()) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%02d.%02d.%04d", parts.day ?? 1, parts.month ?? 1, parts.year ?? 2000)
}

/// yyyy-MM-dd как полночь в поясе календаря.
func dateFromIsoDay(_ raw: String, calendar: Calendar = cabinetCivilCalendar()) -> Date? {
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = "yyyy-MM-dd"
    formatter.isLenient = false
    return formatter.date(from: raw)
}

func isoDayString(_ date: Date, calendar: Calendar = cabinetCivilCalendar()) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
}

let voluntaryMinDuration = 7
let voluntaryMaxDuration = 31
private let voluntaryDayMillis: Int64 = 86_400_000
private let voluntaryMaxStartOffsetDays: Int64 = 10

func voluntaryDurationAllowed(_ days: Int) -> Bool {
    (voluntaryMinDuration...voluntaryMaxDuration).contains(days)
}

/// Кабинет принимает начало блокировки с завтрашнего дня и не позже чем через 10 дней.
func voluntaryStartDateAllowed(
    _ startDate: String,
    today: Date = Date(),
    calendar input: Calendar = moscowCabinetCalendar()
) -> Bool {
    guard let selected = voluntaryStartDateMillis(startDate) else { return false }
    let calendar = input
    let parts = calendar.dateComponents([.year, .month, .day], from: today)
    guard let year = parts.year, let month = parts.month, let day = parts.day else { return false }
    let label = String(format: "%02d.%02d.%04d", day, month, year)
    guard let todayMillis = voluntaryStartDateMillis(label) else { return false }
    let lower = todayMillis + voluntaryDayMillis
    let upper = todayMillis + voluntaryMaxStartOffsetDays * voluntaryDayMillis
    return selected >= lower && selected <= upper
}

struct CabinetDate: Equatable {
    var day: Int
    var month: Int
    var year: Int
}

private let russianMonths: [String: Int] = [
    "января": 1,
    "февраля": 2,
    "марта": 3,
    "апреля": 4,
    "мая": 5,
    "июня": 6,
    "июля": 7,
    "августа": 8,
    "сентября": 9,
    "октября": 10,
    "ноября": 11,
    "декабря": 12,
]

func parseCabinetDate(_ raw: String?) -> CabinetDate? {
    let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if value.isEmpty { return nil }
    if let match = value.firstMatch(of: #"(\d{4})-(\d{2})-(\d{2})"#) {
        return CabinetDate(
            day: Int(match[3]) ?? 0,
            month: Int(match[2]) ?? 0,
            year: Int(match[1]) ?? 0
        )
    }
    if let match = value.firstMatch(of: #"(\d{1,2})[.\-/](\d{1,2})[.\-/](\d{2,4})"#) {
        return CabinetDate(
            day: Int(match[1]) ?? 0,
            month: Int(match[2]) ?? 0,
            year: normalizeYear(Int(match[3]) ?? 0)
        )
    }
    if let match = value.firstMatch(of: #"(\d{1,2})\s+([А-Яа-яЁё]+)\s+(\d{2,4})"#) {
        let monthName = match[2].lowercased(with: Locale(identifier: "en_US_POSIX"))
        guard let month = russianMonths[monthName] else { return nil }
        return CabinetDate(
            day: Int(match[1]) ?? 0,
            month: month,
            year: normalizeYear(Int(match[3]) ?? 0)
        )
    }
    return nil
}

func normalizeYear(_ year: Int) -> Int {
    year < 100 ? 2000 + year : year
}

func isValidIsoDate(_ value: String) -> Bool {
    guard let match = value.wholeMatch(of: #"^(\d{4})-(\d{2})-(\d{2})$"#) else { return false }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    calendar.locale = Locale(identifier: "en_US_POSIX")
    var components = DateComponents()
    components.calendar = calendar
    components.timeZone = calendar.timeZone
    components.year = Int(match[1])
    components.month = Int(match[2])
    components.day = Int(match[3])
    guard let year = components.year, let month = components.month, let day = components.day,
          (1...12).contains(month), day >= 1
    else { return false }
    components.isLeapMonth = false
    var probe = calendar
    probe.timeZone = TimeZone(secondsFromGMT: 0)!
    guard let date = probe.date(from: components) else { return false }
    let back = probe.dateComponents([.year, .month, .day], from: date)
    return back.year == year && back.month == month && back.day == day
}

/// Период истории отправляем только валидными датами, «От» не позже «До».
func historyPeriodValid(from: String, to: String) -> Bool {
    isValidIsoDate(from) && isValidIsoDate(to) && from <= to
}

/// Границы выбора начала блокировки: с завтрашнего дня и не позже чем через
/// 10 дней (те же, что у datepicker кабинета) — полночь по Москве.
func voluntaryStartDateRange(
    today: Date = Date(),
    calendar input: Calendar = moscowCabinetCalendar()
) -> ClosedRange<Date> {
    var calendar = input
    let startOfToday = calendar.startOfDay(for: today)
    let lower = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? startOfToday
    let upper = calendar.date(byAdding: .day, value: Int(voluntaryMaxStartOffsetDays), to: startOfToday) ?? lower
    return min(lower, upper)...max(lower, upper)
}

private extension String {
    func firstMatch(of pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(startIndex..<endIndex, in: self)
        guard let match = regex.firstMatch(in: self, range: range) else { return nil }
        return (0..<match.numberOfRanges).map { index in
            let group = match.range(at: index)
            guard group.location != NSNotFound, let swift = Range(group, in: self) else { return "" }
            return String(self[swift])
        }
    }

    func wholeMatch(of pattern: String) -> [String]? {
        guard let groups = firstMatch(of: pattern) else { return nil }
        return groups[0] == self ? groups : nil
    }
}
