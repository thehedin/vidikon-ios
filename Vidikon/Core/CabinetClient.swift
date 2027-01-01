import Foundation
import SwiftSoup

final class CabinetClient {
    private let http = LimitedHTTP(requestTimeout: 45, resourceTimeout: 90)

    deinit {
        // Клиент живёт одну сессию: освобождаем URLSession вместе с ним.
        http.shutdown()
    }
    private let cookies = MemoryCookieJar()
    private let stateLock = NSLock()
    private var pendingChanges: [String: PendingChange] = [:]
    private var pendingStamp: [String: Int] = [:]
    private var cachedDashboard: Dashboard?
    private var agreementId: String?
    /// Последний логин этой сессии: нужен форме обязательной смены пароля.
    private var lastLogin = ""
    /// Поколение cookie: clearSession поднимает его, чтобы вход, уже
    /// держащий mutex, не записал cookie поверх очистки.
    private var sessionStamp = 0

    /// Параллельные входы затирали бы cookie друг друга: выполняем по одному.
    private let loginMutex = AsyncMutex()

    func login(login: String, password: String) async throws -> LoginResult {
        try await withLoginLock {
            try await loginLocked(login: login, password: password)
        }
    }

    /// Общий замок входа, смены пароля и очистки сессии.
    private func withLoginLock<T>(_ body: () async throws -> T) async throws -> T {
        await loginMutex.lock()
        do {
            let result = try await body()
            await loginMutex.unlock()
            return result
        } catch {
            await loginMutex.unlock()
            throw error
        }
    }

    private func loginLocked(login: String, password: String) async throws -> LoginResult {
        var stamp = stateLock.withLock { sessionStamp }
        stateLock.withLock { lastLogin = login }
        // Cookie старой сессии не стираем заранее: при сетевом сбое повторный
        // вход не должен оставить живую сессию без cookie. Кэш кабинета от
        // прежней сессии недействителен в любом случае.
        stateLock.withLock {
            cachedDashboard = nil
            agreementId = nil
        }
        var start = try await fetch("/")
        try abortIfSessionCleared(stamp)
        var csrf = csrfFrom(start.html)
        // Если кабинет уже открыт старой сессией, форму входа не покажут:
        // POST логина мог бы «успешно» вернуть чужой кабинет и выдать его за
        // вход нужным логином. Чистим сессию только после удачного запроса,
        // чтобы сетевой сбой не оставил текущую сессию без cookie.
        if csrf == nil || !looksLikeLogin(start) {
            // Своя очистка внутри входа: штамп обновляем, иначе abort
            // принял бы её за внешний wipe.
            clearSessionLocked()
            stamp = stateLock.withLock { sessionStamp }
            start = try await fetch("/")
            try abortIfSessionCleared(stamp)
            // После очистки cookie страница обязана быть формой входа:
            // CSRF на кабинете без LoginForm ещё не значит, что можно слать пароль.
            if !reloginShowsLoginForm(start) {
                return .failure(message: "Не удалось открыть форму входа кабинета")
            }
            csrf = csrfFrom(start.html)
        }
        guard let csrf else {
            return .failure(message: "Не удалось получить CSRF-токен кабинета")
        }
        if hasCaptcha(start.html) {
            return .failure(message: "Кабинет запросил капчу — откройте сайт в браузере")
        }
        let response: CabinetPage
        do {
            response = try await submit(
                "/api.php?r=site/login",
                fields: [
                    ("LoginForm[login]", login),
                    ("LoginForm[password]", password),
                    ("YII_CSRF_TOKEN", csrf),
                    ("yt0", "Enter"),
                ],
                referer: CabinetEndpoint.baseURL + "/",
                tolerateAuthError: true
            )
        } catch is SessionExpiredError {
            // Кабинет отвечает 401 на неверные данные, а 401 со страницей
            // входа общий разбор считает истёкшей сессией. На форме входа
            // это именно неверный логин/пароль.
            return .failure(message: "Неверный логин или пароль")
        }
        try abortIfSessionCleared(stamp)
        if looksLikeLogin(response) {
            // Капча после POST — не неверный пароль: честно объясняем причину.
            if hasCaptcha(response.html) {
                return .failure(message: "Кабинет запросил капчу — откройте сайт в браузере")
            }
            return .failure(message: messageFrom(response.html) ?? "Неверный логин или пароль")
        }
        if looksLikePasswordChange(response) {
            let pending = parsePasswordForm(response.html, login: login, fallbackCsrf: csrf)
                ?? fallbackPasswordForm(login: login, csrf: csrf)
            guard let pending else {
                return .failure(message: "Не удалось разобрать форму смены пароля")
            }
            let token = UUID().uuidString
            guard rememberPending(token: token, pending: pending.1, stamp: stamp) else {
                throw CancellationError()
            }
            return .passwordChangeRequired(pendingToken: token, form: pending.0)
        }
        do {
            let dashboard = try await loadDashboard(stamp: stamp)
            try abortIfSessionCleared(stamp)
            try writeCachedDashboard(dashboard, stamp: stamp)
            return .success(
                token: UUID().uuidString,
                balance: dashboard.balance,
                accounts: dashboard.accounts
            )
        } catch is PasswordChangeRequiredError {
            let form = try await passwordChangeForm()
            try abortIfSessionCleared(stamp)
            let token = UUID().uuidString
            let pending = PendingChange(
                login: login,
                action: form.action,
                csrf: form.csrf,
                r: form.r,
                submitName: form.submitName,
                submitValue: form.submitValue
            )
            guard rememberPending(token: token, pending: pending, stamp: stamp) else {
                throw CancellationError()
            }
            return .passwordChangeRequired(pendingToken: token, form: form)
        } catch is SessionExpiredError {
            return .failure(message: "Неверный логин или пароль")
        }
    }

    func changePassword(
        pendingToken: String,
        currentPassword: String,
        newPassword: String,
        confirmPassword: String
    ) async throws -> LoginResult {
        try await withLoginLock {
            try await changePasswordLocked(
                pendingToken: pendingToken,
                currentPassword: currentPassword,
                newPassword: newPassword,
                confirmPassword: confirmPassword
            )
        }
    }

    private func changePasswordLocked(
        pendingToken: String,
        currentPassword: String,
        newPassword: String,
        confirmPassword: String
    ) async throws -> LoginResult {
        let pending = stateLock.withLock { () -> PendingChange? in
            guard pendingChangeBelongsToSession(tokenStamp: pendingStamp[pendingToken], sessionStamp: sessionStamp) else { return nil }
            return pendingChanges[pendingToken]
        }
        guard let pending else {
            return .failure(message: "Нет активной сессии смены пароля")
        }
        let stamp = stateLock.withLock { sessionStamp }
        if newPassword != confirmPassword {
            return .failure(message: "Пароли не совпадают")
        }
        if newPassword.count < 6 {
            return .failure(message: "Пароль не должен быть меньше 6 символов")
        }
        let response = try await submit(
            pending.action,
            fields: [
                ("pass", currentPassword),
                ("newpass", newPassword),
                ("newpassconfirm", confirmPassword),
                ("YII_CSRF_TOKEN", pending.csrf),
                ("r", pending.r),
                (pending.submitName, pending.submitValue),
            ],
            referer: CabinetEndpoint.baseURL + "/api.php?r=password/index"
        )
        try abortIfSessionCleared(stamp)
        if looksLikeLogin(response) {
            // Уже держим loginMutex: login() здесь дал бы дедлок.
            let result = try await loginAfterPasswordChange(
                loginName: pending.login,
                newPassword: newPassword,
                currentPassword: currentPassword
            )
            try abortIfSessionClearedUnlessOwnRelogin(stamp)
            try await restorePendingOnFailure(result, token: pendingToken, pending: pending, stamp: stamp)
            return result
        }
        let stillOnForm = Soup.parse(response.html)?
            .getElementsByAttributeValueOrEmpty("name", "newpass")
            .isEmpty == false
        if stillOnForm {
            // Старый CSRF после отказа уже недействителен: без свежего токена
            // pending не восстанавливаем.
            if let freshCsrf = csrfFrom(response.html),
               let refreshed = parsePasswordForm(
                response.html,
                login: pending.login,
                fallbackCsrf: freshCsrf
               )?.1 {
                try abortIfSessionCleared(stamp)
                _ = rememberPending(token: pendingToken, pending: refreshed, stamp: stamp)
            } else {
                clearPending(token: pendingToken)
            }
            return .failure(
                message: messageFrom(response.html) ?? errorText(response.html) ?? "Не удалось сменить пароль"
            )
        }
        let result = try await loginAfterPasswordChange(
            loginName: pending.login,
            newPassword: newPassword,
            currentPassword: currentPassword
        )
        try abortIfSessionClearedUnlessOwnRelogin(stamp)
        try await restorePendingOnFailure(result, token: pendingToken, pending: pending, stamp: stamp)
        return result
    }

    func passwordChangeForm() async throws -> PasswordChangeForm {
        let page = try await fetch("/api.php?r=password")
        if looksLikeLogin(page) { throw SessionExpiredError() }
        let csrf = csrfFrom(page.html)
        if let form = parsePasswordForm(page.html, login: "", fallbackCsrf: csrf)?.0 {
            return form
        }
        if let form = fallbackPasswordForm(login: "", csrf: csrf)?.0 {
            return form
        }
        throw CabinetFailure(message: "Не удалось разобрать форму смены пароля")
    }

    func continueWithCurrentPassword() async throws -> LoginResult {
        // Кэш мог хранить кабинет до требования смены пароля: проверяем заново.
        let stamp = stateLock.withLock { sessionStamp }
        try writeCachedDashboard(nil, stamp: stamp)
        do {
            let board = try await dashboard()
            return .success(token: UUID().uuidString, balance: board.balance, accounts: board.accounts)
        } catch is PasswordChangeRequiredError {
            return .failure(message: "Кабинет всё ещё требует смены пароля")
        } catch is SessionExpiredError {
            return .failure(message: "Сессия кабинета истекла")
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return .failure(message: cabinetMessage(error, fallback: "Не удалось продолжить без смены пароля"))
        }
    }

    func changePasswordInSession(
        form: PasswordChangeForm,
        currentPassword: String,
        newPassword: String,
        confirmPassword: String,
        loginName: String
    ) async throws -> PasswordChangeResult {
        try await withLoginLock {
            try await changePasswordInSessionLocked(
                form: form,
                currentPassword: currentPassword,
                newPassword: newPassword,
                confirmPassword: confirmPassword,
                loginName: loginName
            )
        }
    }

    private func changePasswordInSessionLocked(
        form: PasswordChangeForm,
        currentPassword: String,
        newPassword: String,
        confirmPassword: String,
        loginName: String
    ) async throws -> PasswordChangeResult {
        if newPassword != confirmPassword {
            return .failure(message: "Пароли не совпадают")
        }
        if newPassword.count < 6 {
            return .failure(message: "Пароль не должен быть меньше 6 символов")
        }
        let stamp = stateLock.withLock { sessionStamp }
        let response = try await submit(
            form.action,
            fields: [
                ("pass", currentPassword),
                ("newpass", newPassword),
                ("newpassconfirm", confirmPassword),
                ("YII_CSRF_TOKEN", form.csrf),
                ("r", form.r),
                (form.submitName, form.submitValue),
            ],
            referer: CabinetEndpoint.baseURL + "/api.php?r=password/index"
        )
        try abortIfSessionCleared(stamp)
        if looksLikeLogin(response) {
            let result = try await loginAfterPasswordChange(
                loginName: loginName,
                newPassword: newPassword,
                currentPassword: currentPassword
            )
            try abortIfSessionClearedUnlessOwnRelogin(stamp)
            return result.asPasswordChange()
        }
        let stillOnForm = Soup.parse(response.html)?
            .getElementsByAttributeValueOrEmpty("name", "newpass")
            .isEmpty == false
        if stillOnForm {
            let detail = messageFrom(response.html) ?? errorText(response.html)
            // Свежий CSRF берём только из ответа: старый токен формы уже мог истечь.
            let refreshed = csrfFrom(response.html).flatMap { fresh in
                parsePasswordForm(
                    response.html,
                    login: loginName,
                    fallbackCsrf: fresh
                )?.0
            }
            return .failure(message: detail ?? "Не удалось сменить пароль", form: refreshed)
        }
        try writeCachedDashboard(nil, stamp: stamp)
        let result = try await loginAfterPasswordChange(
            loginName: loginName,
            newPassword: newPassword,
            currentPassword: currentPassword
        )
        try abortIfSessionClearedUnlessOwnRelogin(stamp)
        return result.asPasswordChange()
    }

    func dashboard() async throws -> Dashboard {
        let stamp = stateLock.withLock { sessionStamp }
        let cached = stateLock.withLock { cachedDashboard }
        if let cached { return cached }
        let loaded = try await loadDashboard(stamp: stamp)
        try abortIfSessionCleared(stamp)
        try writeCachedDashboard(loaded, stamp: stamp)
        return loaded
    }

    func payments(from: String? = nil, to: String? = nil) async throws -> PaymentsResponse {
        // История запрашивается и после зачисления: кэш кабинета устарел.
        let stamp = stateLock.withLock { sessionStamp }
        try writeCachedDashboard(nil, stamp: stamp)
        let history = try await fetch(historyURL("/api.php?r=payment/history", from: from, to: to))
        if looksLikeLogin(history) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(history)
        let promised = try await fetch(historyURL("/api.php?r=payment/promisedhistory", from: from, to: to))
        if looksLikeLogin(promised) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(promised)
        let items = try parsePayments(history.html)
        let promisedItems = try parsePayments(promised.html)
        if items.isEmpty, let message = errorText(history.html) {
            throw CabinetFailure(message: message)
        }
        if promisedItems.isEmpty, let message = errorText(promised.html) {
            throw CabinetFailure(message: message)
        }
        return PaymentsResponse(items: items, promised: promisedItems)
    }

    /// Страница «Состояние счёта»: строки текущего месяца уже в HTML, без AJAX.
    func invoiceMonthTotals() async throws -> InvoiceMonthTotals {
        let page = try await fetch("/api.php?r=invoice/info")
        if looksLikeLogin(page) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(page)
        return parseInvoiceMonthTotals(page.html)
    }

    /// Форма «Расход средств». Договор на первом GET часто «Все договоры»,
    /// список учёток появляется после GET с параметрами фильтра.
    func invoiceChargesForm() async throws -> InvoiceChargesForm {
        try await invoiceChargesPage().form
    }

    /// Как Android: форма и строки текущего месяца с одной страницы кабинета.
    func invoiceChargesPage() async throws -> InvoiceChargesPage {
        let page = try await fetch("/api.php?r=invoice/charges")
        if looksLikeLogin(page) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(page)
        var html = page.html
        var form = parseInvoiceChargesForm(html)
        // `??` wraps the right side in an autoclosure, which cannot await.
        let agrmid: String?
        if let parsed = form.agrmid {
            agrmid = parsed
        } else {
            agrmid = try? await currentAgreementId()
        }
        let period = spendMonthPeriodValue(form.period ?? currentSpendMonth())
        if let agrmid, !agrmid.isEmpty, agrmid != "0" {
            let filled = try await fetchCharges(agrmid: agrmid, vgid: "0", period: period)
            if looksLikeLogin(filled) { throw SessionExpiredError() }
            try await ensureNotPasswordChange(filled)
            html = filled.html
            form = parseInvoiceChargesForm(html)
            if form.agrmid == nil { form.agrmid = agrmid }
        }
        if form.contractNumber == nil && form.agrmid == nil {
            throw CabinetFailure(message: errorText(page.html) ?? "Не удалось загрузить расход средств")
        }
        return InvoiceChargesPage(form: form, result: parseInvoiceCharges(html))
    }

    /// GET «Применить»: кабинет только показывает расход выбранного месяца.
    func invoiceCharges(agrmid: String, vgid: String, period: String) async throws -> InvoiceChargesResult {
        let page = try await fetchCharges(agrmid: agrmid, vgid: vgid, period: period)
        if looksLikeLogin(page) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(page)
        let parsed = parseInvoiceCharges(page.html)
        if parsed.rows.isEmpty, let message = errorText(page.html) {
            throw CabinetFailure(message: message)
        }
        return parsed
    }

    private func fetchCharges(agrmid: String, vgid: String, period: String) async throws -> CabinetPage {
        let url = try queryURL(
            "/api.php?r=invoice/charges",
            items: invoiceChargesApplyItems(agrmid: agrmid, vgid: vgid, period: period)
        )
        return try await fetch(url.absoluteString)
    }

    /**
     * Только история платежей — лёгкий запрос для частых проверок зачисления:
     * полный payments() тянет ещё и историю обещанных платежей.
     */
    func paymentHistory() async throws -> [Payment] {
        // История запрашивается и после зачисления: кэш кабинета устарел.
        let stamp = stateLock.withLock { sessionStamp }
        try writeCachedDashboard(nil, stamp: stamp)
        let history = try await fetch("/api.php?r=payment/history")
        if looksLikeLogin(history) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(history)
        let items = try parsePayments(history.html)
        if items.isEmpty, let message = errorText(history.html) {
            throw CabinetFailure(message: message)
        }
        return items
    }

    func paymentForm() async throws -> PaymentFormInfo {
        let page = try await fetch("/api.php?r=payment/pay")
        if looksLikeLogin(page) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(page)
        if let form = parsePaymentForm(page.html) { return form }
        throw CabinetFailure(message: errorText(page.html) ?? "Не удалось загрузить форму оплаты")
    }

    func promisedPayment() async throws -> PromisedPaymentInfo {
        let agrmid = try await currentAgreementId()
        let url = try queryURL(
            "/api.php?r=payment/promised",
            items: [
                URLQueryItem(name: "step", value: "1"),
                URLQueryItem(name: "params[1][agrmid]", value: agrmid),
            ]
        )
        let page = try await fetch(url.absoluteString)
        if looksLikeLogin(page) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(page)
        if let info = parsePromisedInfo(page.html) { return info }
        throw CabinetFailure(message: promisedErrorMessage(page.html))
    }

    func submitPayment(sum: String, email: String) async throws -> String {
        guard let amount = cabinetAmount(sum) else {
            throw CabinetFailure(message: "Неверная сумма платежа")
        }
        let receiptEmail = try receiptEmailOrThrow(email)
        let form = try await paymentForm()
        guard let csrf = form.csrf else {
            throw CabinetFailure(message: "Не удалось получить CSRF-токен оплаты")
        }
        guard let agrmid = form.agrmid else {
            throw CabinetFailure(message: "Не удалось определить договор")
        }
        let page = try await submit(
            "/api.php?r=payment/paymaster",
            fields: [
                ("params[2][sum]", amount),
                ("params[2][agrmid]", agrmid),
                ("step", "2"),
                ("YII_CSRF_TOKEN", csrf),
                ("email", receiptEmail),
                ("mobile", ""),
                ("yt0", "Оплатить"),
            ],
            referer: CabinetEndpoint.baseURL + "/api.php?r=payment/pay",
            gateway: true
        )
        if looksLikeLogin(page) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(page)
        if let finalURL = URL(string: page.url), finalURL.scheme?.lowercased() == "http" {
            // Ввод карты допустим только на HTTPS: http-страницу шлюза не открываем.
            throw CabinetFailure(message: "Платёжный шлюз открыт по незащищённому адресу")
        }
        if let finalURL = URL(string: page.url),
           finalURL.scheme?.lowercased() == "https",
           finalURL.host?.caseInsensitiveCompare(CabinetEndpoint.host) != .orderedSame {
            let stamp = stateLock.withLock { sessionStamp }
            try writeCachedDashboard(nil, stamp: stamp)
            return page.url
        }
        // Шлюз иногда отвечает 200 и уводит meta-refresh, без Location.
        if let refreshed = paymentGatewayRefreshURL(page.html, base: URL(string: page.url) ?? cabinetURL("/")!),
           refreshed.scheme?.lowercased() == "https",
           refreshed.host?.caseInsensitiveCompare(CabinetEndpoint.host) != .orderedSame {
            let stamp = stateLock.withLock { sessionStamp }
            try writeCachedDashboard(nil, stamp: stamp)
            return refreshed.absoluteString
        }
        if let rejection = paymentRejection(page.html) {
            throw CabinetFailure(message: rejection)
        }
        throw CabinetFailure(message: errorText(page.html) ?? "Кабинет не перенаправил на платёжный шлюз")
    }

    func submitPromisedPayment(info: PromisedPaymentInfo, sum: String) async throws -> String {
        let amount = try validatePromisedAmount(sum, info: info)
        guard let csrf = info.csrf else {
            throw CabinetFailure(message: "Не удалось получить CSRF-токен платежа")
        }
        guard let agrmid = info.agrmid else {
            throw CabinetFailure(message: "Не удалось определить договор")
        }
        let page = try await submit(
            "/api.php?r=payment/promised",
            fields: [
                ("params[2][sum]", amount),
                ("params[1][agrmid]", agrmid),
                ("step", "2"),
                ("YII_CSRF_TOKEN", csrf),
                ("yt0", "Оплатить"),
            ],
            referer: CabinetEndpoint.baseURL + "/api.php?r=payment/promised"
        )
        if looksLikeLogin(page) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(page)
        if promisedPaymentSucceeded(page.html, url: page.url) {
            let stamp = stateLock.withLock { sessionStamp }
            try writeCachedDashboard(nil, stamp: stamp)
            return promisedPaymentSuccessMessage
        }
        throw CabinetFailure(message: errorText(page.html) ?? "Не удалось провести обещанный платеж")
    }

    // MARK: Смена тарифного плана

    /** step=1: учётные записи активной сессии, по которым доступна смена тарифа. */
    func tariffChangeAccounts() async throws -> [TariffChangeAccount] {
        let page = try await fetch("/api.php?r=internet/tariffChanging&step=1")
        if looksLikeLogin(page) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(page)
        let accounts = parseTariffChangeAccounts(page.html)
        guard !accounts.isEmpty else {
            throw CabinetFailure(message: "Смена тарифа недоступна для этого аккаунта")
        }
        return accounts
    }

    /** step=2: тарифы, доступные для смены у выбранной учётной записи. */
    func tariffOptions(vgid: String) async throws -> [TariffOption] {
        let page = try await fetch("/api.php?r=internet/tariffChanging&step=2&params%5B2%5D%5Bvgid%5D=\(vgid)")
        if looksLikeLogin(page) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(page)
        let options = parseTariffOptions(page.html)
        guard !options.isEmpty else {
            throw CabinetFailure(message: "Тарифы, доступные для смены, не найдены")
        }
        return options
    }

    /** step=3: страница подтверждения — учётная запись, тариф, дата по умолчанию. */
    func tariffChangeInfo(vgid: String, tarid: String) async throws -> TariffChangeInfo {
        let path = "/api.php?r=internet/tariffChanging&step=3&params%5B2%5D%5Bvgid%5D=\(vgid)&params%5B3%5D%5Btarid%5D=\(tarid)"
        let page = try await fetch(path)
        if looksLikeLogin(page) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(page)
        guard let info = parseTariffChangeInfo(page.html) else {
            throw CabinetFailure(message: "Не удалось разобрать форму смены тарифа")
        }
        return info
    }

    /** POST step=4: планирует смену тарифа на выбранную дату. */
    /// Планирует смену тарифа на выбранную дату. Сайт отправляет эту форму
    /// GET-ом (у формы нет method, только поля), без CSRF: повторяем точный
    /// запрос браузера, а не POST с телом.
    func submitTariffChange(vgid: String, tarid: String, date: String) async throws -> String {
        var components = URLComponents(string: CabinetEndpoint.baseURL + "/api.php")
        components?.queryItems = [
            URLQueryItem(name: "params[4][changetime]", value: date),
            URLQueryItem(name: "yt0", value: "Сменить"),
            URLQueryItem(name: "step", value: "4"),
            URLQueryItem(name: "params[2][vgid]", value: vgid),
            URLQueryItem(name: "params[3][tarid]", value: tarid),
            URLQueryItem(name: "r", value: "internet/tariffChanging"),
        ]
        guard let url = components?.url else {
            throw CabinetFailure(message: CabinetEndpoint.unsafeRedirect)
        }
        let response = try await fetch(url.absoluteString)
        if looksLikeLogin(response) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(response)
        // Успех — только положительный маркер или возврат на step=1.
        // Отсутствие changeTarBtn само по себе ничего не доказывает.
        if !tariffChangeSucceeded(response.html, url: response.url) {
            throw CabinetFailure(message: errorText(response.html) ?? "Не удалось запланировать смену тарифа")
        }
        // Тариф сменится — закэшированный баланс/услуги уже неактуальны.
        let stamp = stateLock.withLock { sessionStamp }
        try writeCachedDashboard(nil, stamp: stamp)
        return "Смена тарифного плана запланирована"
    }

    func profile() async throws -> ProfileInfo {
        let page = try await fetch("/api.php?r=profile/index")
        if looksLikeLogin(page) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(page)
        let info = parseProfile(page.html)
        if info.fio == nil && info.phone == nil && info.address == nil && info.addressDetail == nil {
            throw CabinetFailure(message: errorText(page.html) ?? "Кабинет вернул пустую страницу профиля")
        }
        return info
    }

    func voluntaryBlockForm() async throws -> VoluntaryBlockForm {
        let agrmid = try await currentAgreementId()
        let base = try queryURL(
            "/api.php?r=invoice/voluntary",
            items: [
                URLQueryItem(name: "step", value: "1"),
                URLQueryItem(name: "params[1][agrmid]", value: agrmid),
            ]
        )
        var page = try await fetch(base.absoluteString)
        if looksLikeLogin(page) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(page)
        let selected = Soup.parse(page.html)?.first("#params_1_vgid")?.attrText("value")
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if selected.isEmpty || selected == "0" {
            let options = Soup.parse(page.html)?.sel("#locationvg_id option") ?? []
            let first = options.compactMap { option -> String? in
                let value = option.attrText("value").trimmingCharacters(in: .whitespacesAndNewlines)
                return (value.isEmpty || value == "0") ? nil : value
            }.first
            guard let first else {
                throw CabinetFailure(message: "Добровольная блокировка недоступна для этого аккаунта")
            }
            var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
            var items = components?.queryItems ?? []
            items.append(URLQueryItem(name: "params[1][vgid]", value: first))
            components?.queryItems = items
            guard let next = components?.url else {
                throw CabinetFailure(message: "Добровольная блокировка недоступна для этого аккаунта")
            }
            page = try await fetch(next.absoluteString)
            if looksLikeLogin(page) { throw SessionExpiredError() }
            try await ensureNotPasswordChange(page)
        }
        if let form = parseVoluntaryBlockForm(page.html) { return form }
        throw CabinetFailure(message: "Добровольная блокировка недоступна для этого аккаунта")
    }

    func submitVoluntaryBlock(
        form: VoluntaryBlockForm,
        startDate: String,
        endDate: String,
        duration: Int
    ) async throws -> VoluntaryBlockResult {
        guard let csrf = form.csrf else {
            return .failure(message: "Не удалось получить CSRF-токен")
        }
        guard let agrmid = form.agrmid else {
            return .failure(message: "Не удалось определить договор")
        }
        guard let vgid = form.vgid else {
            return .failure(message: "Не удалось определить учётную запись")
        }
        let referer = try queryURL(
            "/api.php?r=invoice/voluntary",
            items: [
                URLQueryItem(name: "step", value: "1"),
                URLQueryItem(name: "params[1][agrmid]", value: agrmid),
            ]
        )
        let page = try await submit(
            "/api.php?r=invoice/voluntary",
            fields: [
                ("params[2][dtfrom]", startDate),
                ("params[2][duration]", String(duration)),
                ("params[2][dtto]", endDate),
                ("yt0", "Назначить блокировку"),
                ("YII_CSRF_TOKEN", csrf),
                ("step", "2"),
                ("params[1][vgid]", vgid),
                ("params[1][agrmid]", agrmid),
            ],
            referer: referer.absoluteString
        )
        if looksLikeLogin(page) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(page)
        if let preview = parseVoluntaryBlockPreview(page.html) {
            return .needConfirm(preview)
        }
        return .failure(message: errorText(page.html) ?? "Не удалось подготовить блокировку")
    }

    func confirmVoluntaryBlock(_ preview: VoluntaryBlockPreview) async throws -> VoluntaryBlockResult {
        guard let csrf = preview.csrf else {
            return .failure(message: "Не удалось получить CSRF-токен")
        }
        guard let done = preview.done else {
            return .failure(message: "Не удалось получить параметры подтверждения")
        }
        guard let from = preview.from, !from.isEmpty else {
            return .failure(message: "Не удалось получить дату начала блокировки")
        }
        guard let to = preview.to, !to.isEmpty else {
            return .failure(message: "Не удалось получить дату окончания блокировки")
        }
        guard let duration = preview.duration, !duration.isEmpty else {
            return .failure(message: "Не удалось получить период блокировки")
        }
        guard let vgid = preview.vgid, !vgid.isEmpty else {
            return .failure(message: "Не удалось определить учётную запись")
        }
        guard let agrmid = preview.agrmid, !agrmid.isEmpty else {
            return .failure(message: "Не удалось определить договор")
        }
        let page = try await submit(
            "/api.php?r=invoice/voluntary",
            fields: [
                ("YII_CSRF_TOKEN", csrf),
                ("params[3][done]", done),
                ("step", "3"),
                ("params[2][dtfrom]", from),
                ("params[2][duration]", duration),
                ("params[2][dtto]", to),
                ("params[1][vgid]", vgid),
                ("params[1][agrmid]", agrmid),
                ("yt0", "Подтвердить"),
            ],
            referer: CabinetEndpoint.baseURL + "/api.php?r=invoice/voluntary"
        )
        if looksLikeLogin(page) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(page)
        if parseVoluntaryBlockPreview(page.html) != nil {
            return .failure(message: "Подтверждение не было принято кабинетом")
        }
        if let error = errorText(page.html) {
            return .failure(message: error)
        }
        if let success = voluntaryBlockSuccessMessage(page.html) {
            let stamp = stateLock.withLock { sessionStamp }
            try writeCachedDashboard(nil, stamp: stamp)
            return .success(message: success)
        }
        return .failure(message: "Кабинет не подтвердил блокировку. Проверьте список запланированных блокировок")
    }

    /// GET страницы «Доступный интернет». Форму подключения не отправляет.
    func availableInternetPage() async throws -> AvailableInternetPage {
        let page = try await fetch(availableInternetPagePath)
        if looksLikeLogin(page) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(page)
        guard let parsed = parseAvailableInternetPage(page.html) else {
            throw CabinetFailure(message: errorText(page.html) ?? "Не удалось загрузить услугу «Доступный интернет»")
        }
        return parsed
    }

    /// GET `internet/addSocialService`, затем тот же переход, что делает сайт:
    /// открыть «Мои аккаунты». Вызывать только по явному нажатию.
    func connectAvailableInternet() async throws -> Dashboard {
        let stamp = stateLock.withLock { sessionStamp }
        try writeCachedDashboard(nil, stamp: stamp)
        let request = availableInternetConnectRequest()
        do {
            let page = try await fetch(
                request.path,
                referer: CabinetEndpoint.baseURL + availableInternetPagePath,
                ajax: true
            )
            if looksLikeLogin(page) { throw SessionExpiredError() }
            try await ensureNotPasswordChange(page)
        } catch is SessionExpiredError {
            throw SessionExpiredError()
        } catch is CancellationError {
            throw CancellationError()
        } catch let required as PasswordChangeRequiredError {
            throw required
        } catch {
            // Сайт в `complete` всё равно открывает account/index.
        }
        try abortIfSessionCleared(stamp)
        return try await dashboard()
    }

    func clearSession() {
        // Синхронный вызов с UI: mutex здесь не ждём, иначе MainActor
        // мог бы встать, пока login держит замок. Штамп отменяет запись
        // cookie уже идущим входом.
        clearSessionLocked()
    }

    private func clearSessionLocked() {
        // Сначала штамп и поколение jar, потом очистка: запрос, который ещё
        // в сети, увидит чужое поколение и не запишет cookie после выхода.
        stateLock.withLock {
            sessionStamp += 1
            pendingChanges.removeAll()
            pendingStamp.removeAll()
            cachedDashboard = nil
            agreementId = nil
        }
        cookies.removeAll()
    }

    private func abortIfSessionCleared(_ stamp: Int) throws {
        let current = stateLock.withLock { sessionStamp }
        if current != stamp {
            throw CancellationError()
        }
    }

    /// Повторный вход после смены пароля сам поднимает штамп через
    /// clearSessionLocked. Чужой wipe поднимает его ещё раз — тогда отмена.
    private func abortIfSessionClearedUnlessOwnRelogin(_ stamp: Int) throws {
        let current = stateLock.withLock { sessionStamp }
        if current != stamp && current != stamp + 1 {
            throw CancellationError()
        }
    }

    private func writeCachedDashboard(_ dashboard: Dashboard?, stamp: Int) throws {
        try abortIfSessionCleared(stamp)
        stateLock.withLock { cachedDashboard = dashboard }
    }

    private func writeAgreementId(_ agrmid: String?, stamp: Int) throws {
        try abortIfSessionCleared(stamp)
        stateLock.withLock { agreementId = agrmid }
    }

    private func clearPending(token: String) {
        stateLock.withLock {
            pendingChanges[token] = nil
            pendingStamp[token] = nil
        }
    }

    private func loginAfterPasswordChange(
        loginName: String,
        newPassword: String,
        currentPassword: String?
    ) async throws -> LoginResult {
        let verified = try await attemptLogin(loginName, newPassword)
        if case .success = verified { return verified }
        if case .passwordChangeRequired = verified {
            return .failure(
                message: "Пароль изменён, но кабинет требует сменить его ещё раз. Войдите с новым паролем.",
                passwordChanged: true
            )
        }
        let newPasswordError: String
        if case .failure(let message, _) = verified {
            newPasswordError = message
        } else {
            newPasswordError = "нет связи с кабинетом"
        }
        if let currentPassword, !currentPassword.isEmpty, currentPassword != newPassword {
            let oldPassword = try await attemptLogin(loginName, currentPassword)
            if case .success = oldPassword {
                return .failure(
                    message: "Кабинет не принял новый пароль. Пароль не изменён: \(newPasswordError)",
                    passwordChanged: false
                )
            }
        }
        return .failure(
            message: "Не удалось подтвердить смену пароля: \(newPasswordError)",
            passwordChanged: false
        )
    }

    private func attemptLogin(_ loginName: String, _ password: String) async throws -> LoginResult {
        do {
            // Вызывается из смены пароля, которая уже держит loginMutex.
            return try await loginLocked(login: loginName, password: password)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return .failure(message: cabinetMessage(error, fallback: "нет связи с кабинетом"))
        }
    }

    private func restorePendingOnFailure(
        _ result: LoginResult,
        token: String,
        pending: PendingChange,
        stamp: Int
    ) async throws {
        if shouldRestorePendingChange(result) {
            // Старый CSRF после повторного входа недействителен: форму
            // перечитываем и без свежего токена pending не воскрешаем.
            let form = try? await passwordChangeForm()
            try abortIfSessionClearedUnlessOwnRelogin(stamp)
            guard let form, !form.csrf.isEmpty else {
                clearPending(token: token)
                return
            }
            let refreshed = PendingChange(
                login: pending.login,
                action: form.action,
                csrf: form.csrf,
                r: form.r,
                submitName: form.submitName,
                submitValue: form.submitValue
            )
            let writeStamp = stateLock.withLock { sessionStamp }
            _ = rememberPending(token: token, pending: refreshed, stamp: writeStamp)
        } else if case .success = result {
            // Пароль сменён: старый pending с CSRF больше не нужен.
            clearPending(token: token)
        } else if case .failure(_, let changed) = result, changed {
            clearPending(token: token)
        }
    }

    /// Pending пишем только если сессия та же, в которой его выдали.
    @discardableResult
    private func rememberPending(token: String, pending: PendingChange, stamp: Int) -> Bool {
        stateLock.withLock {
            guard pendingWriteStillCurrent(capturedStamp: stamp, sessionStamp: sessionStamp) else {
                return false
            }
            pendingChanges[token] = pending
            pendingStamp[token] = stamp
            return true
        }
    }

    private func currentAgreementId() async throws -> String {
        let stamp = stateLock.withLock { sessionStamp }
        let cached = stateLock.withLock { agreementId }
        if let cached { return cached }
        let page = try await fetch("/api.php?r=account/index")
        try abortIfSessionCleared(stamp)
        if looksLikeLogin(page) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(page)
        try abortIfSessionCleared(stamp)
        let agrmid = parseAccountMeta(page.html).agrmid
        try writeAgreementId(agrmid, stamp: stamp)
        guard let agrmid else {
            throw CabinetFailure(message: "Не удалось определить номер договора")
        }
        return agrmid
    }

    private func loadDashboard(stamp: Int) async throws -> Dashboard {
        let page = try await fetch("/api.php?r=account/index")
        try abortIfSessionCleared(stamp)
        if looksLikeLogin(page) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(page)
        try abortIfSessionCleared(stamp)
        let dashboard = try await buildDashboard(page.html, stamp: stamp)
        if dashboard.balance.balance == nil {
            throw CabinetFailure(message: "Кабинет вернул неожиданную страницу")
        }
        return dashboard
    }

    private func buildDashboard(_ indexHTML: String, stamp: Int) async throws -> Dashboard {
        let meta = parseAccountMeta(indexHTML)
        if let agrmid = meta.agrmid {
            try writeAgreementId(agrmid, stamp: stamp)
        }
        // Нет ссылки на услуги (url/crf/agrmid) — неполный dashboard, а не
        // «услуг нет»: баланс с пустым списком ломал тариф/блокировку.
        guard let url = meta.url, let crf = meta.crf, let agrmid = meta.agrmid else {
            throw CabinetFailure(
                message: errorText(indexHTML) ?? "Не удалось загрузить список услуг кабинета"
            )
        }
        let grid = try await submit(
            url,
            fields: [
                ("agrmid", agrmid),
                ("YII_CSRF_TOKEN", crf),
            ],
            referer: CabinetEndpoint.baseURL + "/api.php?r=account/index",
            ajax: true
        )
        if looksLikeLogin(grid) { throw SessionExpiredError() }
        try await ensureNotPasswordChange(grid)
        let accounts = try parseVgroups(grid.html)
        return Dashboard(balance: parseBalance(indexHTML) ?? BalanceResponse(), accounts: accounts)
    }

    private func fetch(_ path: String, referer: String? = nil, ajax: Bool = false) async throws -> CabinetPage {
        let stamp = stateLock.withLock { sessionStamp }
        let page = try await exchange(path: path, method: "GET", body: nil, referer: referer, ajax: ajax, gateway: false)
        try abortIfSessionCleared(stamp)
        return page
    }

    private func submit(
        _ path: String,
        fields: [(String, String)],
        referer: String? = nil,
        ajax: Bool = false,
        gateway: Bool = false,
        tolerateAuthError: Bool = false
    ) async throws -> CabinetPage {
        let stamp = stateLock.withLock { sessionStamp }
        let page = try await exchange(
            path: path,
            method: "POST",
            body: formBody(fields),
            referer: referer,
            ajax: ajax,
            gateway: gateway,
            tolerateAuthError: tolerateAuthError
        )
        try abortIfSessionCleared(stamp)
        return page
    }

    private func exchange(
        path: String,
        method: String,
        body: Data?,
        referer: String?,
        ajax: Bool,
        gateway: Bool,
        tolerateAuthError: Bool = false
    ) async throws -> CabinetPage {
        guard var current = cabinetURL(path) else {
            throw CabinetFailure(message: CabinetEndpoint.unsafeRedirect)
        }
        if !isCabinetURL(current) {
            throw CabinetFailure(message: CabinetEndpoint.unsafeRedirect)
        }
        // Штамп снимаем на входе: clearSession во время запроса не должен
        // принять Set-Cookie и кэш уже закрытой сессии.
        let stamp = stateLock.withLock { sessionStamp }
        // Поколение jar фиксируем до сети: clearSession во время запроса
        // не должен принять Set-Cookie уже закрытой сессии.
        let cookieGeneration = cookies.currentGeneration()
        var verb = method
        var payload = body
        for _ in 0..<20 {
            var headers = [
                "User-Agent": CabinetEndpoint.userAgent,
                "Accept-Language": CabinetEndpoint.acceptLanguage,
            ]
            if let referer { headers["Referer"] = referer }
            if ajax { headers["X-Requested-With"] = "XMLHttpRequest" }
            if verb == "POST" {
                headers["Content-Type"] = "application/x-www-form-urlencoded; charset=utf-8"
            }
            if let cookie = cookies.header(for: current) {
                headers["Cookie"] = cookie
            }
            let response = try await http.send(
                url: current,
                method: verb,
                body: verb == "GET" ? nil : payload,
                headers: headers,
                maxBytes: CabinetEndpoint.maxBytes
            )
            let parsed = cookiesFrom(response: response.http, url: current)
            try abortIfSessionCleared(stamp)
            cookies.store(parsed, for: current.host ?? "", generation: cookieGeneration)
            let code = response.http.statusCode
            if (300..<400).contains(code) {
                guard let target = resolveRedirect(
                    location: response.http.value(forHTTPHeaderField: "Location"),
                    base: current
                ) else {
                    throw httpError(code, html: decodeBody(response.data, response: response.http), url: current.absoluteString)
                }
                if !isCabinetURL(target) {
                    if gateway, let scheme = target.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                        return CabinetPage(
                            html: decodeBody(response.data, response: response.http),
                            url: target.absoluteString
                        )
                    }
                    throw CabinetFailure(message: CabinetEndpoint.unsafeRedirect)
                }
                if code == 307 || code == 308 {
                    current = target
                } else {
                    verb = "GET"
                    payload = nil
                    current = target
                }
                continue
            }
            let html = decodeBody(response.data, response: response.http)
            if !(200..<300).contains(code) {
                // Неверные данные входа: кабинет отвечает 401 страницей входа.
                // Отдаём её вызывающему, чтобы показать капчу или текст ошибки,
                // а не прятать под общим «сессия истекла».
                if tolerateAuthError, (401...403).contains(code),
                   looksLikeLogin(CabinetPage(html: html, url: response.url.absoluteString)) {
                    return CabinetPage(html: html, url: response.url.absoluteString)
                }
                // 401/403 со страницей смены пароля: отдаём реальную форму и
                // токен, а не теряем их в общем httpError.
                if (401...403).contains(code) {
                    let page = CabinetPage(html: html, url: response.url.absoluteString)
                    if looksLikePasswordChange(page) {
                        try await ensureNotPasswordChange(page)
                    }
                }
                throw httpError(code, html: html, url: response.url.absoluteString)
            }
            return CabinetPage(html: html, url: response.url.absoluteString)
        }
        throw CabinetFailure(message: CabinetEndpoint.unsafeRedirect)
    }

    private func httpError(_ code: Int, html: String, url: String) -> Error {
        switch code {
        case 401, 403:
            let page = CabinetPage(html: html, url: url)
            if looksLikeLogin(page) || looksLikePasswordChange(page) {
                return SessionExpiredError()
            }
            return CabinetFailure(
                message: "Кабинет отклонил запрос (HTTP \(code)). Обновите данные и попробуйте снова."
            )
        case 429:
            return CabinetFailure(message: "Кабинет временно ограничил запросы (HTTP 429). Попробуйте позже.")
        default:
            return CabinetFailure(message: "Кабинет вернул ошибку HTTP \(code)")
        }
    }

    private func ensureNotPasswordChange(_ page: CabinetPage) async throws {
        guard looksLikePasswordChange(page) else { return }
        // Отдаём экрану реальную форму и токен: иначе обязательная смена
        // пароля посреди сессии была бы мёртвым экраном без полей.
        let csrf = csrfFrom(page.html)
        let login = stateLock.withLock { lastLogin }
        let form = parsePasswordForm(page.html, login: login, fallbackCsrf: csrf)?.0
            ?? fallbackPasswordForm(login: login, csrf: csrf)?.0
        guard let form else {
            throw CabinetFailure(message: "Не удалось разобрать форму смены пароля")
        }
        let token = UUID().uuidString
        let stamp = stateLock.withLock { sessionStamp }
        let pending = PendingChange(
            login: login,
            action: form.action,
            csrf: form.csrf,
            r: form.r,
            submitName: form.submitName,
            submitValue: form.submitValue
        )
        guard rememberPending(token: token, pending: pending, stamp: stamp) else {
            throw CancellationError()
        }
        throw PasswordChangeRequiredError(pendingToken: token, form: form)
    }

    func historyURL(_ path: String, from: String?, to: String?) -> String {
        let cleanFrom = from?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanTo = to?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if cleanFrom.isEmpty && cleanTo.isEmpty { return path }
        var items = [
            URLQueryItem(name: "step", value: "1"),
            URLQueryItem(name: "params[1][agrmid]", value: "0"),
        ]
        if !cleanFrom.isEmpty {
            items.append(URLQueryItem(name: "params[1][dtfrom]", value: cleanFrom))
        }
        if !cleanTo.isEmpty {
            items.append(URLQueryItem(name: "params[1][dtto]", value: cleanTo))
        }
        items.append(URLQueryItem(name: "yt0", value: "Показать"))
        let url = (try? queryURL(path, items: items))?.absoluteString
        return url ?? path
    }

    private func queryURL(_ path: String, items: [URLQueryItem]) throws -> URL {
        guard let url = cabinetURL(path), var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw CabinetFailure(message: CabinetEndpoint.unsafeRedirect)
        }
        var existing = components.queryItems ?? []
        existing.append(contentsOf: items)
        components.queryItems = existing
        guard let built = components.url, isCabinetURL(built) else {
            throw CabinetFailure(message: CabinetEndpoint.unsafeRedirect)
        }
        return built
    }

    func sessionStampForTest() -> Int {
        stateLock.withLock { sessionStamp }
    }

    func cookieGenerationForTest() -> Int {
        cookies.currentGeneration()
    }

    func cookieCountForTest() -> Int {
        cookies.storedCount()
    }

    func storeCookieForTest(_ cookie: StoredCookie, generation: Int) {
        cookies.store([cookie], for: cookie.normalizedDomain, generation: generation)
    }

    func rememberDashboardForTest(_ dashboard: Dashboard, stamp: Int) -> Bool {
        (try? writeCachedDashboard(dashboard, stamp: stamp)) != nil
    }

    func cachedDashboardForTest() -> Dashboard? {
        stateLock.withLock { cachedDashboard }
    }

    func rememberAgreementIdForTest(_ agrmid: String, stamp: Int) -> Bool {
        (try? writeAgreementId(agrmid, stamp: stamp)) != nil
    }

    func agreementIdForTest() -> String? {
        stateLock.withLock { agreementId }
    }

    func pendingStampForTest(_ token: String) -> Int? {
        stateLock.withLock { pendingStamp[token] }
    }

    func rememberPendingForTest(token: String, pending: PendingChange, stamp: Int) -> Bool {
        rememberPending(token: token, pending: pending, stamp: stamp)
    }

    func clearPendingForTest(_ token: String) {
        clearPending(token: token)
    }
}

private func cabinetMessage(_ error: Error, fallback: String) -> String {
    if let failure = error as? CabinetFailure, !failure.message.isEmpty { return failure.message }
    let text = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? fallback : text
}

private extension LoginResult {
    func asPasswordChange() -> PasswordChangeResult {
        switch self {
        case .success:
            return .changed(session: self)
        case .failure(let message, let passwordChanged):
            return .failure(message: message, passwordChanged: passwordChanged)
        case .passwordChangeRequired:
            return .failure(message: "Пароль изменён, но кабинет снова запросил его смену")
        }
    }
}

func pendingChangeBelongsToSession(tokenStamp: Int?, sessionStamp: Int) -> Bool {
    tokenStamp == sessionStamp
}

/// Запись pending допустима только в то же поколение сессии, где её начали.
func pendingWriteStillCurrent(capturedStamp: Int, sessionStamp: Int) -> Bool {
    capturedStamp == sessionStamp
}

private extension Document {
    func getElementsByAttributeValueOrEmpty(_ name: String, _ value: String) -> [Element] {
        ((try? getElementsByAttributeValue(name, value))?.array()) ?? []
    }
}
