import Foundation
import SwiftSoup

let availableInternetPagePath = "/api.php?r=internet/availableInternet"
let availableInternetConnectPath = "/api.php?r=internet/addSocialService"
let availableInternetFollowUpPath = "/api.php?r=account/index"
let availableInternetButtonLabel = "Доступный интернет"
let availableInternetCancelLabel = "Отмена"
let availableInternetConnectLabel = "Подключить услугу"
let availableInternetGosuslugiURL = "https://freeinternet.gosuslugi.ru/"

let availableInternetDescriptionParagraphs: [String] = [
    "Услуга «Доступный интернет» позволяет посещать социально значимые ресурсы, даже если учётная запись заблокирована. При этом не будет списываться оплата и расходоваться трафик. Список доступных ресурсов размещён на сайте «Госуслуги».",
    "Во время действия услуги «Доступный интернет» посетить другие ресурсы будет нельзя. Услуга действует 1 день, после чего автоматически отключается.",
]

struct AvailableInternetCabinetRequest: Equatable {
    var method: String
    var path: String
}

struct AvailableInternetPage: Equatable {
    var descriptionParagraphs: [String]
    var buttonLabels: [String]
    var cancelLabel: String
    var connectLabel: String
    var gosuslugiUrl: String?
    var connectRequest: AvailableInternetCabinetRequest
    var followUpRequest: AvailableInternetCabinetRequest
}

/// Кнопка на вкладке «Баланс» только при блокировке по балансу.
/// Снимок чужого договора, активная услуга, административная и
/// добровольная блокировки кнопку не показывают.
func availableInternetButtonVisible(accounts: [ServiceAccount], snapshot: Bool = false) -> Bool {
    if snapshot { return false }
    return accountsBalanceBlocked(accounts)
}

func availableInternetFallbackPage() -> AvailableInternetPage {
    AvailableInternetPage(
        descriptionParagraphs: availableInternetDescriptionParagraphs,
        buttonLabels: [
            availableInternetCancelLabel,
            availableInternetConnectLabel,
        ],
        cancelLabel: availableInternetCancelLabel,
        connectLabel: availableInternetConnectLabel,
        gosuslugiUrl: availableInternetGosuslugiURL,
        connectRequest: availableInternetConnectRequest(),
        followUpRequest: availableInternetConnectFollowUpRequest()
    )
}

func availableInternetConnectRequest() -> AvailableInternetCabinetRequest {
    AvailableInternetCabinetRequest(method: "GET", path: availableInternetConnectPath)
}

/// После ответа `addSocialService` сайт открывает «Мои аккаунты».
func availableInternetConnectFollowUpRequest() -> AvailableInternetCabinetRequest {
    AvailableInternetCabinetRequest(method: "GET", path: availableInternetFollowUpPath)
}

/// Отмена возвращает на «Баланс» и не собирает запрос кабинета.
func availableInternetCancelRequest() -> AvailableInternetCabinetRequest? {
    nil
}

func parseAvailableInternetPage(_ html: String) -> AvailableInternetPage? {
    guard let doc = Soup.parse(html) else { return nil }
    let box = doc.first("#popbox-auto-1") ?? doc.first(".popbox") ?? doc
    let paragraphs = availableInternetParagraphs(from: box)
    guard !paragraphs.isEmpty else { return nil }
    let labels = box.sel("button").map {
        $0.textValue()
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }.filter { !$0.isEmpty && $0 != "×" && $0 != "x" }
    let connect = labels.last(where: { $0.localizedCaseInsensitiveContains("подключ") })
        ?? availableInternetConnectLabel
    let cancel = labels.first(where: { $0.localizedCaseInsensitiveContains("отмен") })
        ?? availableInternetCancelLabel
    let request = parseAvailableInternetConnectRequest(html) ?? availableInternetConnectRequest()
    let followUp = parseAvailableInternetConnectFollowUp(html) ?? availableInternetConnectFollowUpRequest()
    let gosuslugi = parseAvailableInternetGosuslugiURL(from: box) ?? availableInternetGosuslugiURL
    return AvailableInternetPage(
        descriptionParagraphs: paragraphs,
        buttonLabels: [cancel, connect],
        cancelLabel: cancel,
        connectLabel: connect,
        gosuslugiUrl: gosuslugi,
        connectRequest: request,
        followUpRequest: followUp
    )
}

func parseAvailableInternetGosuslugiURL(from box: Element) -> String? {
    for node in box.sel("a[href]") {
        let href = node.attrText("href").trimmingCharacters(in: .whitespacesAndNewlines)
        if href.localizedCaseInsensitiveContains("gosuslugi") {
            return href
        }
    }
    return nil
}

func parseAvailableInternetConnectFollowUp(_ html: String) -> AvailableInternetCabinetRequest? {
    let compact = html.replacingOccurrences(of: "\u{00a0}", with: " ")
    guard compact.contains("addSocialService") else { return nil }
    if compact.contains("account/index") {
        return availableInternetConnectFollowUpRequest()
    }
    return nil
}

func parseAvailableInternetConnectRequest(_ html: String) -> AvailableInternetCabinetRequest? {
    let compact = html.replacingOccurrences(of: "\u{00a0}", with: " ")
    guard compact.contains("addSocialService") else { return nil }
    let method: String
    if compact.range(of: #"type\s*:\s*["']get["']"#, options: [.regularExpression, .caseInsensitive]) != nil
        || compact.range(of: #"method\s*:\s*["']get["']"#, options: [.regularExpression, .caseInsensitive]) != nil {
        method = "GET"
    } else if compact.range(of: #"type\s*:\s*["']post["']"#, options: [.regularExpression, .caseInsensitive]) != nil {
        method = "POST"
    } else {
        method = "GET"
    }
    return AvailableInternetCabinetRequest(method: method, path: availableInternetConnectPath)
}

func parseAvailableInternetConnectResult(_ body: String) -> String {
    let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
    if let data = trimmed.data(using: .utf8),
       let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
        if let error = jsonMessage(root["error"]) { return error }
        if let message = jsonMessage(root["message"]) ?? jsonMessage(root["msg"]) ?? jsonMessage(root["result"]) {
            return message
        }
        if let ok = root["success"] as? Bool {
            return ok ? "Услуга «Доступный интернет» подключена" : "Не удалось подключить услугу"
        }
    }
    if let text = errorText(trimmed) { return text }
    let visible = cabinetVisibleText(trimmed)
    return visible.isEmpty ? "Не удалось подключить услугу" : visible
}

/// Журнал действий экрана: тесты проверяют сборку запроса и то, что он не ушёл.
final class AvailableInternetSession {
    private(set) var sentRequests: [AvailableInternetCabinetRequest] = []
    private(set) var closed = false
    private(set) var returnedToBalance = false
    var page: AvailableInternetPage

    init(page: AvailableInternetPage = availableInternetFallbackPage()) {
        self.page = page
    }

    func cancel() {
        closed = true
        returnedToBalance = true
    }

    /// Собирает GET подключения и следующий GET «Мои аккаунты».
    /// При `send == false` кабинет не вызывается.
    @discardableResult
    func connect(send: Bool) -> (AvailableInternetCabinetRequest, AvailableInternetCabinetRequest) {
        let request = page.connectRequest
        let followUp = page.followUpRequest
        if send {
            sentRequests.append(request)
            sentRequests.append(followUp)
        }
        return (request, followUp)
    }
}

private func availableInternetParagraphs(from box: Element) -> [String] {
    let nodes = box.sel("#popbox-auto-1 div[style], .popbox-content-popbox-auto-1 div[style], div[style]")
    var paragraphs: [String] = []
    for node in nodes {
        if !node.sel("div").isEmpty { continue }
        let text = node.textValue()
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.contains("Доступный интернет") || text.contains("Госуслуги") || text.contains("1 день") else {
            continue
        }
        if text.contains("Отмена") || text.contains("Подключить услугу") { continue }
        if !paragraphs.contains(text) {
            paragraphs.append(text)
        }
    }
    if paragraphs.count >= 2 { return Array(paragraphs.prefix(2)) }
    let visible = box.textValue()
        .replacingOccurrences(of: "\u{00a0}", with: " ")
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    if visible.contains("Доступный интернет") {
        return availableInternetDescriptionParagraphs
    }
    return paragraphs
}

private func jsonMessage(_ value: Any?) -> String? {
    if let text = value as? String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
    if let nested = value as? [String: Any] {
        return jsonMessage(nested["message"]) ?? jsonMessage(nested["msg"]) ?? jsonMessage(nested["error"])
    }
    return nil
}
