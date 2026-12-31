import Foundation

func connectResponseExceedsLimit(_ count: Int) -> Bool {
    count > ConnectClient.maxResponseBytes
}

/// Челлендж Beget разбираем до проверки кода: иначе 403 превратился бы
/// в «сайт недоступен» и повтор с cookie не случился бы.
func connectFetchShouldRetryBeget(body: String, alreadyUsedCookie: Bool, isChallenge: Bool) -> Bool {
    !alreadyUsedCookie && isChallenge
}

func connectFetchUnavailable(status: Int, isChallenge: Bool) -> Bool {
    !(200..<300).contains(status) && !isChallenge
}

/** Ошибка форм подключения: message уже по-русски и показывается в UI напрямую. */
struct ConnectError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/** Результат отправки формы сайта: success и message из ответа Elementor. */
struct FormSubmitResult {
    let success: Bool
    let message: String?
}

/**
 * База адресов сайта «Проверки возможности подключения»: улица → дома.
 * Отдаётся inline-скриптом `const AddressDB = {...}` со страницы тарифов.
 */
struct AddressDb {
    let entries: [String: [String]]

    static let streetPrefix = "ул "

    /**
     * Дома выбранной улицы. В списке улиц значения идут с префиксом типа
     * («ул Гагарина»), а в базе ключи без «ул »: остальные типы — б-р, пер,
     * пр-кт, ш — остаются в ключе как на сайте.
     */
    func houses(forStreet streetValue: String) -> [String] {
        let key = streetValue.trimmingCharacters(in: .whitespaces)
        if key.hasPrefix(Self.streetPrefix) {
            return entries[String(key.dropFirst(Self.streetPrefix.count))] ?? []
        }
        return entries[key] ?? []
    }
}

/**
 * Формы подключения на сайте провайдера (vidikon.tv, Elementor Pro):
 * «Оставить заявку» (попап кнопки «Подключить») и «Проверка возможности
 * подключения». Отправка — POST на admin-ajax.php с токеном reCAPTCHA v3
 * в поле g-recaptcha-response; антибот хостинга Beget на первый запрос
 * отвечает скриптом установки cookie — повторяем запрос с cookie вручную.
 */
struct ConnectClient {
    private static let ajaxURL = URL(string: "https://vidikon.tv/wp-admin/admin-ajax.php")!
    private static let pageURL = URL(string: "https://vidikon.tv/internet/")!
    private static let formAction = "elementor_pro_forms_send_form"
    /// Антибот-челлендж Beget пропускает повтор с этой cookie: значение
    /// публичное, не секрет, и нужно только после челленджа.
    private static let begetChallengeCookie = "beget=begetok"
    /// Предел одного запроса к сайту провайдера.
    private static let requestTimeout: TimeInterval = 30
    static let maxResponseBytes = 5 * 1024 * 1024
    private static let maxBytes = maxResponseBytes
    private static let allowedHost = "vidikon.tv"

    static func isProviderHost(_ host: String) -> Bool {
        let clean = host.lowercased()
        return clean == allowedHost || clean == "www.\(allowedHost)"
    }

    /// Сайт провайдера только по HTTPS: http на том же хосте — понижение схемы.
    static func isProviderURL(_ url: URL?) -> Bool {
        guard let url else { return false }
        guard url.scheme?.lowercased() == "https" else { return false }
        guard let host = url.host, isProviderHost(host) else { return false }
        return url.port == nil || url.port == 443
    }
    private static let browserUA =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 " +
        "(KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    /** Заголовок страницы /internet/ — hidden-поле referer_title. */
    private static let pageTitle = "Интернет провайдер Видикон г. Рязань. Подключить интернет и телевидение."

    // Форма «Проверка возможности подключения» на странице /internet/.
    private static let checkPageID = "1745"
    private static let checkFormID = "9eeafa3"
    private static let checkAcceptField = "form_fields[field_d238af7]"

    // Попап «Оставить заявку» (id 1579), открывается кнопкой «Подключить».
    // Hidden post_id формы — документ попапа, queried_id — текущая страница /internet/.
    private static let leadPostID = "1579"
    private static let leadFormID = "a33b494"
    private static let leadAcceptField = "form_fields[field_3500ad6]"

    // --- Тестируемые парсеры (без сети) ---

    /**
     * Список улиц из ответа action=city: [{"id":"ул …","text":"ул …"}].
     * Битый/not-JSON ответ — ошибка, а не пустой список «улиц нет».
     */
    func parseStreets(_ body: String) throws -> [String] {
        guard let data = body.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else {
            throw ConnectError(message: "Не удалось загрузить список улиц")
        }
        return root.compactMap { item in
            let text = item["text"] as? String ?? ""
            return text.isEmpty ? nil : text
        }
    }

    /** База адресов из HTML страницы: inline-скрипт `const AddressDB = {...}`. */
    func parseAddressDb(fromHTML html: String) -> AddressDb? {
        let regex = try? NSRegularExpression(
            pattern: #"const\s+AddressDB\s*=\s*(\{.*?\})\s*</script>"#,
            options: [.dotMatchesLineSeparators],
        )
        guard let match = regex?.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let jsonRange = Range(match.range(at: 1), in: html)
        else { return nil }
        return parseAddressDbJson(String(html[jsonRange]))
    }

    /** База адресов прямо из JSON. */
    func parseAddressDbJson(_ json: String) -> AddressDb? {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        var entries: [String: [String]] = [:]
        for (street, houses) in root {
            guard let list = houses as? [String], !list.isEmpty else { continue }
            entries[street] = list
        }
        return entries.isEmpty ? nil : AddressDb(entries: entries)
    }

    /** Страница-антибот Beget вместо ответа: cookie ставит скрипт. */
    func isBegetChallenge(_ body: String) -> Bool {
        body.range(of: "beget", options: .caseInsensitive) != nil &&
            body.range(of: "set_cookie", options: .caseInsensitive) != nil
    }

    /** Поля multipart-запроса «Проверки возможности подключения». */
    func checkFields(
        street: String,
        building: String,
        flat: String,
        name: String,
        phone: String,
        captchaToken: String,
    ) -> [(String, String)] {
        [
            ("action", Self.formAction),
            ("post_id", Self.checkPageID),
            ("form_id", Self.checkFormID),
            ("queried_id", Self.checkPageID),
            ("referer_title", Self.pageTitle),
            ("form_fields[adress]", street),
            ("form_fields[build]", building),
            ("form_fields[flat]", flat),
            ("form_fields[name]", name),
            ("form_fields[phone_connect]", phone),
            (Self.checkAcceptField, "on"),
            ("g-recaptcha-response", captchaToken),
            ("referrer", Self.pageURL.absoluteString),
        ]
    }

    /** Поля multipart-запроса попапа «Оставить заявку». */
    func leadFields(
        name: String,
        phone: String,
        captchaToken: String,
    ) -> [(String, String)] {
        [
            ("action", Self.formAction),
            ("post_id", Self.leadPostID),
            ("form_id", Self.leadFormID),
            ("queried_id", Self.checkPageID),
            ("referer_title", Self.pageTitle),
            ("form_fields[name]", name),
            ("form_fields[phone]", phone),
            (Self.leadAcceptField, "on"),
            ("g-recaptcha-response", captchaToken),
            ("referrer", Self.pageURL.absoluteString),
        ]
    }

    /** Разбор ответа Elementor: {"success":bool,"data":{"message":"…"}}. */
    func parseFormResponse(_ body: String) -> FormSubmitResult {
        guard let data = body.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return FormSubmitResult(success: false, message: nil)
        }
        let success = (root["success"] as? Bool) ?? false
        let dataDict = root["data"] as? [String: Any]
        let message = dataDict?["message"] as? String
        return FormSubmitResult(success: success, message: message)
    }

    // --- Телефонная маска ---

    /** Маска сайта: +7 999 999 99 99. */
    static func formatPhone(_ input: String) -> String {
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

    /** Полный телефон: 1 знак «+7» плюс 10 цифр. */
    static func isPhoneComplete(_ phone: String) -> Bool {
        phone.filter { $0.isNumber }.count == 11
    }

    // --- Сеть ---

    /** Улицы для «Проверки возможности подключения» (список сайта). */
    func streets() async throws -> [String] {
        let first = try await postForm(
            [("action", "city"), ("data", "")],
            urlEncoded: true,
        )
        if !isBegetChallenge(first) {
            return try parseStreets(first)
        }
        let retry = try await postForm(
            [("action", "city"), ("data", "")],
            urlEncoded: true,
            begetCookie: true,
        )
        return try parseStreets(retry)
    }

    /** База адресов (улица → дома) со страницы /internet/. */
    func addressDb() async throws -> AddressDb {
        let html = try await fetchPage()
        if isBegetChallenge(html) {
            guard let db = parseAddressDb(fromHTML: try await fetchPage(begetCookie: true)) else {
                throw ConnectError(message: "Адреса временно недоступны")
            }
            return db
        }
        guard let db = parseAddressDb(fromHTML: html) else {
            throw ConnectError(message: "Адреса временно недоступны")
        }
        return db
    }

    /** Заявка «Оставить заявку» (кнопка «Подключить» на сайте). */
    func submitLead(name: String, phone: String, captchaToken: String) async throws -> FormSubmitResult {
        try await submitForm(leadFields(
            name: name.trimmingCharacters(in: .whitespaces),
            phone: phone.trimmingCharacters(in: .whitespaces),
            captchaToken: captchaToken,
        ))
    }

    /** Заявка «Проверка возможности подключения». */
    func submitConnectionCheck(
        street: String,
        building: String,
        flat: String,
        name: String,
        phone: String,
        captchaToken: String,
    ) async throws -> FormSubmitResult {
        try await submitForm(checkFields(
            street: street.trimmingCharacters(in: .whitespaces),
            building: building.trimmingCharacters(in: .whitespaces),
            flat: flat.trimmingCharacters(in: .whitespaces),
            name: name.trimmingCharacters(in: .whitespaces),
            phone: phone.trimmingCharacters(in: .whitespaces),
            captchaToken: captchaToken,
        ))
    }

    private func submitForm(_ fields: [(String, String)]) async throws -> FormSubmitResult {
        let first = try await postForm(fields, urlEncoded: false)
        let body = isBegetChallenge(first)
            ? try await postForm(fields, urlEncoded: false, begetCookie: true)
            : first
        let result = parseFormResponse(body)
        if !result.success && (result.message ?? "").isEmpty {
            return FormSubmitResult(success: false, message: "Не удалось отправить заявку. Попробуйте позже.")
        }
        return result
    }

    private func fetchPage(begetCookie: Bool = false) async throws -> String {
        var request = URLRequest(url: Self.pageURL)
        // URLSession.shared без явного таймаута ждал бы недоступный сайт минутами.
        request.timeoutInterval = Self.requestTimeout
        request.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        request.setValue("ru,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        if begetCookie {
            request.setValue(Self.begetChallengeCookie, forHTTPHeaderField: "Cookie")
        }
        #if DEBUG
        if let mocked = DemoMode.connectBody(url: Self.pageURL, body: nil) {
            return mocked
        }
        #endif
        let (data, response) = try await boundedData(for: request)
        try rejectForeignRedirect(response)
        // Тело разбираем до кода ответа: челлендж Beget приходит и с ошибкой,
        // и без разбора повтор с cookie не состоится.
        let body = String(data: data, encoding: .utf8) ?? ""
        let challenge = isBegetChallenge(body)
        if connectFetchShouldRetryBeget(body: body, alreadyUsedCookie: begetCookie, isChallenge: challenge) {
            return try await fetchPage(begetCookie: true)
        }
        if let code = (response as? HTTPURLResponse)?.statusCode,
           connectFetchUnavailable(status: code, isChallenge: challenge) {
            throw ConnectError(message: "Сайт провайдера недоступен")
        }
        return body
    }

    private func postForm(
        _ fields: [(String, String)],
        urlEncoded: Bool,
        begetCookie: Bool = false,
    ) async throws -> String {
        var request = URLRequest(url: Self.ajaxURL)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.requestTimeout
        request.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        request.setValue(Self.pageURL.absoluteString, forHTTPHeaderField: "Referer")
        if begetCookie {
            request.setValue(Self.begetChallengeCookie, forHTTPHeaderField: "Cookie")
        }
        if urlEncoded {
            var components = URLComponents()
            components.queryItems = fields.map { URLQueryItem(name: $0.0, value: $0.1) }
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            // percentEncodedQuery корректно кодирует «+» и кириллицу.
            request.httpBody = components.percentEncodedQuery?.data(using: .utf8)
        } else {
            let boundary = "----VidikonForm\(Int.random(in: 100_000...999_999))"
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            var body = Data()
            for (name, value) in fields {
                body.append("--\(boundary)\r\n".data(using: .utf8)!)
                body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
                body.append(value.data(using: .utf8)!)
                body.append("\r\n".data(using: .utf8)!)
            }
            body.append("--\(boundary)--\r\n".data(using: .utf8)!)
            request.httpBody = body
        }
        #if DEBUG
        if let mocked = DemoMode.connectBody(url: Self.ajaxURL, body: request.httpBody) {
            return mocked
        }
        #endif
        let (data, response) = try await boundedData(for: request)
        try rejectForeignRedirect(response)
        let body = String(data: data, encoding: .utf8) ?? ""
        // Челендж Beget приходит и с ошибочным кодом: его тело нужно
        // разобрать, а не превращать в «не удалось отправить».
        if let code = (response as? HTTPURLResponse)?.statusCode,
           !(200..<300).contains(code),
           !isBegetChallenge(body) {
            throw ConnectError(message: "Сайт провайдера недоступен (HTTP \(code))")
        }
        return body
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = requestTimeout
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        return URLSession(configuration: configuration, delegate: ConnectRedirectGuard.shared, delegateQueue: nil)
    }()

    private func connectSession() -> URLSession { Self.session }

    /// Лимит проверяем по мере чтения, а не после полной буферизации ответа.
    private func boundedData(for request: URLRequest) async throws -> (Data, URLResponse) {
        let (bytes, response) = try await connectSession().bytes(for: request)
        var data = Data()
        var chunk = Data()
        chunk.reserveCapacity(16_384)
        for try await byte in bytes {
            chunk.append(byte)
            if chunk.count == 16_384 {
                data.append(chunk)
                chunk.removeAll(keepingCapacity: true)
                if connectResponseExceedsLimit(data.count) {
                    throw ConnectError(message: "Ответ сайта слишком большой")
                }
            }
        }
        data.append(chunk)
        if connectResponseExceedsLimit(data.count) {
            throw ConnectError(message: "Ответ сайта слишком большой")
        }
        return (data, response)
    }

    private func rejectForeignRedirect(_ response: URLResponse) throws {
        guard let url = response.url else { return }
        if !Self.isProviderURL(url) {
            throw ConnectError(message: "Сайт провайдера перенаправил на чужой адрес")
        }
    }
}

/// Редиректы только внутри vidikon.tv: чужой Location не открываем.
private final class ConnectRedirectGuard: NSObject, URLSessionTaskDelegate {
    static let shared = ConnectRedirectGuard()

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Редирект принимаем только на https своего хоста: http на vidikon.tv
        // открыл бы форму открытым текстом.
        if ConnectClient.isProviderURL(request.url) {
            completionHandler(request)
        } else {
            completionHandler(nil)
        }
    }
}
