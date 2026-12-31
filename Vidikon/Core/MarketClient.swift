import Foundation

/// Подборка (категория) каталога: «Интернет + ТВ», «Интернет», «Кабельное ТВ».
struct MarketAlbum: Equatable {
    let id: String
    let title: String
    let productCount: Int
    let coverURL: String?
}

/// Тариф из каталога: фото, название, цена, полное описание.
struct MarketProduct: Equatable {
    let id: String
    let title: String
    let price: String?
    let description: String?
    let imageURL: String?
}

/// Каталог товаров сообщества «Видикон» в VK (market-39755887).
///
/// Работает без входа в VK: GET маркет-страницы отдаёт HTML с анонимным
/// API-токеном (anonym.<JWT>), им подписываются вызовы web.api.vk.ru
/// market.getAlbums / market.get. Данные всегда берутся из VK заново:
/// что выложено в маркете, то и видит приложение. Порт Android-версии
/// (MarketClient.kt): те же адреса, заголовки и разбор ответов.
final class MarketClient {
    private let http = LimitedHTTP(
        requestTimeout: 30,
        resourceTimeout: 45,
        followsRedirects: true,
        allowRedirect: isSecureHTTPSURL
    )

    deinit {
        http.shutdown()
    }
    private let maxBytes = 8 * 1024 * 1024
    private let pageURL = URL(string: "https://vk.ru/market-39755887")!
    private let apiBaseURL = URL(string: "https://web.api.vk.ru/method/")!
    private let userAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) " +
        "Chrome/124.0 Safari/537.36"

    private let tokenLock = NSLock()
    private var cachedTokenStorage: String?

    private var cachedToken: String? {
        get {
            tokenLock.lock()
            defer { tokenLock.unlock() }
            return cachedTokenStorage
        }
        set {
            tokenLock.lock()
            defer { tokenLock.unlock() }
            cachedTokenStorage = newValue
        }
    }

    // --- API ---

    /// Размер страницы VK API и предел страниц: каталог не грузится вечно.
    private static let pageSize = 100
    private static let maxPages = 10

    /// Подборки каталога. VK отдаёт их страницами: раньше всё сверх
    /// двадцати подборок молча обрезалось.
    func albums() async throws -> [MarketAlbum] {
        var result: [MarketAlbum] = []
        var seen = Set<String>()
        var offset = 0
        for _ in 0..<Self.maxPages {
            let body = try await callMethod("market.getAlbums", params: [
                "owner_id": "-39755887",
                "count": "\(Self.pageSize)",
                "offset": "\(offset)",
            ])
            try rejectIncompleteMarketBody(body)
            let page = parseAlbums(body)
            for item in page where seen.insert(item.id).inserted {
                result.append(item)
            }
            // Пагинацию считаем по сырым items и response.count: один битый
            // элемент не должен обрезать каталог.
            let rawCount = rawItemCount(body)
            if !marketPageHasMore(
                rawCount: rawCount,
                totalCount: rawResponseCount(body),
                offset: offset,
                pageSize: Self.pageSize
            ) { break }
            offset += rawCount
        }
        return result
    }

    /// Товары одной подборки (тоже постранично).
    func products(albumID: String) async throws -> [MarketProduct] {
        var result: [MarketProduct] = []
        var seen = Set<String>()
        var offset = 0
        for _ in 0..<Self.maxPages {
            let body = try await callMethod("market.get", params: [
                "owner_id": "-39755887",
                "album_id": albumID,
                "count": "\(Self.pageSize)",
                "offset": "\(offset)",
                "fields": "thumbs",
            ])
            try rejectIncompleteMarketBody(body)
            let page = parseProducts(body)
            for item in page where seen.insert(item.id).inserted {
                result.append(item)
            }
            let rawCount = rawItemCount(body)
            if !marketPageHasMore(
                rawCount: rawCount,
                totalCount: rawResponseCount(body),
                offset: offset,
                pageSize: Self.pageSize
            ) { break }
            offset += rawCount
        }
        return result
    }

    private func callMethod(_ method: String, params: [String: String]) async throws -> String {
        let first = try await apiCall(method, params: params, token: try anonymousToken())
        if !isVKError(first) { return first }
        // Токен мог устареть: обновляем и пробуем ещё раз.
        cachedToken = nil
        let second = try await apiCall(method, params: params, token: try anonymousToken())
        if isVKError(second) {
            throw CabinetFailure(message: "Каталог услуг временно недоступен")
        }
        return second
    }

    private func anonymousToken() async throws -> String {
        if let cached = cachedToken { return cached }
        let html = try await fetchMarketPage()
        guard let token = parseAnonymousToken(html) else {
            throw CabinetFailure(message: "Каталог услуг недоступен")
        }
        cachedToken = token
        return token
    }

    private func fetchMarketPage() async throws -> String {
        let response = try await http.send(
            url: pageURL,
            method: "GET",
            body: nil,
            headers: [
                "User-Agent": userAgent,
                "Accept-Language": "ru,en;q=0.8",
            ],
            maxBytes: maxBytes
        )
        guard (200..<300).contains(response.http.statusCode) else {
            throw CabinetFailure(message: "Каталог услуг недоступен")
        }
        guard isSecureHTTPSURL(response.url) else {
            throw CabinetFailure(message: "Каталог услуг недоступен")
        }
        return decodeBody(response.data, response: response.http)
    }

    private func apiCall(_ method: String, params: [String: String], token: String) async throws -> String {
        var form = params
        form["access_token"] = token
        form["v"] = "5.291"
        form["client_id"] = "6287487"
        form["vk_platform"] = "web2"
        var components = URLComponents()
        components.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let query = components.percentEncodedQuery, let url = URL(string: apiBaseURL.absoluteString + method) else {
            throw CabinetFailure(message: "Каталог услуг временно недоступен")
        }
        let response = try await http.send(
            url: url,
            method: "POST",
            body: query.data(using: .utf8),
            headers: [
                "User-Agent": userAgent,
                "Content-Type": "application/x-www-form-urlencoded",
                "Origin": "https://vk.ru",
                "Referer": "https://vk.ru/market-39755887",
            ],
            maxBytes: maxBytes
        )
        // Ошибку сервера нельзя выдавать за пустой каталог: иначе экран
        // покажет «ничего нет» вместо причины.
        guard (200..<300).contains(response.http.statusCode) else {
            throw CabinetFailure(message: "Каталог услуг временно недоступен")
        }
        guard isSecureHTTPSURL(response.url) else {
            throw CabinetFailure(message: "Каталог услуг временно недоступен")
        }
        return decodeBody(response.data, response: response.http)
    }

    private func isVKError(_ body: String) -> Bool {
        guard let data = body.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return false }
        return root["error"] != nil
    }

    private func rejectIncompleteMarketBody(_ body: String) throws {
        // JSON без массива items — сбой каталога, а не «тарифов нет».
        // Ответ VK с error тоже не должен превращаться в пустой список.
        if !marketResponseHasItems(body) {
            throw CabinetFailure(message: "Каталог услуг временно недоступен")
        }
    }

    // --- Тестируемые парсеры (без сети) ---

    /// Токен из HTML маркет-страницы; nil — страница не отдала конфиг.
    func parseAnonymousToken(_ html: String) -> String? {
        // Токен ищем строго в конфиге страницы, а не где попало в HTML.
        guard let regex = try? NSRegularExpression(
            pattern: #""access_token":\s*"(anonym\.[A-Za-z0-9_\-.]+)""#,
            options: []
        ) else { return nil }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        guard let match = regex.firstMatch(in: html, range: range),
              match.numberOfRanges > 1,
              match.range(at: 1).location != NSNotFound,
              let swift = Range(match.range(at: 1), in: html)
        else { return nil }
        return String(html[swift])
    }

    /// Разбор ответа market.getAlbums: id, название, число товаров, обложка.
    func parseAlbums(_ body: String) -> [MarketAlbum] {
        guard let items = responseItems(body) else { return [] }
        return items.compactMap { element -> MarketAlbum? in
            guard let object = element as? [String: Any],
                  let id = stringValue(object, "id")
            else { return nil }
            let photo = object["photo"] as? [String: Any]
            let sizes = photo?["sizes"] as? [Any]
            return MarketAlbum(
                id: id,
                title: stringValue(object, "title") ?? "",
                productCount: intValue(object, "count") ?? 0,
                coverURL: bestImageURL(sizes)
            )
        }
    }

    /// Разбор ответа market.get: фото, название, цена, описание товара.
    func parseProducts(_ body: String) -> [MarketProduct] {
        guard let items = responseItems(body) else { return [] }
        return items.compactMap { element -> MarketProduct? in
            guard let object = element as? [String: Any],
                  let id = stringValue(object, "id")
            else { return nil }
            let price = object["price"] as? [String: Any]
            return MarketProduct(
                id: id,
                title: stringValue(object, "title") ?? "",
                price: stringValue(price, "text"),
                description: stringValue(object, "description"),
                imageURL: productImageURL(object)
            )
        }
    }

    /// URL самого широкого подходящего изображения из списка размеров VK.
    func bestImageURL(_ sizes: [Any]?) -> String? {
        guard let sizes else { return nil }
        var bestWidth = -1
        var bestURL: String?
        for element in sizes {
            guard let size = element as? [String: Any],
                  let url = stringValue(size, "url")
            else { continue }
            let width = intValue(size, "width") ?? 0
            if width > bestWidth {
                bestWidth = width
                bestURL = url
            }
        }
        return bestURL
    }

    /// У товара картинка лежит в thumb (плоский список размеров) или thumbs.
    func productImageURL(_ item: [String: Any]) -> String? {
        if let flat = item["thumb"] as? [Any], let url = bestImageURL(flat) { return url }
        guard let nested = item["thumbs"] as? [Any] else { return nil }
        for element in nested {
            if let group = element as? [Any], let url = bestImageURL(group) { return url }
        }
        return nil
    }

    /// items из ответа VK; JSON с error или мусор даёт nil.
    private func responseItems(_ body: String) -> [Any]? {
        guard let data = body.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let response = root["response"] as? [String: Any],
              let items = response["items"] as? [Any]
        else { return nil }
        return items
    }

    /// Число элементов страницы до отбрасывания битых записей.
    func rawItemCount(_ body: String) -> Int {
        responseItems(body)?.count ?? 0
    }

    /// response.count из ответа VK; нет поля — nil, тогда смотрим только items.
    func rawResponseCount(_ body: String) -> Int? {
        marketResponseCount(body)
    }
}

func marketResponseCount(_ body: String) -> Int? {
    guard let data = body.data(using: .utf8),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let response = root["response"] as? [String: Any]
    else { return nil }
    if let count = response["count"] as? Int { return count }
    if let number = response["count"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
        return number.intValue
    }
    return nil
}

/// Следующая страница нужна, пока не добрали response.count; без count —
/// пока VK отдал полную пачку сырых items.
func marketPageHasMore(rawCount: Int, totalCount: Int? = nil, offset: Int = 0, pageSize: Int) -> Bool {
    if rawCount <= 0 { return false }
    if let totalCount {
        return offset + rawCount < totalCount
    }
    return rawCount >= pageSize
}

// --- Хелперы разбора JSON (небросающие, как в остальном проекте) ---

/// Строка из JSON-значения. У VK поля вроде id приходят числами
/// (9042912), а каталог работает со строковыми идентификаторами:
/// число конвертируем в текст, как это делал Gson в Android-версии.
private func stringValue(_ object: [String: Any]?, _ key: String) -> String? {
    guard let value = object?[key] else { return nil }
    if value is NSNull { return nil }
    if let string = value as? String { return string }
    if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
        return number.stringValue
    }
    return nil
}

func marketResponseLooksLikeJSON(_ body: String) -> Bool {
    guard let data = body.data(using: .utf8),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return false }
    if root["error"] != nil { return true }
    guard let response = root["response"] as? [String: Any] else { return false }
    return response["items"] is [Any]
}

/// Успешный ответ каталога обязан содержать массив items, в том числе пустой.
func marketResponseHasItems(_ body: String) -> Bool {
    guard let data = body.data(using: .utf8),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let response = root["response"] as? [String: Any]
    else { return false }
    return response["items"] is [Any]
}

private func intValue(_ object: [String: Any]?, _ key: String) -> Int? {
    guard let value = object?[key] else { return nil }
    if value is NSNull { return nil }
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
        return nil
    }
    return number.intValue
}
