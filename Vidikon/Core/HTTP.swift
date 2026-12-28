import Foundation

enum CabinetEndpoint {
    static let baseURL = "https://cabinet.vidikon.tv"
    static let host = "cabinet.vidikon.tv"
    static let maxBytes = 5 * 1024 * 1024
    static let userAgent =
        "Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/125.0 Mobile Safari/537.36"
    static let acceptLanguage = "ru,en;q=0.8"
    static let unsafeRedirect = "Кабинет перенаправил на небезопасный адрес"
}

struct StoredCookie: Equatable {
    var name: String
    var value: String
    var domain: String
    var path: String
    var expires: Date?
    var secure: Bool
    /// Без атрибута Domain cookie host-only: только точный хост ответа.
    var hostOnly: Bool = false
    /// Порядок создания: при равной длине path RFC 6265 просит более ранние cookie первыми.
    var created: Date = Date()

    var key: String { "\(name)\u{0}\(normalizedDomain)\u{0}\(normalizedPath)\u{0}\(hostOnly ? "h" : "d")" }

    var normalizedDomain: String {
        let lower = domain.lowercased()
        return lower.hasPrefix(".") ? String(lower.dropFirst()) : lower
    }

    var normalizedPath: String {
        path.isEmpty ? "/" : path
    }

    func matches(url: URL, now: Date) -> Bool {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
        if secure && url.scheme?.lowercased() != "https" { return false }
        if let expires, expires <= now { return false }
        let cookieDomain = normalizedDomain
        if !hostOnly && isPublicCookieSuffix(cookieDomain) { return false }
        let hostMatches = hostOnly
            ? host == cookieDomain
            : (host == cookieDomain || host.hasSuffix("." + cookieDomain))
        if !hostMatches { return false }
        let cookiePath = normalizedPath
        let requestPath = url.path.isEmpty ? "/" : url.path
        if cookiePath == "/" { return true }
        if requestPath == cookiePath { return true }
        if requestPath.hasPrefix(cookiePath.hasSuffix("/") ? cookiePath : cookiePath + "/") { return true }
        return false
    }
}

final class MemoryCookieJar {
    private var cookies: [String: StoredCookie] = [:]
    /// Поколение jar: clearSession поднимает его вместе с очисткой, чтобы
    /// ответ запроса, начатого до выхода, не записал cookie уже после неё.
    private var generation = 0
    private let lock = NSLock()

    func currentGeneration() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return generation
    }

    func storedCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return cookies.count
    }

    func store(_ incoming: [StoredCookie], for host: String, generation expected: Int? = nil) {
        if incoming.isEmpty { return }
        lock.lock()
        defer { lock.unlock() }
        // Запись чужого поколения отбрасываем под тем же lock, что и очистка:
        // иначе проверка снаружи и store успели бы разъехаться с removeAll.
        if let expected, generation != expected { return }
        for cookie in incoming {
            var stored = cookie
            if let existing = cookies[cookie.key] {
                stored.created = existing.created
            }
            cookies[cookie.key] = stored
        }
        _ = host
    }

    func cookies(for url: URL, now: Date = Date()) -> [StoredCookie] {
        lock.lock()
        defer { lock.unlock() }
        let now = now
        let expired = cookies.filter { _, cookie in
            if let expires = cookie.expires, expires <= now { return true }
            return false
        }.map(\.key)
        for key in expired { cookies.removeValue(forKey: key) }
        return cookies.values
            .filter { $0.matches(url: url, now: now) }
            .sorted {
                if $0.path.count != $1.path.count { return $0.path.count > $1.path.count }
                return $0.created < $1.created
            }
    }

    func header(for url: URL, now: Date = Date()) -> String? {
        let rows = cookies(for: url, now: now)
        if rows.isEmpty { return nil }
        return rows.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    func removeAll() {
        lock.lock()
        generation += 1
        cookies.removeAll()
        lock.unlock()
    }
}

/// Cookie пишем только в то поколение jar, в котором начался запрос.
func cookieWriteStillCurrent(requestGeneration: Int, jarGeneration: Int) -> Bool {
    requestGeneration == jarGeneration
}

func cookiesFrom(response: HTTPURLResponse, url: URL) -> [StoredCookie] {
    var headers: [String: String] = [:]
    var setCookieValues: [String] = []
    for (key, value) in response.allHeaderFields {
        guard let name = key as? String, let text = value as? String else { continue }
        if name.caseInsensitiveCompare("Set-Cookie") == .orderedSame {
            setCookieValues.append(contentsOf: splitSetCookieHeader(text))
        } else {
            headers[name] = text
        }
    }
    let fallbackHost = url.host?.lowercased() ?? ""
    return setCookieValues.compactMap { value -> StoredCookie? in
        var one = headers
        one["Set-Cookie"] = value
        guard let cookie = HTTPCookie.cookies(withResponseHeaderFields: one, for: url).first else {
            return nil
        }
        let rawDomain = cookie.domain.trimmingCharacters(in: .whitespacesAndNewlines)
        let domain = rawDomain.isEmpty ? fallbackHost : rawDomain
        let hostOnly = !setCookieHasDomainAttribute(value)
        // Чужой Domain не принимаем: cookie кабинета живут только на
        // cabinet.vidikon.tv и vidikon.tv.
        if !cookieDomainAllowed(domain) { return nil }
        if !hostOnly && isPublicCookieSuffix(domain) { return nil }
        let path = cookie.path.isEmpty ? defaultCookiePath(for: url) : cookie.path
        return StoredCookie(
            name: cookie.name,
            value: cookie.value,
            domain: domain,
            path: path,
            expires: cookie.expiresDate,
            secure: cookie.isSecure,
            hostOnly: hostOnly,
            created: Date()
        )
    }
}

/// Path по умолчанию (RFC 6265): каталог пути запроса, не всегда «/».
func defaultCookiePath(for url: URL) -> String {
    let path = url.path
    if path.isEmpty || path == "/" { return "/" }
    guard let slash = path.lastIndex(of: "/") else { return "/" }
    if slash == path.startIndex { return "/" }
    return String(path[..<slash])
}

/// Cookie принимаем только для кабинета и сайта провайдера.
func cookieDomainAllowed(_ domain: String) -> Bool {
    let clean = domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    return clean == CabinetEndpoint.host || clean == "vidikon.tv"
}

/// Domain=tv / Domain=ru нельзя принимать: иначе cookie ушла бы на чужой хост той же зоны.
func isPublicCookieSuffix(_ domain: String) -> Bool {
    let clean = domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    if clean.isEmpty || !clean.contains(".") { return true }
    let suffixes: Set<String> = [
        "com.ru", "net.ru", "org.ru", "pp.ru", "msk.ru", "spb.ru",
    ]
    return suffixes.contains(clean)
}

func setCookieHasDomainAttribute(_ header: String) -> Bool {
    let parts = header.split(separator: ";", omittingEmptySubsequences: false)
    for part in parts.dropFirst() {
        let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("domain=") { return true }
    }
    return false
}

/// URLSession склеивает несколько Set-Cookie запятой; делим аккуратно, не ломая Expires.
func splitSetCookieHeader(_ value: String) -> [String] {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return [] }
    if !trimmed.contains(",") { return [trimmed] }
    var parts: [String] = []
    var start = trimmed.startIndex
    var index = trimmed.startIndex
    var inExpires = false
    var inQuotes = false
    /// expires= — атрибут cookie, его ищем только после «;», не внутри значения.
    var atAttribute = false
    let lower = trimmed.lowercased()
    while index < trimmed.endIndex {
        let ch = trimmed[index]
        if ch == "\"" { inQuotes.toggle() }
        if !inQuotes, ch == ";" {
            atAttribute = true
        } else if atAttribute, !inQuotes, ch != " ", ch != "\t" {
            if lower[index...].hasPrefix("expires=") { inExpires = true }
            atAttribute = false
        }
        if !inQuotes, ch == "," {
            if inExpires {
                // Запятая внутри Expires=Wed, 21 Oct 2015... — не разделитель cookie.
                inExpires = false
            } else {
                // Склейка без атрибутов: «a=1, b=2». Запятая в значении без
                // следующего «имя=» по-прежнему часть cookie.
                let next = trimmed[trimmed.index(after: index)...].drop(while: { $0 == " " })
                if let eq = next.firstIndex(of: "="), eq != next.startIndex {
                    let name = next[..<eq]
                    if !name.isEmpty && !name.contains(" ") && !name.contains(";") {
                        let piece = String(trimmed[start..<index]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !piece.isEmpty { parts.append(piece) }
                        start = trimmed.index(after: index)
                    }
                }
            }
        }
        index = trimmed.index(after: index)
    }
    let tail = String(trimmed[start...]).trimmingCharacters(in: .whitespacesAndNewlines)
    if !tail.isEmpty { parts.append(tail) }
    return parts.isEmpty ? [trimmed] : parts
}

func formBody(_ fields: [(String, String)]) -> Data {
    let encoded = fields.map { key, value in
        "\(formEscape(key))=\(formEscape(value))"
    }.joined(separator: "&")
    return Data(encoded.utf8)
}

func formEscape(_ value: String) -> String {
    // Только ASCII: CharacterSet.alphanumerics пропускает кириллицу без percent-encoding.
    let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._*")
    let percent = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    return percent.replacingOccurrences(of: "%20", with: "+")
}

/// HTTPS и порт 443 (или порт по умолчанию). Другой порт и http не принимаем.
func isSecureHTTPSURL(_ url: URL?) -> Bool {
    guard let url else { return false }
    guard url.scheme?.lowercased() == "https" else { return false }
    return url.port == nil || url.port == 443
}

func cabinetURL(_ path: String) -> URL? {
    if path.hasPrefix("http://") || path.hasPrefix("https://") {
        return URL(string: path)
    }
    guard let base = URL(string: CabinetEndpoint.baseURL + "/") else { return nil }
    if let resolved = URL(string: path, relativeTo: base)?.absoluteURL {
        return resolved
    }
    let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
    return URL(string: CabinetEndpoint.baseURL + "/" + trimmed)
}

func isCabinetURL(_ url: URL) -> Bool {
    url.scheme?.lowercased() == "https"
        && url.host?.caseInsensitiveCompare(CabinetEndpoint.host) == .orderedSame
        // Другой порт того же хоста кабинетом не считаем.
        && (url.port == nil || url.port == 443)
}

func resolveRedirect(location: String?, base: URL) -> URL? {
    let raw = location?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if raw.isEmpty { return nil }
    guard let resolved = URL(string: raw, relativeTo: base)?.absoluteURL else { return nil }
    let scheme = resolved.scheme?.lowercased() ?? ""
    if scheme != "http" && scheme != "https" { return nil }
    return resolved
}

final class LimitedHTTP: NSObject, URLSessionDataDelegate {
    struct Response {
        var data: Data
        var http: HTTPURLResponse
        var url: URL
    }

    private final class State {
        var data = Data()
        var response: HTTPURLResponse?
        let maxBytes: Int
        let url: URL

        /// continuation ставится после создания задачи: результат мог прийти
        /// раньше (например, мгновенная отмена), поэтому его придерживаем.
        private let stateLock = NSLock()
        private var continuation: CheckedContinuation<Response, Error>?
        private var pendingResult: Swift.Result<Response, Error>?
        private var resumed = false

        init(maxBytes: Int, url: URL) {
            self.maxBytes = maxBytes
            self.url = url
        }

        func attach(_ value: CheckedContinuation<Response, Error>) {
            stateLock.lock()
            if let pendingResult, !resumed {
                resumed = true
                stateLock.unlock()
                value.resume(with: pendingResult)
                return
            }
            continuation = value
            stateLock.unlock()
        }

        func finish(_ result: Swift.Result<Response, Error>) {
            stateLock.lock()
            if resumed {
                stateLock.unlock()
                return
            }
            guard let continuation else {
                if pendingResult == nil { pendingResult = result }
                stateLock.unlock()
                return
            }
            resumed = true
            self.continuation = nil
            stateLock.unlock()
            continuation.resume(with: result)
        }
    }

    private let lock = NSLock()
    private var states: [Int: State] = [:]
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = resourceTimeout
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    private let requestTimeout: TimeInterval
    private let resourceTimeout: TimeInterval
    /// Кабинет ходит без редиректов (политика безопасного адреса), страница
    /// ВКонтакте — с ними (Android-версия: OkHttp следует редиректам по умолчанию).
    private let followsRedirects: Bool
    /// Дополнительный фильтр редиректа: маркет не уходит на http и чужой порт.
    private let allowRedirect: ((URL) -> Bool)?

    init(
        requestTimeout: TimeInterval,
        resourceTimeout: TimeInterval,
        followsRedirects: Bool = false,
        allowRedirect: ((URL) -> Bool)? = nil
    ) {
        self.requestTimeout = requestTimeout
        self.resourceTimeout = resourceTimeout
        self.followsRedirects = followsRedirects
        self.allowRedirect = allowRedirect
        super.init()
        _ = session
    }

    /// Освобождает URLSession: сессия держит delegate (этот объект), поэтому
    /// без явной инвалидации каждый клиент утекал бы до конца процесса.
    /// Владелец вызывает при своём освобождении, когда запросов уже нет.
    func shutdown() {
        session.invalidateAndCancel()
    }

    func send(
        url: URL,
        method: String,
        body: Data?,
        headers: [String: String],
        maxBytes: Int
    ) async throws -> Response {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = requestTimeout
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        #if DEBUG
        if let mocked = DemoMode.httpResponse(url: url, method: method, body: body) {
            return mocked
        }
        #endif
        let task = session.dataTask(with: request)
        let state = State(maxBytes: maxBytes, url: url)
        lock.lock()
        states[task.taskIdentifier] = state
        lock.unlock()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.attach(continuation)
                task.resume()
            }
        } onCancel: {
            // Отмена Swift Task должна остановить и сетевой запрос,
            // а не ждать таймаута.
            task.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard followsRedirects, let url = request.url else {
            completionHandler(nil)
            return
        }
        if let allowRedirect, !allowRedirect(url) {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        lock.lock()
        if let http = response as? HTTPURLResponse {
            states[dataTask.taskIdentifier]?.response = http
        }
        lock.unlock()
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard let state = states[dataTask.taskIdentifier] else {
            lock.unlock()
            return
        }
        state.data.append(data)
        let tooBig = state.data.count > state.maxBytes
        lock.unlock()
        if tooBig {
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let state = states.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        guard let state else { return }
        if state.data.count > state.maxBytes {
            state.finish(.failure(CabinetFailure(message: "Ответ кабинета слишком большой")))
            return
        }
        if let error {
            state.finish(.failure(mappedTransportFailure(error, oversized: state.data.count > state.maxBytes)))
            return
        }
        guard let http = state.response ?? task.response as? HTTPURLResponse else {
            state.finish(.failure(CabinetFailure(message: "Кабинет вернул ошибку HTTP 0")))
            return
        }
        state.finish(.success(Response(data: state.data, http: http, url: task.currentRequest?.url ?? state.url)))
    }
}

/// URLSession отдаёт отмену как URLError.cancelled: наружу это CancellationError.
func mappedTransportFailure(_ error: Error, oversized: Bool) -> Error {
    if let urlError = error as? URLError, urlError.code == .cancelled {
        if oversized {
            return CabinetFailure(message: "Ответ кабинета слишком большой")
        }
        return CancellationError()
    }
    return error
}

func decodeBody(_ data: Data, response: HTTPURLResponse) -> String {
    // BOM смотрим раньше charset из заголовка: иначе UTF-8/UTF-16 с меткой
    // разобрался бы заявленной windows-1251.
    if let bomCharset = charsetFromBOM(data), let text = decode(data, charset: bomCharset) {
        return text
    }
    let payload = stripUTF8BOM(data)
    let charsetParameter = response.value(forHTTPHeaderField: "Content-Type")?
        .split(separator: ";")
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .first { $0.lowercased().hasPrefix("charset=") }
        .map { String($0.dropFirst("charset=".count)).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
    // Optional.map вернул String? — снимаю опционал до сравнения.
    let headerCharset = charsetParameter?.lowercased()
    if let headerCharset, let text = decode(payload, charset: headerCharset) {
        return text
    }
    if headerCharset == nil, let meta = charsetFromHTMLMeta(payload), let text = decode(payload, charset: meta) {
        return text
    }
    return String(data: payload, encoding: .utf8) ?? String(decoding: payload, as: UTF8.self)
}

func stripUTF8BOM(_ data: Data) -> Data {
    if data.starts(with: [0xEF, 0xBB, 0xBF]) { return data.dropFirst(3) }
    return data
}

func charsetFromBOM(_ data: Data) -> String? {
    if data.starts(with: [0xEF, 0xBB, 0xBF]) { return "utf-8" }
    if data.starts(with: [0xFF, 0xFE]) { return "utf-16le" }
    if data.starts(with: [0xFE, 0xFF]) { return "utf-16be" }
    return nil
}

func charsetFromHTMLMeta(_ data: Data) -> String? {
    let prefix = data.prefix(2048)
    guard let ascii = String(data: prefix, encoding: .isoLatin1)?.lowercased() else { return nil }
    if let range = ascii.range(of: "charset=") {
        var rest = ascii[range.upperBound...]
        while let first = rest.first, first == "\"" || first == "'" || first == " " {
            rest = rest.dropFirst()
        }
        let token = rest.prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return token.isEmpty ? nil : String(token)
    }
    return nil
}

private func decode(_ data: Data, charset: String) -> String? {
    if charset == "windows-1251" || charset == "cp1251" {
        return String(data: data, encoding: .windowsCP1251)
    }
    if charset == "utf-16le" { return String(data: data, encoding: .utf16LittleEndian) }
    if charset == "utf-16be" { return String(data: data, encoding: .utf16BigEndian) }
    guard let encoding = stringEncoding(forCharset: charset) else { return nil }
    return String(data: data, encoding: encoding)
}

func stringEncoding(forCharset charset: String) -> String.Encoding? {
    switch charset {
    case "utf-8", "utf8":
        return .utf8
    case "windows-1251", "cp1251":
        return .windowsCP1251
    case "iso-8859-1", "latin1", "latin-1":
        return .isoLatin1
    case "us-ascii", "ascii":
        return .ascii
    case "utf-16", "utf16":
        return .utf16
    default:
        let cf = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
        if cf == kCFStringEncodingInvalidId { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }
}
