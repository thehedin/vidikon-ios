import Foundation
import SwiftSoup

struct CabinetPage: Equatable {
    var html: String
    var url: String
}

/// 200 без Location: шлюз уводит meta-refresh на свою https-страницу.
func paymentGatewayRefreshURL(_ html: String, base: URL) -> URL? {
    guard let doc = Soup.parse(html) else { return nil }
    guard let meta = doc.sel("meta[http-equiv]").first(where: {
        $0.attrText("http-equiv").caseInsensitiveCompare("refresh") == .orderedSame
    }) else { return nil }
    let content = meta.attrText("content")
    guard let raw = content.firstGroup(#"(?i)url\s*=\s*(.+)$"#) else { return nil }
    var candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if candidate.hasSuffix(";") { candidate.removeLast() }
    candidate = candidate.trimmingCharacters(in: CharacterSet(charactersIn: "'\" "))
    return resolveRedirect(location: candidate, base: base)
}

func csrfFrom(_ html: String) -> String? {
    guard let doc = Soup.parse(html) else { return nil }
    let nodes = (try? doc.getElementsByAttributeValue("name", "YII_CSRF_TOKEN")) ?? Elements()
    guard let value = nodes.first()?.attrText("value").trimmingCharacters(in: .whitespacesAndNewlines),
          !value.isEmpty
    else { return nil }
    return value
}

func normalizeAlert(_ text: String) -> String {
    text.replacingOccurrences(of: "×", with: "")
        .replacingOccurrences(of: "\u{00a0}", with: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
}

func errorText(_ html: String) -> String? {
    guard let doc = Soup.parse(html) else { return nil }
    for selector in [".alert-error", ".error", ".errorSummary"] {
        let text = normalizeAlert(doc.first(selector)?.textValue() ?? "")
        if !text.isEmpty { return text }
    }
    // .page-message бывает и успехом: берём только явный отказ.
    let banner = normalizeAlert(doc.first(".page-message")?.textValue() ?? "")
    if !banner.isEmpty {
        let lower = banner.lowercased()
        let failed = ["ошиб", "неверн", "не удалось", "нельзя", "отклон", "запрещ"]
        let succeeded = ["успеш", "запланирован", "изменен", "изменён"]
        if failed.contains(where: { lower.contains($0) }) && !succeeded.contains(where: { lower.contains($0) }) {
            return banner
        }
    }
    return nil
}

func messageFrom(_ html: String) -> String? {
    guard let doc = Soup.parse(html) else { return nil }
    let node = doc.first(".page-message") ?? doc.first(".errorSummary")
    let text = node?.textValue().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return text.isEmpty ? nil : text
}

func hasCaptcha(_ html: String) -> Bool {
    guard let doc = Soup.parse(html) else { return false }
    if doc.first(".h-captcha") != nil { return true }
    if let keyed = try? doc.getElementsByAttribute("data-sitekey"), !keyed.array().isEmpty {
        return true
    }
    let all = (try? doc.getAllElements())?.array() ?? []
    return all.contains { $0.ownClassName().range(of: "hcaptcha", options: .caseInsensitive) != nil }
}

func looksLikeLogin(_ page: CabinetPage) -> Bool {
    if page.url.contains("site/login") { return true }
    guard let doc = Soup.parse(page.html) else { return false }
    let nodes = (try? doc.getElementsByAttributeValue("name", "LoginForm[login]")) ?? Elements()
    return !nodes.array().isEmpty
}

func looksLikePasswordChange(_ page: CabinetPage) -> Bool {
    if page.url.contains("password/index")
        || page.url.contains("password/change")
        || page.url.contains("password/settings") {
        return true
    }
    guard let doc = Soup.parse(page.html) else { return false }
    let nodes = (try? doc.getElementsByAttributeValue("name", "newpass")) ?? Elements()
    return !nodes.array().isEmpty
}

private let notPerformed = try! NSRegularExpression(
    pattern: #"\bне\s+(?:(?:был|была|было|были|будет|может\s+быть)\s+)?провед"#,
    options: [.caseInsensitive]
)
private let performedNotDone = try! NSRegularExpression(
    pattern: #"\bпровед\S*\s+не\s+(?:был|была|было|были)\b"#,
    options: [.caseInsensitive]
)
private let promisedNotConfirmed = try! NSRegularExpression(
    pattern: #"\b(?:будет|будут|может|могут|должен|должна|должно|проводится|планируется)\b"#,
    options: [.caseInsensitive]
)
private let promisedSuccessPattern = try! NSRegularExpression(
    pattern: #"Обещанн[а-яё]*\s+плат[её]ж\s+успешно\s+провед[её]н"#,
    options: [.caseInsensitive]
)

private func regexHits(_ regex: NSRegularExpression, _ text: String) -> Bool {
    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    return regex.firstMatch(in: text, range: range) != nil
}

func promisedPaymentRejected(_ html: String) -> Bool {
    guard let doc = Soup.parse(html) else { return false }
    let alerts = doc.sel(".alert-error, .alert, .error, .errorSummary, .page-message")
    if alerts.contains(where: { element in
        element.ownClassName().split(whereSeparator: \.isWhitespace).contains { token in
            token == "alert-error" || token == "error" || token == "errorSummary"
        }
    }) {
        return true
    }
    return alerts.contains { alert in
        let text = normalizeAlert(alert.textValue())
        return !text.isEmpty && (regexHits(notPerformed, text) || regexHits(performedNotDone, text))
    }
}

/// Явный отказ кабинета важнее любой положительной эвристики.
func cabinetExplicitRefusal(_ html: String) -> Bool {
    let text = normalizeAlert(Soup.parse(html)?.textValue() ?? html).lowercased()
    return text.contains("не запланирован")
        || text.contains("не выполнен")
        || text.contains("создана не была")
}

func promisedHistoryConfirmed(_ html: String) -> Bool {
    guard let doc = Soup.parse(html) else { return false }
    let text = normalizeAlert(doc.textValue()).lowercased()
    if text.contains("история обещанных") { return true }
    if doc.first("table") != nil { return true }
    return doc.sel(".alert-success, .alert, .page-message").contains { alert in
        let alertText = normalizeAlert(alert.textValue()).lowercased()
        return alertText.contains("успешн") || alertText.contains("провед")
    }
}

func promisedPaymentSucceeded(_ html: String, url: String) -> Bool {
    if cabinetExplicitRefusal(html) { return false }
    if promisedPaymentRejected(html) { return false }
    if url.range(of: "payment/promisedhistory", options: .caseInsensitive) != nil {
        // Переход в историю сам по себе не доказывает успех: нужен
        // подтверждающий маркер, а форма или ошибка означают отказ.
        if Soup.parse(html)?.first("#params_2_sum") != nil { return false }
        if errorText(html) != nil { return false }
        return promisedHistoryConfirmed(html)
    }
    guard let doc = Soup.parse(html) else { return false }
    return doc.sel(".alert-success, .alert, .page-message").contains { alert in
        let alertText = normalizeAlert(alert.textValue())
        if alertText.isEmpty { return false }
        if regexHits(notPerformed, alertText) || regexHits(performedNotDone, alertText) { return false }
        if regexHits(promisedNotConfirmed, alertText) { return false }
        let classes = alert.ownClassName().split(whereSeparator: \.isWhitespace).map(String.init)
        let explicitSuccess = classes.contains("alert-success")
            || alertText.range(of: "успешно", options: .caseInsensitive) != nil
        return regexHits(promisedSuccessPattern, alertText)
            || (explicitSuccess
                && alertText.range(of: "плат", options: .caseInsensitive) != nil
                && alertText.range(of: "провед", options: .caseInsensitive) != nil)
    }
}

func paymentRejection(_ html: String) -> String? {
    guard let doc = Soup.parse(html) else { return nil }
    for selector in [".alert-error", ".errorSummary", ".error"] {
        let text = normalizeAlert(doc.first(selector)?.textValue() ?? "")
        if !text.isEmpty { return text }
    }
    if doc.first("#params_2_sum") != nil || doc.first("#params_2_agrmid") != nil {
        return "Кабинет не принял параметры оплаты"
    }
    return nil
}

func promisedErrorMessage(_ html: String) -> String {
    guard let doc = Soup.parse(html) else {
        return "Не удалось загрузить форму обещанного платежа"
    }
    if let error = errorText(html) { return error }
    let alert = doc.sel(".alert")
        .map { normalizeAlert($0.textValue()) }
        .first { !$0.isEmpty }
    return alert ?? "Не удалось загрузить форму обещанного платежа"
}

func parsePaymentForm(_ html: String) -> PaymentFormInfo? {
    guard let doc = Soup.parse(html) else { return nil }
    let agrmid = doc.first("#params_2_agrmid")?.attrText("value")
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if agrmid.isEmpty { return nil }
    let agreement = doc.first("#locationsList option[selected]")?.textValue()
        .trimmingCharacters(in: .whitespacesAndNewlines)
    let selected = (agreement?.isEmpty == false) ? agreement : selectedOptionText(doc, "#locationsList")
    let sum = doc.first("#params_2_sum")?.attrText("value")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    let minMatch = html.firstGroup(#"minAmount\s*=\s*(\d+(?:[.,]\d+)?)"#)
    let parsedMin = minMatch.map { Double($0.replacingOccurrences(of: ",", with: ".")) } ?? nil
    return PaymentFormInfo(
        agreement: (selected?.isEmpty == false ? selected : nil) ?? agrmid,
        agrmid: agrmid,
        csrf: csrfFrom(html),
        sum: sum?.isEmpty == false ? sum : nil,
        minAmount: parsedMin ?? 10
    )
}

func parsePromisedInfo(_ html: String) -> PromisedPaymentInfo? {
    guard let doc = Soup.parse(html) else { return nil }
    guard let form = doc.first("form[action*='payment/promised']") ?? formContaining(doc, actionPart: "payment/promised")
    else { return nil }
    let agrmid = form.first("#params_1_agrmid")?.attrText("value")
        .trimmingCharacters(in: .whitespacesAndNewlines)
        ?? hiddenInput(doc, name: "params[1][agrmid]")
        ?? ""
    if agrmid.isEmpty { return nil }
    let agreement = doc.first("#locationsList option[selected]")?.textValue()
        .trimmingCharacters(in: .whitespacesAndNewlines)
    let selected = (agreement?.isEmpty == false) ? agreement : selectedOptionText(doc, "#locationsList")
    let feeMatch = html.firstGroup(#"fee\s*=\s*(\d+(?:[.,]\d+)?)"#)
    return PromisedPaymentInfo(
        agreement: (selected?.isEmpty == false ? selected : nil) ?? agrmid,
        agrmid: agrmid,
        csrf: csrfFrom(html),
        validUntil: fieldValue(doc, "Срок действия платежа"),
        minAmount: fieldValue(doc, "Минимальная сумма платежа"),
        maxAmount: fieldValue(doc, "Максимальная сумма платежа"),
        recommendedAmount: fieldValue(doc, "Рекомендуемый"),
        fee: feeMatch.flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
    )
}

func parseVoluntaryBlockForm(_ html: String) -> VoluntaryBlockForm? {
    guard let doc = Soup.parse(html) else { return nil }
    let agrmid = hiddenInput(doc, name: "params[1][agrmid]")
        ?? optionValue(doc, select: "#locationsList", selectedOnly: true)
    let vgid = hiddenInput(doc, name: "params[1][vgid]")
        ?? optionValue(doc, select: "#locationvg_id", selectedOnly: true)
    guard let agrmid, agrmid != "0", let vgid, vgid != "0" else { return nil }
    if doc.first("#setDateTo") == nil && doc.first("#params_2_dtfrom") == nil { return nil }
    let text = doc.textValue().replacingOccurrences(of: "\u{00a0}", with: " ")
    let agreement = selectedOptionText(doc, "#locationsList")
    let account = selectedOptionText(doc, "#locationvg_id")
    var scheduled: [ScheduledBlock] = []
    let table = scheduledTable(doc)
    for row in table?.sel("tbody tr") ?? [] {
        let cells = row.sel("td")
        if cells.isEmpty || cells.contains(where: { $0.has("colspan") }) { continue }
        let values = cells.map { $0.textValue().trimmingCharacters(in: .whitespacesAndNewlines) }
        if values.allSatisfy(\.isEmpty) { continue }
        scheduled.append(ScheduledBlock(
            account: values.indices.contains(0) ? values[0] : nil,
            from: values.indices.contains(1) ? values[1] : nil,
            to: values.indices.contains(2) ? values[2] : nil,
            state: values.indices.contains(3) ? values[3] : nil
        ))
    }
    return VoluntaryBlockForm(
        agreement: agreement,
        agrmid: agrmid,
        account: account,
        vgid: vgid,
        available: text.firstGroup(#"Доступно\s+блокировок:\s*(\d+)"#),
        period: text.firstGroup(#"От\s*\d+\s*до\s*\d+\s*дней"#, group: 0),
        note: text.firstGroup(#"Услугу можно подключить при отсутствии финансовой блокировки"#, group: 0),
        csrf: csrfFrom(html),
        startDate: {
            let value = doc.first("#params_2_dtfrom")?.attrText("value")
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return value.isEmpty ? nil : value
        }(),
        scheduled: scheduled
    )
}

private let voluntaryNegation = try! NSRegularExpression(
    pattern: #"\bне\s+(?:(?:была|было|будет|может\s+быть)\s+)?(?:создана|назначена|запланирована)|\bне\s+удалось\s+(?:создать|назначить|запланировать)"#,
    options: [.caseInsensitive]
)
private let voluntaryFuture = try! NSRegularExpression(
    pattern: #"\b(?:будет|будут|может|могут|должна|должен|должно|возможно)\b|\bпланируется\b"#,
    options: [.caseInsensitive]
)
private let voluntaryPatterns = [
    try! NSRegularExpression(
        pattern: #"Блокировка(?:\s+\S+){0,4}\s+(?:успешно\s+)?(?:создана|назначена|запланирована)"#,
        options: [.caseInsensitive]
    ),
    try! NSRegularExpression(
        pattern: #"(?:успешно\s+)?(?:создана|назначена|запланирована)\s+блокировка"#,
        options: [.caseInsensitive]
    ),
]

func voluntaryBlockSuccessMessage(_ html: String) -> String? {
    if cabinetExplicitRefusal(html) { return nil }
    guard let doc = Soup.parse(html) else { return nil }
    let text = doc.textValue().replacingOccurrences(of: "\u{00a0}", with: " ")
    let ns = text as NSString
    let full = NSRange(location: 0, length: ns.length)
    for pattern in voluntaryPatterns {
        guard let match = pattern.firstMatch(in: text, range: full), match.range.location != NSNotFound else {
            continue
        }
        let context = sentenceAround(text, matchStart: match.range.location, matchEnd: match.range.location + match.range.length - 1)
        if regexHits(voluntaryNegation, context) || regexHits(voluntaryFuture, context) { continue }
        return ns.substring(with: match.range)
    }
    return nil
}

func parseVoluntaryBlockPreview(_ html: String) -> VoluntaryBlockPreview? {
    guard let doc = Soup.parse(html) else { return nil }
    guard let csrf = hiddenInput(doc, name: "YII_CSRF_TOKEN") else { return nil }
    let step = hiddenInput(doc, name: "step")
    if step != "3" && !doc.textValue().contains("Подтвердить активацию блокировки") { return nil }
    let values = doc.sel(".panel-form-item-value strong").map {
        $0.textValue().trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return VoluntaryBlockPreview(
        agreement: values.indices.contains(0) ? values[0] : nil,
        account: values.indices.contains(1) ? values[1] : nil,
        from: hiddenInput(doc, name: "params[2][dtfrom]") ?? values.dropFirst(2).first,
        to: hiddenInput(doc, name: "params[2][dtto]") ?? (values.indices.contains(3) ? values[3] : nil),
        csrf: csrf,
        agrmid: hiddenInput(doc, name: "params[1][agrmid]"),
        vgid: hiddenInput(doc, name: "params[1][vgid]"),
        duration: hiddenInput(doc, name: "params[2][duration]"),
        done: hiddenInput(doc, name: "params[3][done]")
    )
}

func parseBalance(_ html: String) -> BalanceResponse? {
    guard let doc = Soup.parse(html) else { return nil }
    guard let node = doc.first(".balance-home")
            ?? doc.first(".content-balance .balance span")
            ?? doc.first(".content-balance .balance")
            ?? doc.first(".balance")
    else {
        return nil
    }
    let raw = node.textValue().replacingOccurrences(of: "\u{00a0}", with: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    if raw.isEmpty { return nil }
    guard let match = raw.firstGroups(#"^(-?[\d\s.,]+)\s*(\S.*)?$"#) else {
        return BalanceResponse(balance: raw)
    }
    let balance = match.count > 1 ? match[1].trimmingCharacters(in: .whitespacesAndNewlines) : raw
    let currency = match.count > 2 ? match[2].trimmingCharacters(in: .whitespacesAndNewlines) : ""
    return BalanceResponse(balance: balance, currency: currency.isEmpty ? nil : currency)
}

struct BalanceBlockParse: Equatable {
    var blocked: Bool
    /// Сумма, если строка кабинета сама называет недостачу. Иначе nil.
    var statedAmount: Double?
}

func cabinetVisibleText(_ htmlOrText: String) -> String {
    let parsed = Soup.parse(htmlOrText)?.textValue() ?? htmlOrText
    return parsed.replacingOccurrences(of: "\u{00a0}", with: " ")
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Строка статуса на «Мои аккаунты»: «Заблокирована из-за баланса».
/// Добровольная и административная блокировки — другие состояния кабинета.
func isBalanceBlockedLine(_ raw: String?) -> Bool {
    let text = cabinetVisibleText(raw ?? "").lowercased()
    if text.isEmpty { return false }
    if text.contains("добровольн") { return false }
    if text.contains("административ") { return false }
    if text.contains("заблокирована из-за баланса") { return true }
    if text.contains("заблокирован из-за баланса") { return true }
    if text.contains("блокировка по балансу") { return true }
    return text.contains("заблокир") && text.contains("баланс")
}

func isVoluntaryBlockLine(_ raw: String?) -> Bool {
    cabinetVisibleText(raw ?? "").lowercased().contains("добровольн")
}

/// Административное отключение: кабинет пишет статус «Отключена» / «Отключено»
/// и причину не показывает. Старые формулировки с «административ» тоже считаем
/// этим состоянием. Блокировка из‑за баланса сюда не входит.
func isAdministrativeBlockLine(_ raw: String?) -> Bool {
    if isBalanceBlockedLine(raw) { return false }
    let text = cabinetVisibleText(raw ?? "")
        .lowercased()
        .replacingOccurrences(of: "ё", with: "е")
    if text.isEmpty { return false }
    if text.contains("добровольн") { return false }
    if text.contains("административ") || text.contains("админ") { return true }
    return text.contains("отключен")
}

func accountsAdministrativelyDisabled(_ accounts: [ServiceAccount]) -> Bool {
    if accountsBalanceBlocked(accounts) { return false }
    return accounts.contains { isAdministrativeBlockLine($0.status) }
}

let adminBlockHomeNotice = "Учётная запись заблокирована"
let adminBlockResumePrefix = "Для возобновления услуг"
let adminBlockCallWord = "звоните"
let adminBlockResumeHint = "\(adminBlockResumePrefix) \(adminBlockCallWord)"
let adminBlockPhoneNumber = "+74912709709"
let adminBlockPhoneURL = "tel:+74912709709"

func adminBlockHomeVisible(accounts: [ServiceAccount], snapshot: Bool = false) -> Bool {
    if snapshot { return false }
    return accountsAdministrativelyDisabled(accounts)
}

/// Прогноз следующего списания скрыт и при блокировке по балансу,
/// и при административном отключении.
func homeChargeForecastVisible(
    balanceBlocked: Bool,
    adminDisabled: Bool,
    showForecast: Bool
) -> Bool {
    showForecast && !balanceBlocked && !adminDisabled
}

/// Достаёт сумму только если строка блокировки сама её называет.
func parseBalanceBlockAmount(from raw: String?) -> Double? {
    guard isBalanceBlockedLine(raw) else { return nil }
    let text = cabinetVisibleText(raw ?? "")
    let patterns = [
        #"(?i)пополн\w*\s+сч[её]т\s+за\s+(-?[\d\s]+(?:[.,]\d{1,2})?)"#,
        #"(?i)пополн\w*\s+сч[её]т\s+на\s+(-?[\d\s]+(?:[.,]\d{1,2})?)"#,
        #"(?i)необходимо\s+пополн\w*[^\d]{0,40}(-?[\d\s]+(?:[.,]\d{1,2})?)"#,
        #"(?i)недоста[^\d]{0,40}(-?[\d\s]+(?:[.,]\d{1,2})?)"#,
    ]
    for pattern in patterns {
        guard let match = text.firstGroup(pattern),
              let value = parseMoney(match),
              value > 0
        else { continue }
        return value
    }
    return nil
}

func parseBalanceBlock(_ htmlOrText: String) -> BalanceBlockParse {
    BalanceBlockParse(
        blocked: isBalanceBlockedLine(htmlOrText),
        statedAmount: parseBalanceBlockAmount(from: htmlOrText)
    )
}

func accountsBalanceBlocked(_ accounts: [ServiceAccount]) -> Bool {
    accounts.contains { isBalanceBlockedLine($0.status) }
}

/// Недостача до абонплаты: аренда из кабинета минус текущий баланс.
/// Полный тариф и сам баланс сюда не подставляются.
func balanceResumeShortfall(balance: String?, accounts: [ServiceAccount]) -> Double? {
    guard let current = parseMoney(balance) else { return nil }
    let rent = accounts.compactMap { parseMoney($0.rent) }.filter { $0 > 0 }.reduce(0, +)
    guard rent > 0 else { return nil }
    let missing = rent - current
    guard missing > 0.005 else { return nil }
    return (missing * 100).rounded() / 100
}

/// Сначала сумма из строки кабинета, иначе недостача по балансу и абонплате.
func resolvedBalanceBlockAmount(
    line: String?,
    balance: String?,
    accounts: [ServiceAccount]
) -> Double? {
    if let stated = parseBalanceBlockAmount(from: line) { return stated }
    for account in accounts {
        if let stated = parseBalanceBlockAmount(from: account.status) { return stated }
    }
    guard accountsBalanceBlocked(accounts) || isBalanceBlockedLine(line) else { return nil }
    return balanceResumeShortfall(balance: balance, accounts: accounts)
}

func balanceBlockAmountLabel(_ value: Double) -> String {
    let rounded = (value * 100).rounded() / 100.0
    if rounded.truncatingRemainder(dividingBy: 1) == 0 {
        return String(Int64(rounded))
    }
    return String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), rounded)
        .replacingOccurrences(of: ".", with: ",")
}

func balanceBlockHomeNotice(amount: Double) -> String {
    "Блокировка по балансу, необходимо пополнить счет на \(balanceBlockAmountLabel(amount)) рублей для возобновления услуг"
}

/// Текст уведомления 1-го числа: сумма та же, что на карточке Home.
func balanceBlockNoticeText(amount: Double) -> String {
    "Услуги заблокированы необходимо пополнить счёт на \(balanceBlockAmountLabel(amount)) рублей"
}

func validAgreementId(_ raw: String?) -> String? {
    guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
          !value.isEmpty, value != "0", value.allSatisfy(\.isNumber)
    else { return nil }
    return value
}

struct AccountMeta {
    var agrmid: String?
    var url: String?
    var crf: String?
}

func parseAccountMeta(_ html: String) -> AccountMeta {
    guard let node = Soup.parse(html)?.first("a.show-vgroups") else {
        return AccountMeta(agrmid: nil, url: nil, crf: nil)
    }
    let id = node.attrText("id")
    let raw: String?
    if id.contains("-") {
        raw = String(id.split(separator: "-").last ?? "")
    } else {
        raw = id
    }
    let url = node.attrText("url")
    let crf = node.attrText("crf")
    return AccountMeta(
        agrmid: validAgreementId(raw),
        url: url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : url,
        crf: crf.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : crf
    )
}

func parseVgroups(_ payload: String) throws -> [ServiceAccount] {
    guard let data = payload.data(using: .utf8),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
        // Некорректный JSON нельзя выдавать за «услуг нет»: экран покажет
        // пустой баланс и сломает тариф/блокировку.
        throw CabinetFailure(message: "Не удалось разобрать список услуг")
    }
    guard let body = root["body"] as? [Any] else {
        // Ответ без body не считаем пустым списком услуг: это неполный/битый ответ.
        if root["error"] != nil {
            throw CabinetFailure(message: "Кабинет не отдал список услуг")
        }
        throw CabinetFailure(message: "Сервер вернул неполные данные услуг")
    }
    return body.compactMap { element in
        guard let row = element as? [String: Any] else { return nil }
        return ServiceAccount(
            login: jsonFlexibleString(row["login"], nested: "login"),
            tariff: jsonString(row["tarifdescr"]).flatMap { html in
                let text = Soup.parse(html)?.textValue().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return text.isEmpty ? nil : text
            },
            rent: jsonString(row["rent"]),
            status: jsonFlexibleString(row["state"], nested: "state"),
            address: jsonString(row["address"])
        )
    }
}

private let paymentColumns: [String: String] = [
    "Дата": "date",
    "Запрошен": "date",
    "Номер платежа": "payment_id",
    "Договор": "contract",
    "Состояние": "status",
    "Статус": "status",
    "Способ платежа": "method",
    "Сумма": "amount",
    "Срок действия платежа": "validUntil",
    "Комиссия": "fee",
    "Кто оформил": "operator",
]

func parsePayments(_ html: String) throws -> [Payment] {
    // Страница 200 без таблицы истории — сбой выдачи кабинета, а не пустой
    // список платежей: пустой успех скрывал бы ошибку от пользователя.
    guard let table = Soup.parse(html)?.first("table.panel-grid.panel-grid-statistics") else {
        throw CabinetFailure(message: errorText(html) ?? "Не удалось загрузить историю платежей")
    }
    let headers = table.sel("thead th").map {
        $0.textValue().replacingOccurrences(of: "\u{00a0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var result: [Payment] = []
    for row in table.sel("tbody tr") {
        let cells = row.sel("td")
        if cells.isEmpty || cells.contains(where: { $0.has("colspan") }) { continue }
        let values = cells.map { $0.textValue().trimmingCharacters(in: .whitespacesAndNewlines) }
        if values.allSatisfy(\.isEmpty) { continue }
        var normalized: [String: String] = [:]
        for (index, header) in headers.enumerated() {
            guard let key = paymentColumns[header] else { continue }
            normalized[key] = index < values.count ? values[index] : ""
        }
        if normalized.isEmpty { continue }
        result.append(Payment(
            date: normalized["date"],
            amount: normalized["amount"],
            status: normalized["status"],
            method: normalized["method"],
            paymentId: normalized["payment_id"],
            contract: normalized["contract"],
            validUntil: normalized["validUntil"],
            fee: normalized["fee"],
            operatorName: normalized["operator"]
        ))
    }
    return result
}

func parseProfile(_ html: String) -> ProfileInfo {
    guard let doc = Soup.parse(html) else {
        return ProfileInfo(fio: nil, phone: nil, address: nil, addressDetail: nil)
    }
    var values: [String: String] = [:]
    for row in doc.sel(".panel-form-table") {
        // После снятия двоеточия остаётся пробел («ФИО :» → «ФИО »): без
        // повторного trim подпись не совпала бы с искомой.
        let label = row.first(".panel-form-item-label")?.textValue()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let label, !label.isEmpty, let node = row.first(".panel-form-item-value") else { continue }
        let raw = node.first("a")?.textValue()
            ?? node.first("strong")?.textValue()
            ?? node.textValue()
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty || value == "Добавить" { continue }
        values[label] = value
    }
    let address = splitAddress(values["Адрес регистрации"])
    return ProfileInfo(
        fio: values["ФИО"],
        phone: values["Мобильный телефон"] ?? values["Контактный телефон"],
        address: address.0,
        addressDetail: address.1
    )
}

func parsePasswordForm(
    _ html: String,
    login: String,
    fallbackCsrf: String?
) -> (PasswordChangeForm, PendingChange)? {
    guard let doc = Soup.parse(html) else { return nil }
    let forms = (try? doc.getElementsByTag("form"))?.array() ?? []
    guard let form = forms.first(where: { candidate in
        candidate.attrText("action").contains("password/")
            || !((try? candidate.getElementsByAttributeValue("name", "newpass"))?.array().isEmpty ?? true)
    }) else { return nil }
    func field(_ name: String) -> String? {
        let value = form.sel("input").first { $0.attrText("name") == name }?.attrText("value") ?? ""
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
    let action = form.attrText("action").trimmingCharacters(in: .whitespacesAndNewlines)
    let resolvedAction = action.isEmpty ? "/api.php?r=password/settings" : action
    let csrf = field("YII_CSRF_TOKEN")
        ?? fallbackCsrf?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    guard let csrf else { return nil }
    let route = field("r")
        ?? resolvedAction.firstGroup(#"[?&]r=([^&]+)"#)
        ?? "password/settings"
    let submitValue = field("yt0") ?? "Сменить"
    let fields = form.sel("input").map { $0.attrText("name") }.filter { !$0.isEmpty }.unique()
    let requirements = doc.first(".page-message")?.textValue()
        .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    let ui = PasswordChangeForm(
        action: resolvedAction,
        csrf: csrf,
        fields: fields,
        requirements: requirements,
        r: route,
        submitName: "yt0",
        submitValue: submitValue
    )
    let pending = PendingChange(
        login: login,
        action: resolvedAction,
        csrf: csrf,
        r: route,
        submitName: "yt0",
        submitValue: submitValue
    )
    return (ui, pending)
}

func fallbackPasswordForm(login: String, csrf: String?) -> (PasswordChangeForm, PendingChange)? {
    guard let token = csrf?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty else { return nil }
    let action = "/api.php?r=password/settings"
    return (
        PasswordChangeForm(
            action: action,
            csrf: token,
            fields: ["pass", "newpass", "newpassconfirm"]
        ),
        PendingChange(
            login: login,
            action: action,
            csrf: token,
            r: "password/settings",
            submitName: "yt0",
            submitValue: "Сменить"
        )
    )
}

func validatePromisedAmount(_ sum: String, info: PromisedPaymentInfo) throws -> String {
    guard let amount = cabinetAmount(sum), let value = parseMoney(sum) else {
        throw CabinetFailure(message: "Неверная сумма платежа")
    }
    if let min = parseMoney(info.minAmount), value < min {
        throw CabinetFailure(message: "Сумма меньше минимальной суммы обещанного платежа")
    }
    if let max = parseMoney(info.maxAmount), value > max {
        throw CabinetFailure(message: "Сумма больше максимальной суммы обещанного платежа")
    }
    return amount
}

private func sentenceAround(_ text: String, matchStart: Int, matchEnd: Int) -> String {
    let ns = text as NSString
    var from = matchStart
    let stops = CharacterSet(charactersIn: ".!?;\n")
    while from > 0 {
        let previous = ns.substring(with: NSRange(location: from - 1, length: 1))
        if previous.unicodeScalars.contains(where: { stops.contains($0) }) { break }
        from -= 1
    }
    var to = matchEnd + 1
    while to < ns.length {
        let current = ns.substring(with: NSRange(location: to, length: 1))
        if current.unicodeScalars.contains(where: { stops.contains($0) }) { break }
        to += 1
    }
    if to < from { return "" }
    return ns.substring(with: NSRange(location: from, length: to - from))
}

private func hiddenInput(_ doc: Document, name: String) -> String? {
    for input in doc.sel("input") {
        let type = input.attrText("type")
        if type.caseInsensitiveCompare("hidden") != .orderedSame { continue }
        if input.attrText("name") != name { continue }
        let value = input.attrText("value").trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty { return value }
    }
    return nil
}

private func fieldValue(_ root: Element, _ label: String) -> String? {
    let row = root.sel(".panel-form-table").first { row in
        row.first(".panel-form-item-label")?.textValue().contains(label) == true
    }
    let text = row?.first(".panel-form-item-value strong")?.textValue()
        .replacingOccurrences(of: "\u{00a0}", with: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return text.isEmpty ? nil : text
}

private func selectedOptionText(_ doc: Document, _ css: String) -> String? {
    if let selected = doc.first("\(css) option[selected]") {
        let text = selected.textValue().trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return text }
    }
    for option in doc.sel("\(css) option") {
        if option.has("selected") {
            let text = option.textValue().trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
        }
    }
    return nil
}

private func optionValue(_ doc: Document, select: String, selectedOnly: Bool) -> String? {
    for option in doc.sel("\(select) option") {
        if selectedOnly && !option.has("selected") { continue }
        let value = option.attrText("value").trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty && value != "0" { return value }
    }
    return nil
}

private func formContaining(_ doc: Document, actionPart: String) -> Element? {
    doc.sel("form").first { $0.attrText("action").contains(actionPart) }
}

private func scheduledTable(_ doc: Document) -> Element? {
    let headings = doc.sel("h4").filter {
        $0.textValue().contains("Запланированные блокировки")
    }
    if let heading = headings.first {
        let sibling = try? heading.nextElementSibling()
        if let table = sibling?.first("table.panel-grid") ?? (sibling?.tag() == "table" ? sibling : nil) {
            if table.ownClassName().contains("panel-grid") || table.tag() == "table" {
                if table.tag() == "table" && table.ownClassName().contains("panel-grid") {
                    return table
                }
            }
        }
        if let table = sibling?.first("table.panel-grid") {
            return table
        }
    }
    return doc.first("h4:contains(Запланированные блокировки) ~ div table.panel-grid")
        ?? doc.first("h4:contains(Запланированные блокировки) + div table.panel-grid")
}

private func splitAddress(_ address: String?) -> (String?, String?) {
    guard let address, !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        return (nil, nil)
    }
    guard let match = address.firstGroups(#"^(.*?,\s*г\.?\s+[^,]+?)\s*,\s*(.+)$"#),
          match.count > 2
    else { return (address, nil) }
    return (match[1].trimmingCharacters(in: .whitespacesAndNewlines), match[2].trimmingCharacters(in: .whitespacesAndNewlines))
}

private func jsonString(_ value: Any?) -> String? {
    if value is NSNull || value == nil { return nil }
    if let text = value as? String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
    if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
        return number.stringValue
    }
    return nil
}

private func jsonFlexibleString(_ value: Any?, nested: String) -> String? {
    if let text = value as? String { return text.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
    if let object = value as? [String: Any] {
        return jsonString(object[nested])
    }
    return nil
}

// MARK: Смена тарифного плана

/// Текст ячеек таблицы тарифа: сайт вставляет неразрывные пробелы (U+00A0),
/// которые SwiftSoup не сворачивает — приводим к обычному тексту, как это
/// делает Jsoup.text() на Android.
func normalizeTariffText(_ raw: String) -> String {
    raw.replacingOccurrences(of: "\u{00a0}", with: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
}

/// step=1: учётные записи активной сессии со ссылками на смену тарифа.
func parseTariffChangeAccounts(_ html: String) -> [TariffChangeAccount] {
    guard let doc = Soup.parse(html) else { return [] }
    var accounts: [TariffChangeAccount] = []
    guard let rows = try? doc.select("tr[class*=tariff-changing-vgroups]") else { return [] }
    for row in rows {
        let classAttr = row.attrText("class")
        guard let vgid = classAttr.firstGroup(#"tariff-changing-vgroups-(\d+)"#) else { continue }
        guard let link = row.first("a[href*=tariffChanging]") else { continue }
        guard let cells = try? row.select("td") else { continue }
        accounts.append(TariffChangeAccount(
            vgid: vgid,
            account: normalizeTariffText(link.textValue()),
            currentTariff: cells.count > 1 ? normalizeTariffText(cells[1].textValue()) : "",
            fee: cells.count > 2 ? normalizeTariffText(cells[2].textValue()) : ""
        ))
    }
    return accounts
}

/// step=2: тарифы, доступные для смены.
func parseTariffOptions(_ html: String) -> [TariffOption] {
    guard let doc = Soup.parse(html) else { return [] }
    var options: [TariffOption] = []
    guard let rows = try? doc.select("tr:has(a[href*=tariffChanging])") else { return [] }
    for row in rows {
        guard let link = row.first("a[href*=tariffChanging]") else { continue }
        let href = link.attrText("href")
        guard let tarid = href.firstGroup(#"tarid(?:%5D|\])=(\d+)"#) else { continue }
        guard let cells = try? row.select("td") else { continue }
        options.append(TariffOption(
            tarid: tarid,
            name: normalizeTariffText(link.textValue()),
            description: cells.count > 1 ? normalizeTariffText(cells[1].textValue()) : "",
            fee: cells.count > 2 ? normalizeTariffText(cells[2].textValue()) : ""
        ))
    }
    return options
}

/// step=3: страница подтверждения — учётная запись, тариф, дата по умолчанию.
func parseTariffChangeInfo(_ html: String) -> TariffChangeInfo? {
    guard let doc = Soup.parse(html) else { return nil }
    let vgid = doc.first("#params_2_vgid")?.attrText("value").trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let tarid = doc.first("#params_3_tarid")?.attrText("value").trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let defaultDate = doc.first("#params_4_changetime")?.attrText("value").trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !vgid.isEmpty, !tarid.isEmpty else { return nil }
    let account = html.firstGroup(#"(?s)Учётная запись:.*?<strong>([^<]+)</strong>"#) ?? ""
    let tariff = html.firstGroup(#"(?s)Выбранный тарифный план:.*?<strong>([^<]+)</strong>"#) ?? ""
    return TariffChangeInfo(
        vgid: vgid,
        tarid: tarid,
        account: account.trimmingCharacters(in: .whitespacesAndNewlines),
        tariff: tariff.trimmingCharacters(in: .whitespacesAndNewlines),
        defaultDate: defaultDate
    )
}

/// Успех смены тарифа: положительный маркер или осторожная эвристика.
/// Отсутствие changeTarBtn само по себе успех не доказывает — так же
/// выглядит пустая или чужая страница. .page-message ошибкой не считаем:
/// в нём бывает и текст успеха.
func tariffChangeSucceeded(_ html: String, url: String) -> Bool {
    if html.contains("changeTarBtn") { return false }
    if parseTariffChangeInfo(html) != nil { return false }
    if errorText(html) != nil { return false }
    if looksLikeLogin(CabinetPage(html: html, url: url)) { return false }
    // Явный отказ важнее положительной эвристики: «не запланирован»
    // содержит «запланирован», а step=1 возвращает тот же список учёток.
    if cabinetExplicitRefusal(html) { return false }
    if tariffChangeUnchangedText(html) { return false }
    if tariffChangeSuccessText(html) { return true }
    // Кабинет после планирования часто возвращает список учёток step=1.
    let onTariffFlow = url.range(of: "tariffChanging", options: .caseInsensitive) != nil
        || html.range(of: "tariffChanging", options: .caseInsensitive) != nil
    if onTariffFlow, !parseTariffChangeAccounts(html).isEmpty { return true }
    return false
}

/// Явное «не изменён» / «не сменён» в сообщении кабинета — не успех.
func tariffChangeUnchangedText(_ html: String) -> Bool {
    guard let doc = Soup.parse(html) else { return false }
    let nodes = doc.sel(".alert-success, .alert, .page-message, .alert-error, .error, .errorSummary")
    if nodes.contains(where: { node in
        let text = normalizeAlert(node.textValue()).lowercased()
        return text.contains("не измен") || text.contains("не смен")
    }) {
        return true
    }
    let body = normalizeAlert(doc.textValue()).lowercased()
    return body.contains("тариф не измен") || body.contains("тариф не смен")
}

private func tariffChangeSuccessText(_ html: String) -> Bool {
    guard let doc = Soup.parse(html) else { return false }
    let nodes = doc.sel(".alert-success, .alert, .page-message")
    return nodes.contains { node in
        let text = normalizeAlert(node.textValue()).lowercased()
        if text.isEmpty { return false }
        if text.contains("не удалось") || text.contains("ошиб") { return false }
        if text.contains("не измен") || text.contains("не смен") { return false }
        if text.contains("не запланирован") || text.contains("не выполнен") { return false }
        let aboutTariff = text.contains("тариф")
        let done = text.contains("запланирован")
            || text.contains("изменен")
            || text.contains("изменён")
            || text.contains("сменен")
            || text.contains("сменён")
            || text.contains("успешн")
        return aboutTariff && done
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }

    func firstGroup(_ pattern: String, group: Int = 1) -> String? {
        firstGroups(pattern).flatMap { groups in
            guard groups.indices.contains(group) else { return nil }
            return groups[group]
        }
    }

    func firstGroups(_ pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(startIndex..<endIndex, in: self)
        guard let match = regex.firstMatch(in: self, range: range) else { return nil }
        return (0..<match.numberOfRanges).map { index in
            let group = match.range(at: index)
            guard group.location != NSNotFound, let swift = Range(group, in: self) else { return "" }
            return String(self[swift])
        }
    }
}

private extension Array where Element == String {
    func unique() -> [String] {
        var seen = Set<String>()
        return filter { seen.insert($0).inserted }
    }
}
