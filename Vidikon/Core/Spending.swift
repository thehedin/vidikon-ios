import Foundation
import SwiftSoup

/// Суммы текущего месяца со страницы «Состояние счёта».
struct InvoiceMonthTotals: Equatable {
    var received: String?
    var spent: String?
}

struct InvoiceChargeOption: Equatable {
    var id: String
    var title: String
}

/// Форма «Расход средств»: договор, учётная запись и период кабинета.
struct InvoiceChargesForm: Equatable {
    var contracts: [InvoiceChargeOption] = []
    var accounts: [InvoiceChargeOption] = []
    var agrmid: String?
    var vgid: String?
    var contractNumber: String?
    var accountName: String?
    var period: SpendMonth?
}

struct InvoiceChargeRow: Equatable {
    var tariff: String
    var fee: String
    var excess: String?
}

struct InvoiceChargesResult: Equatable {
    var rows: [InvoiceChargeRow] = []
}

struct InvoiceChargesPage: Equatable {
    var form: InvoiceChargesForm
    var result: InvoiceChargesResult
}

struct SpendMonth: Equatable {
    var year: Int
    var month: Int
}

let invoiceReceivedPaymentsLabel = "Поступившие платежи в текущем месяце:"
let invoiceCurrentSpendLabel = "Расход в текущем месяце:"
let spendingContractLabel = "Договор:"
let spendingAccountLabel = "Учётная запись:"
let spendingPeriodLabel = "Период:"
let spendingApplyLabel = "Применить"
let spendingTariffHeader = "Тариф"
let spendingFeeHeader = "Абонентская плата"
let spendingExcessHeader = "Превышение"

let cabinetMonthNames: [String] = [
    "Январь", "Февраль", "Март", "Апрель", "Май", "Июнь",
    "Июль", "Август", "Сентябрь", "Октябрь", "Ноябрь", "Декабрь",
]

func normalizeCabinetAmount(_ raw: String?) -> String? {
    let text = (raw ?? "")
        .replacingOccurrences(of: "\u{00a0}", with: " ")
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
}

func invoiceMonthLineText(label: String, value: String?) -> String {
    if let value, !value.isEmpty { return "\(label) \(value)" }
    return label
}

/// Разбор строк «Поступившие платежи…» и «Расход в текущем месяце…».
/// Пустое или отсутствующее значение остаётся nil: сумму не подставляем.
func parseInvoiceMonthTotals(_ html: String) -> InvoiceMonthTotals {
    guard let doc = Soup.parse(html) else {
        return InvoiceMonthTotals(received: nil, spent: nil)
    }
    return InvoiceMonthTotals(
        received: invoiceFormValue(doc, matching: "Поступившие платежи в текущем месяце"),
        spent: invoiceFormValue(doc, matching: "Расход в текущем месяце")
    )
}

func parseInvoiceChargesForm(_ html: String) -> InvoiceChargesForm {
    guard let doc = Soup.parse(html) else { return InvoiceChargesForm() }
    let contracts = selectOptions(doc, "#params_1_agrmid")
    var accounts = selectOptions(doc, "#params_1_vgid")
    let selectedContract = selectedOption(doc, "#params_1_agrmid")
    let selectedAccount = selectedOption(doc, "#params_1_vgid")
    let agrmid = resolvedChargesId(
        selected: selectedContract?.id,
        options: contracts
    )
    if accounts.filter({ $0.id != "0" && !$0.id.isEmpty }).isEmpty,
       let agrmid,
       let nested = parentOfAccounts(html, agrmid: agrmid) {
        accounts = nested
    }
    let vgid = resolvedChargesAccountId(selected: selectedAccount?.id, options: accounts)
    let contractNumber = contracts.first { $0.id == agrmid }?.title
        ?? selectedContract?.title
    let accountName = accounts.first { $0.id == vgid }?.title
        ?? selectedAccount?.title
    return InvoiceChargesForm(
        contracts: contracts,
        accounts: accounts,
        agrmid: agrmid,
        vgid: vgid,
        contractNumber: spendingVisibleContract(contractNumber),
        accountName: spendingVisibleAccount(accountName),
        period: parseSpendMonth(monthFieldValue(html))
    )
}

func parseInvoiceCharges(_ html: String) -> InvoiceChargesResult {
    guard let doc = Soup.parse(html) else { return InvoiceChargesResult() }
    let tables = doc.sel("table")
    guard let table = tables.first(where: { table in
        table.sel("th").contains { $0.textValue().contains(spendingTariffHeader) }
    }) ?? tables.first(where: { $0.ownClassName().contains("panel-grid") }) ?? tables.first else {
        return parseInvoiceChargesByLabel(doc)
    }
    let headers = table.sel("th").map {
        $0.textValue().replacingOccurrences(of: "\u{00a0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var rows: [InvoiceChargeRow] = []
    for row in table.sel("tr") {
        let cells = row.sel("td")
        if cells.isEmpty { continue }
        // Кабинет ставит colspan="1" на ячейку тарифа. Пропускаем только
        // настоящие объединённые ячейки заголовка группы (colspan="3").
        if cells.contains(where: { spendingColspan($0) > 1 }) { continue }
        if row.ownClassName().contains("grid-head") { continue }
        let values = cells.map {
            normalizeCabinetAmount($0.textValue()) ?? ""
        }
        if values.allSatisfy(\.isEmpty) { continue }
        let tariff = labeledCell(headers: headers, values: values, cells: cells, header: spendingTariffHeader)
            ?? (values.indices.contains(0) ? values[0] : "")
        let fee = labeledCell(headers: headers, values: values, cells: cells, header: spendingFeeHeader)
            ?? (values.indices.contains(1) ? values[1] : "")
        let excess = labeledCell(headers: headers, values: values, cells: cells, header: spendingExcessHeader)
            ?? (values.indices.contains(2) ? values[2] : nil)
        if tariff.isEmpty && fee.isEmpty { continue }
        rows.append(InvoiceChargeRow(
            tariff: tariff,
            fee: fee,
            excess: excess?.isEmpty == true ? nil : excess
        ))
    }
    if rows.isEmpty {
        return parseInvoiceChargesByLabel(doc)
    }
    return InvoiceChargesResult(rows: rows)
}

func spendingPeriodSelectionChanged(current: Int, next: Int) -> Bool {
    current != next
}

func spendingContractDisplay(_ form: InvoiceChargesForm) -> String {
    spendingVisibleContract(form.contractNumber) ?? ""
}

func spendingAccountDisplay(_ form: InvoiceChargesForm) -> String {
    spendingVisibleAccount(form.accountName) ?? ""
}

struct SpendingIdentityField: Equatable {
    var label: String
    var value: String
}

/// Договор слева, учётная запись справа — одна строка экрана расхода.
func spendingIdentityFields(_ form: InvoiceChargesForm) -> [SpendingIdentityField] {
    [
        SpendingIdentityField(label: spendingContractLabel, value: spendingContractDisplay(form)),
        SpendingIdentityField(label: spendingAccountLabel, value: spendingAccountDisplay(form)),
    ]
}

func spendingVisibleContract(_ raw: String?) -> String? {
    let text = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty { return nil }
    if text.compare("Все договоры", options: [.caseInsensitive]) == .orderedSame { return nil }
    return text
}

func spendingVisibleAccount(_ raw: String?) -> String? {
    let text = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty { return nil }
    let folded = text.lowercased().replacingOccurrences(of: "ё", with: "е")
    if folded == "все учетные записи" { return nil }
    return text
}

func spendMonthShift(_ value: SpendMonth, by delta: Int) -> SpendMonth {
    var month = value.month + delta
    var year = value.year
    while month < 1 {
        month += 12
        year -= 1
    }
    while month > 12 {
        month -= 12
        year += 1
    }
    return SpendMonth(year: year, month: month)
}

func spendMonthLabel(_ value: SpendMonth) -> String {
    let index = value.month - 1
    let name = cabinetMonthNames.indices.contains(index) ? cabinetMonthNames[index] : ""
    if name.isEmpty { return "\(value.year)" }
    return "\(name) \(value.year)"
}

func spendMonthPeriodValue(_ value: SpendMonth) -> String {
    String(format: "%04d-%02d-01", value.year, value.month)
}

func parseSpendMonth(_ raw: String?) -> SpendMonth? {
    let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if value.isEmpty { return nil }
    if let match = firstSpendGroups(value, #"^(\d{4})-(\d{2})(?:-(\d{2}))?$"#),
       match.count > 2,
       let year = Int(match[1]),
       let month = Int(match[2]),
       (1...12).contains(month) {
        return SpendMonth(year: year, month: month)
    }
    return nil
}

func currentSpendMonth(now: Date = Date(), calendar: Calendar = moscowCabinetCalendar()) -> SpendMonth {
    let parts = calendar.dateComponents([.year, .month], from: now)
    return SpendMonth(year: parts.year ?? 2027, month: parts.month ?? 1)
}

func invoiceChargesApplyItems(agrmid: String, vgid: String, period: String) -> [URLQueryItem] {
    [
        URLQueryItem(name: "step", value: "1"),
        URLQueryItem(name: "params[1][agrmid]", value: agrmid),
        URLQueryItem(name: "params[1][vgid]", value: vgid),
        URLQueryItem(name: "params[1][period]", value: period),
        URLQueryItem(name: "yt0", value: spendingApplyLabel),
    ]
}

private func invoiceFormValue(_ doc: Document, matching label: String) -> String? {
    for row in doc.sel(".panel-form-table") {
        let rawLabel = row.first(".panel-form-item-label")?.textValue() ?? ""
        let normalized = rawLabel
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized.contains(label) else { continue }
        let node = row.first(".panel-form-item-value")
        let raw = node?.first("strong")?.textValue() ?? node?.textValue()
        return normalizeCabinetAmount(raw)
    }
    return nil
}

private func selectOptions(_ doc: Document, _ css: String) -> [InvoiceChargeOption] {
    doc.sel("\(css) option").compactMap { option in
        let id = option.attrText("value").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = option.textValue()
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if id.isEmpty && title.isEmpty { return nil }
        return InvoiceChargeOption(id: id, title: title)
    }
}

private func selectedOption(_ doc: Document, _ css: String) -> InvoiceChargeOption? {
    if let selected = doc.first("\(css) option[selected]") {
        return InvoiceChargeOption(
            id: selected.attrText("value").trimmingCharacters(in: .whitespacesAndNewlines),
            title: selected.textValue().trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
    for option in doc.sel("\(css) option") where option.has("selected") {
        return InvoiceChargeOption(
            id: option.attrText("value").trimmingCharacters(in: .whitespacesAndNewlines),
            title: option.textValue().trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
    return nil
}

private func resolvedChargesId(selected: String?, options: [InvoiceChargeOption]) -> String? {
    if let selected, !selected.isEmpty, selected != "0" { return selected }
    return options.first { !$0.id.isEmpty && $0.id != "0" }?.id
}

private func resolvedChargesAccountId(selected: String?, options: [InvoiceChargeOption]) -> String? {
    if let match = options.first(where: { !$0.id.isEmpty && $0.id != "0" }) {
        return match.id
    }
    if let selected, !selected.isEmpty { return selected }
    return options.first?.id
}

private func monthFieldValue(_ html: String) -> String? {
    firstSpendGroup(html, #"MonthField\([\s\S]*?"value"\s*:\s*"(\d{4}-\d{2}-\d{2})""#)
        ?? firstSpendGroup(html, #""value"\s*:\s*"(\d{4}-\d{2}-01)""#)
}

private func parentOfAccounts(_ html: String, agrmid: String) -> [InvoiceChargeOption]? {
    guard let json = parentOfJSON(html),
          let data = json.data(using: .utf8),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return nil }
    let options = (root["options"] as? [String: Any]) ?? root
    guard let group = options[agrmid] as? [String: Any] else { return nil }
    let keys = group.keys.sorted { lhs, rhs in
        if lhs == "0" { return true }
        if rhs == "0" { return false }
        return lhs < rhs
    }
    return keys.compactMap { key in
        guard let title = group[key] as? String else { return nil }
        return InvoiceChargeOption(id: key, title: title)
    }
}

private func parentOfJSON(_ html: String) -> String? {
    guard let start = html.range(of: "new ParentOf(") else { return nil }
    let from = start.upperBound
    guard from < html.endIndex, html[from] == "{" else { return nil }
    var depth = 0
    var index = from
    while index < html.endIndex {
        let ch = html[index]
        if ch == "{" { depth += 1 }
        if ch == "}" {
            depth -= 1
            if depth == 0 {
                return String(html[from...index])
            }
        }
        index = html.index(after: index)
    }
    return nil
}

private func spendingColspan(_ cell: Element) -> Int {
    let raw = cell.attrText("colspan").trimmingCharacters(in: .whitespacesAndNewlines)
    return Int(raw) ?? 1
}

private func parseInvoiceChargesByLabel(_ doc: Document) -> InvoiceChargesResult {
    var rows: [InvoiceChargeRow] = []
    for row in doc.sel("tr") {
        let tariff = normalizeCabinetAmount(row.first("td[data-label='Тариф']")?.textValue())
        let fee = normalizeCabinetAmount(row.first("td[data-label='Абонентская плата']")?.textValue())
        let excess = normalizeCabinetAmount(row.first("td[data-label='Превышение']")?.textValue())
        guard let tariff, let fee, !tariff.isEmpty, !fee.isEmpty else { continue }
        rows.append(InvoiceChargeRow(tariff: tariff, fee: fee, excess: excess))
    }
    return InvoiceChargesResult(rows: rows)
}

private func labeledCell(
    headers: [String],
    values: [String],
    cells: [Element],
    header: String
) -> String? {
    if let index = headers.firstIndex(of: header), values.indices.contains(index) {
        return values[index]
    }
    if let cell = cells.first(where: { $0.attrText("data-label") == header }) {
        return normalizeCabinetAmount(cell.textValue())
    }
    return nil
}

private func firstSpendGroup(_ text: String, _ pattern: String) -> String? {
    firstSpendGroups(text, pattern).flatMap { groups in
        groups.indices.contains(1) ? groups[1] : nil
    }
}

private func firstSpendGroups(_ text: String, _ pattern: String) -> [String]? {
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
        return nil
    }
    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    guard let match = regex.firstMatch(in: text, range: range) else { return nil }
    return (0..<match.numberOfRanges).map { index in
        let group = match.range(at: index)
        guard group.location != NSNotFound, let swift = Range(group, in: text) else { return "" }
        return String(text[swift])
    }
}
