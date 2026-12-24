import BackgroundTasks
import Foundation
import UserNotifications

enum SyncSchedule {
    static let version = "news-1h-balance-6h-v1"
    static let refreshId = "tv.vidikon.lk.sync"
    static let processingId = "tv.vidikon.lk.sync-processing"
    static let newsInterval: TimeInterval = 60 * 60
    static let billingInterval: TimeInterval = 6 * 60 * 60
    static let balanceCheckDay = 20
    static let maxPaymentKeys = 500
    static let newsSnippetLength = 80
    static let balanceMarker = "agreement"
}

struct SyncDecision: Equatable {
    var checkNews: Bool
    var checkPayments: Bool
    var checkBalance: Bool
}

func syncDecision(
    now: Date,
    preferences: NotificationPreferences,
    notificationsEnabled: Bool,
    hasSubscriber: Bool,
    lastNewsCheckAt: Int64,
    lastPaymentCheckAt: Int64,
    lastBalanceCheckAt: Int64,
    balanceNotifiedCycle: String?,
    calendar input: Calendar = .current
) -> SyncDecision {
    guard notificationsEnabled, preferences.master, hasSubscriber else {
        return SyncDecision(checkNews: false, checkPayments: false, checkBalance: false)
    }
    let calendar = input
    let parts = calendar.dateComponents([.year, .month, .day], from: now)
    let monthKey = String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    let millis = Int64(now.timeIntervalSince1970 * 1000)
    let newsDue = TimeInterval(millis - lastNewsCheckAt) / 1000 >= SyncSchedule.newsInterval
    let paymentsDue = TimeInterval(millis - lastPaymentCheckAt) / 1000 >= SyncSchedule.billingInterval
    let balanceDue = TimeInterval(millis - lastBalanceCheckAt) / 1000 >= SyncSchedule.billingInterval
    let balanceWindow = (parts.day ?? 0) >= SyncSchedule.balanceCheckDay && balanceNotifiedCycle != monthKey
    return SyncDecision(
        checkNews: preferences.news && newsDue,
        checkPayments: preferences.payments && paymentsDue,
        checkBalance: preferences.balance && balanceWindow && balanceDue
    )
}

func freshVkPosts(_ posts: [VkPost], lastId: Int) -> [VkPost] {
    posts.filter { ($0.id ?? 0) > lastId }.sorted { ($0.id ?? 0) > ($1.id ?? 0) }
}

func newsDigestText(_ posts: [VkPost]) -> String {
    let ordered = posts.sorted { ($0.id ?? 0) > ($1.id ?? 0) }
    if ordered.isEmpty { return "" }
    if ordered.count == 1 { return ordered[0].text.trimmingCharacters(in: .whitespacesAndNewlines) }
    let heading = "\(ordered.count) \(pluralRecords(ordered.count)) в сообществе «Видикон»"
    let lines = ordered.map { post -> String in
        let snippet = post.text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        let clipped = snippet.count > SyncSchedule.newsSnippetLength
            ? String(snippet.prefix(SyncSchedule.newsSnippetLength))
            : String(snippet)
        return "• \(clipped)"
    }
    return ([heading] + lines).joined(separator: "\n")
}

func pluralRecords(_ count: Int) -> String {
    let last = count % 10
    let lastTwo = count % 100
    if last == 1 && lastTwo != 11 { return "новая запись" }
    if (2...4).contains(last) && !(12...14).contains(lastTwo) { return "новые записи" }
    return "новых записей"
}

func paymentKey(_ payment: Payment) -> String? {
    let id = payment.paymentId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if !id.isEmpty { return "id:\(id)" }
    // Без номера статус тоже не включаем: он меняется у той же записи
    // и давал бы повторное уведомление о том же платеже.
    return [payment.date ?? "", payment.amount ?? ""].joined(separator: "|")
}

/**
 * День платежа одним числом (ггггммдд): история кабинета хранит даты без
 * времени, поэтому «зачисление после отправки на шлюз» проверяется по дням.
 * 0 — дату прочитать не удалось: такую запись считаем совпадающей.
 */
func paymentDayNumber(_ payment: Payment?) -> Int {
    guard let date = parseCabinetDate(payment?.date) else { return 0 }
    return date.year * 10_000 + date.month * 100 + date.day
}

/**
 * Находит в истории платёж, закрывающий заявку: запись, которой ещё не было
 * в увиденных, с не отменённым статусом и датой не раньше отправки на шлюз.
 * Сумма может отличаться — на странице шлюза её можно изменить, поэтому при
 * равных днях предпочитаем совпадение суммы, а не произвольную запись.
 */
func matchPendingPayment(
    payments: [Payment],
    seenKeys: Set<String>,
    startedAt: Int64,
    expectedSum: String? = nil
) -> Payment? {
    let attemptDate = Date(timeIntervalSince1970: Double(startedAt) / 1000)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = moscowTimeZone()
    let parts = calendar.dateComponents([.year, .month, .day], from: attemptDate)
    let attemptDay = (parts.year ?? 0) * 10_000 + (parts.month ?? 0) * 100 + (parts.day ?? 0)
    let expectedAmount = parseMoney(expectedSum)
    var uniqueKeys = Set<String>()
    let candidates = payments.compactMap { payment -> (String, Payment)? in
        guard let key = paymentKey(payment), uniqueKeys.insert(key).inserted else { return nil }
        return (key, payment)
    }
    func rank(_ item: (String, Payment)) -> (Int, Int, Int64) {
        let payment = item.1
        let amount = parseMoney(payment.amount)
        let amountRank: Int
        if let expectedAmount, let amount, abs(amount - expectedAmount) < 0.005 {
            amountRank = 0
        } else {
            amountRank = 1
        }
        let id = Int64(payment.paymentId?.trimmingCharacters(in: .whitespaces) ?? "") ?? Int64.max
        // Точная сумма важнее дня: иначе более ранний платёж с другой суммой
        // закрыл бы заявку раньше совпавшей записи.
        return (amountRank, paymentDayNumber(payment), id)
    }
    return candidates
        .filter { key, payment in
            // Нечитаемая дата не доказывает зачисление после отправки на
            // шлюз: такую запись тихо покажет общее уведомление о платеже.
            let day = paymentDayNumber(payment)
            return !seenKeys.contains(key) && day != 0 && day >= attemptDay &&
                paymentIsCredited(payment.status)
        }
        .min { rank($0) < rank($1) }?.1
}

/**
 * Статус записи не говорит об отказе/отмене. Пустой или неизвестный статус
 * не отбрасываем: лучше не показать ложное зачисление, чем потерять реальный
 * платёж.
 */
func unparsedRentSkipsBalanceOnly(_ accounts: [ServiceAccount]) -> Bool {
    accounts.contains {
        !($0.rent ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && parseMoney($0.rent) == nil
    }
}

/// Неразобранный баланс или аренда не считаются проверкой: иначе метка
/// уехала бы вперёд, а предупреждение так и не посчиталось.
func balanceCheckShouldAdvance(parsedBalance: Bool, parsedRent: Bool) -> Bool {
    parsedBalance && parsedRent
}

func moscowTimeZone() -> TimeZone {
    TimeZone(identifier: "Europe/Moscow") ?? .current
}

/// Календарь баланса и месяца: сутки кабинета московские, не пояс устройства.
func moscowCabinetCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = moscowTimeZone()
    return calendar
}

func mergedSeenPaymentKeys(planned: Set<String>, current: Set<String>, known: [String]) -> Set<String> {
    mergePaymentKeys(known, planned.union(current))
}

func notificationScheduleFlagsAfterCancel() -> (submittedThisLaunch: Bool, cancelRequested: Bool) {
    (false, true)
}

func paymentIsCredited(_ status: String?) -> Bool {
    let value = status?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
    if value.isEmpty { return true }
    let failed = [
        "отклон", "отмен", "ошиб", "неуспеш", "не оплачен", "не зачислен", "возврат",
        "не принят", "не выполнен", "не провед",
    ]
    return !failed.contains { value.contains($0) }
}

struct PaymentObservation: Equatable {
    var seen: Set<String> = []
    var baselineReady: Bool = false
}

struct PaymentCheck: Equatable {
    var observation: PaymentObservation
    var text: String?
}

func observePayments(_ payments: [Payment], _ observation: PaymentObservation) -> PaymentCheck {
    let known = payments.compactMap(paymentKey)
    var next = observation
    if !observation.baselineReady {
        // Пустой ответ не фиксирует baseline: сбойный запрос вернул бы пустоту,
        // и следующая успешная история пришла бы пачкой ложных «новых» платежей.
        // Первая непустая история станет baseline молча.
        if observation.seen.isEmpty {
            guard !payments.isEmpty else { return PaymentCheck(observation: next, text: nil) }
            next.seen = mergePaymentKeys(known, [])
            next.baselineReady = true
            return PaymentCheck(observation: next, text: nil)
        }
        next.baselineReady = true
    }
    if payments.isEmpty { return PaymentCheck(observation: next, text: nil) }
    var seenKeys = Set<String>()
    var fresh: [Payment] = []
    for payment in payments {
        guard let key = paymentKey(payment), seenKeys.insert(key).inserted else { continue }
        if next.seen.contains(key) { continue }
        fresh.append(payment)
    }
    if fresh.isEmpty { return PaymentCheck(observation: next, text: nil) }
    next.seen = mergePaymentKeys(known, next.seen)
    return PaymentCheck(observation: next, text: paymentText(fresh))
}

func mergePaymentKeys(_ known: [String], _ seen: Set<String>) -> Set<String> {
    var merged: [String] = []
    var used = Set<String>()
    // Сначала ключи текущей истории: иначе лимит выкинет ещё видимый платёж,
    // и на следующей проверке он снова покажется новым.
    for key in known where used.insert(key).inserted {
        merged.append(key)
        if merged.count == SyncSchedule.maxPaymentKeys { return Set(merged) }
    }
    for key in seen.sorted() where used.insert(key).inserted {
        merged.append(key)
        if merged.count == SyncSchedule.maxPaymentKeys { break }
    }
    return Set(merged)
}

func paymentText(_ payments: [Payment]) -> String {
    let amounts = payments.map { parseMoney($0.amount) }
    // Нулевая/неразобранная сумма не должна превращаться в «0 рублей».
    if amounts.allSatisfy({ $0 != nil }), amounts.compactMap({ $0 }).reduce(0, +) > 0 {
        let total = amounts.compactMap { $0 }.reduce(0, +)
        if payments.count == 1 {
            return "Новый платёж на сумму \(formatRubles(total))"
        }
        return "\(payments.count) \(pluralNewPayments(payments.count)) на общую сумму \(formatRubles(total))"
    }
    if payments.count > 1 {
        return "Поступило \(payments.count) \(pluralNewPayments(payments.count))"
    }
    let raw = payments.first?.amount?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if !raw.isEmpty { return "Новый платёж на сумму \(raw)" }
    return "Поступил новый платёж"
}

func pluralNewPayments(_ count: Int) -> String {
    let last = count % 10
    let lastTwo = count % 100
    if last == 1 && lastTwo != 11 { return "новый платёж" }
    if (2...4).contains(last) && !(12...14).contains(lastTwo) { return "новых платежа" }
    return "новых платежей"
}

func wasChargedThisMonth(payments: [Payment], rent: Double, month: Int, year: Int) -> Bool {
    payments.contains { payment in
        guard let date = parseCabinetDate(payment.date) else { return false }
        if date.day != 1 || date.month != month || normalizeYear(date.year) != year { return false }
        // Пополнение 1-го числа не должно считаться списанием и глушить
        // предупреждение о балансе на весь месяц.
        let status = (payment.status ?? "").lowercased()
        if ["зачисл", "поступ", "пополн", "возврат"].contains(where: { status.contains($0) }) { return false }
        // Нечитаемая сумма ничего не доказывает: лучше проверить позже,
        // чем молчать месяц.
        guard let amount = parseMoney(payment.amount) else { return false }
        // Близкая к абонплате сумма, а не «любая не меньше»: иначе один
        // платёж 900 закрывал бы две услуги по 500.
        return abs(abs(amount) - rent) <= max(1, rent * 0.1)
    }
}

struct BalanceDecision: Equatable {
    var shortfall: Double?
    var cycle: String?
    var notified: Set<String>
}

func balanceDecision(
    balance: Double?,
    rents: [Double],
    payments: [Payment],
    day: Int,
    month: Int,
    year: Int,
    cycle: String?,
    notified: Set<String>
) -> BalanceDecision {
    let monthKey = String(format: "%04d-%02d", year, month)
    let kept = Set(notified.filter { $0.hasPrefix("\(monthKey)|") })
    guard let balance else {
        return BalanceDecision(shortfall: nil, cycle: cycle, notified: kept)
    }
    if day < SyncSchedule.balanceCheckDay {
        return BalanceDecision(shortfall: nil, cycle: cycle, notified: kept)
    }
    if cycle == monthKey {
        return BalanceDecision(shortfall: nil, cycle: cycle, notified: kept)
    }
    let positive = rents.filter { $0 > 0 }
    if positive.isEmpty {
        return BalanceDecision(shortfall: nil, cycle: monthKey, notified: kept)
    }
    let total = positive.reduce(0, +)
    let charged = positive.allSatisfy { wasChargedThisMonth(payments: payments, rent: $0, month: month, year: year) }
    if balance + 0.005 >= total || charged {
        return BalanceDecision(shortfall: nil, cycle: monthKey, notified: kept)
    }
    let marker = "\(monthKey)|\(SyncSchedule.balanceMarker)"
    if kept.contains(marker) {
        return BalanceDecision(shortfall: nil, cycle: monthKey, notified: kept)
    }
    return BalanceDecision(shortfall: total - balance, cycle: monthKey, notified: kept.union([marker]))
}

enum NotificationPoster {
    static let newsId = "vidikon.news"
    static let openTab = "open_tab"
    static let profileId = "profile_id"
    static let tabNews = "news"
    static let tabPayments = "payments"
    static let tabBalance = "balance"
    static let newsCategory = "vidikon_news"
    static let billingCategory = "vidikon_billing"

    /// Категории с placeholder: при скрытых превью система показывает
    /// общий текст, а не сумму, адрес и договор.
    static func previewCategories() -> Set<UNNotificationCategory> {
        [
            UNNotificationCategory(
                identifier: newsCategory,
                actions: [],
                intentIdentifiers: [],
                hiddenPreviewsBodyPlaceholder: "Новости сообщества «Видикон»",
                options: []
            ),
            UNNotificationCategory(
                identifier: billingCategory,
                actions: [],
                intentIdentifiers: [],
                hiddenPreviewsBodyPlaceholder: "Откройте Видикон, чтобы увидеть подробности",
                options: []
            ),
        ]
    }

    static func registerPreviewCategories() {
        UNUserNotificationCenter.current().setNotificationCategories(previewCategories())
    }

    static func requestPermissionFromUser() async -> Bool {
        let center = UNUserNotificationCenter.current()
        return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func notificationsAllowed() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
    }

    /// Разрешение ещё не спрашивали: первый показ системного диалога имеет
    /// смысл только в этом состоянии.
    static func needsPermissionPrompt() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus == .notDetermined
    }

    static func showNews(_ text: String) async -> Bool {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        // Заголовок из первой строки только когда строк несколько: иначе
        // title и body были бы одним и тем же текстом.
        let heading = lines.count > 1
            ? lines.first.flatMap { $0.count <= 60 ? String($0) : nil }
            : nil
        let title = heading ?? "Новость от Видикон"
        let body = (heading != nil && lines.count > 1) ? lines.dropFirst().joined(separator: "\n") : text
        return await show(
            id: newsId,
            title: title,
            body: body,
            publicText: "Новости сообщества «Видикон»",
            tab: tabNews,
            profileId: nil
        )
    }

    static func showInsufficientFunds(profileId: String, contract: String?, address: String?, shortfall: Double) async -> Bool {
        let body = [
            "Пополните баланс: не хватает \(formatRubles(shortfall))",
            profileLine(contract, address),
        ].compactMap { $0 }.joined(separator: "\n")
        return await show(
            id: "vidikon.balance.\(profileId)",
            title: "Денег недостаточно",
            body: body,
            publicText: "Проверьте баланс лицевого счёта",
            tab: tabBalance,
            profileId: profileId
        )
    }

    static func showPayment(profileId: String, contract: String?, address: String?, text: String) async -> Bool {
        let body = [text, profileLine(contract, address)].compactMap { $0 }.joined(separator: "\n")
        return await show(
            id: "vidikon.payment.\(profileId)",
            title: "Новый платёж",
            body: body,
            publicText: "Поступил новый платёж",
            tab: tabPayments,
            profileId: profileId
        )
    }

    /**
     * Подтверждение зачисления оплаты, отправленной из приложения:
     * это ответ на действие самого пользователя, поэтому не зависит
     * от переключателя «Новые платежи».
     */
    static func showPaymentCredited(profileId: String, contract: String?, address: String?, amount: Double?) async -> Bool {
        let body = [
            // Сумму может не быть в тексте истории: не показываем «0 рублей».
            amount.map { "Платёж на сумму \(formatRubles($0)) зачислен на баланс" }
                ?? "Платёж зачислен на баланс",
            profileLine(contract, address),
        ].compactMap { $0 }.joined(separator: "\n")
        return await show(
            id: "vidikon.payment.\(profileId)",
            title: "Платёж зачислен",
            body: body,
            publicText: "Платёж зачислен на баланс",
            tab: tabPayments,
            profileId: profileId
        )
    }

    static func removeProfile(_ profileId: String) {
        let ids = [
            "vidikon.payment.\(profileId)",
            "vidikon.balance.\(profileId)",
        ]
        let center = UNUserNotificationCenter.current()
        // Удаление абонента снимает и отложенные, и уже доставленные баннеры.
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    static func removeAll() {
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        center.removeAllPendingNotificationRequests()
    }

    private static func profileLine(_ contract: String?, _ address: String?) -> String? {
        let cleanContract = contract?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let cleanAddress = address?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        if cleanContract == nil && cleanAddress == nil { return nil }
        return [cleanContract.map { "Договор \($0)" }, cleanAddress].compactMap { $0 }.joined(separator: " • ")
    }

    private static func show(
        id: String,
        title: String,
        body: String,
        publicText: String,
        tab: String,
        profileId: String?
    ) async -> Bool {
        if WipeState.isPending() { return false }
        // Общий переключатель приложения: выключили — не показываем ничего.
        if !NotificationStateStore().preferences().master { return false }
        // Абонента уже нет: баннер не ставим ни в pending, ни в delivered.
        if !notificationTargetPresent(profileId: profileId) { return false }
        guard await notificationsAllowed() else { return false }
        if WipeState.isPending() || !notificationTargetPresent(profileId: profileId) { return false }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        var info: [String: Any] = [openTab: tab]
        if let profileId { info[Self.profileId] = profileId }
        content.userInfo = info
        content.threadIdentifier = tab == tabNews ? newsCategory : billingCategory
        content.categoryIdentifier = tab == tabNews ? newsCategory : billingCategory
        // subtitle виден и при скрытых превью на части версий: общий текст
        // оставляем только как запасной, тело прячет placeholder категории.
        content.subtitle = publicText
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(request)
        } catch {
            return false
        }
        if WipeState.isPending() || !notificationTargetPresent(profileId: profileId) {
            // Пока баннер ставился, начался выход или абонента удалили:
            // снимаем и отложенный запрос, и уже доставленное уведомление.
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: [id])
            center.removeDeliveredNotifications(withIdentifiers: [id])
            return false
        }
        return true
    }
}

/// Есть ли ещё абонент, которому адресован баннер. nil — новости, нужен
/// хотя бы один сохранённый профиль или легаси-пара. Сбой чтения Keychain
/// не считаем удалением: иначе живой абонент потерял бы уведомление.
func notificationTargetPresent(
    profileId: String?,
    load: () -> ProfileLoad? = { ProfileStore().load() },
    legacyPresent: () -> Bool = { LegacyCredentialStore().load() != nil }
) -> Bool {
    guard let loaded = load() else { return true }
    if let profileId {
        if profileId == legacyProfileId { return legacyPresent() }
        return loaded.state.profiles.contains { $0.id == profileId }
    }
    return !loaded.state.profiles.isEmpty || legacyPresent()
}

final class NotificationEngine {
    private static var registered = false
    private static var submittedThisLaunch = false
    private static var cancelRequested = false
    private let state = NotificationStateStore()
    private let profiles = ProfileStore()
    private let legacy = LegacyCredentialStore()

    func registerBackgroundTasks() {
        guard !Self.registered else { return }
        Self.registered = true
        BGTaskScheduler.shared.register(forTaskWithIdentifier: SyncSchedule.refreshId, using: nil) { task in
            self.handle(task)
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: SyncSchedule.processingId, using: nil) { task in
            self.handle(task)
        }
    }

    func scheduleIfNeeded(force: Bool = false) {
        // Всё решение — синхронно под локом: cancel() не может проскочить
        // «в окне» и вернуть таски после выхода (раньше решение принимал
        // асинхронный callback getPendingTaskRequests, а лок уже был снят).
        VidikonLocks.schedule.lock()
        defer { VidikonLocks.schedule.unlock() }
        if WipeState.isPending() { return }
        // Уведомления выключены: будить приложение незачем.
        guard state.preferences().master else { return }
        guard hasSubscribers() else { return }
        // Политика KEEP: таймер не сбрасываем на каждый вызов. Восстанавливаем
        // после отмены (cancelRequested), после перезапуска процесса (BG-заявки
        // перезагрузку не переживают) и при смене версии.
        if !force, state.scheduleVersion == SyncSchedule.version, Self.submittedThisLaunch, !Self.cancelRequested {
            return
        }
        let refresh = submit(SyncSchedule.refreshId)
        let processing = submit(SyncSchedule.processingId)
        if !force { state.scheduleVersion = SyncSchedule.version }
        // Флаг только при реальном успехе: иначе ошибка submit блокировала бы
        // расписание до перезапуска приложения.
        if refresh && processing {
            Self.submittedThisLaunch = true
            Self.cancelRequested = false
        }
    }

    func cancel() {
        VidikonLocks.schedule.lock()
        defer { VidikonLocks.schedule.unlock() }
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: SyncSchedule.refreshId)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: SyncSchedule.processingId)
        let flags = notificationScheduleFlagsAfterCancel()
        Self.cancelRequested = flags.cancelRequested
        Self.submittedThisLaunch = flags.submittedThisLaunch
    }

    private func hasSubscribers() -> Bool {
        guard let loaded = profiles.load() else {
            // Сбой чтения не равен «абонентов нет»: иначе снимем расписание.
            return true
        }
        return !loaded.state.profiles.isEmpty || legacy.load() != nil
    }

    /// Вызывается под VidikonLocks.notifications: выход не начался и абонент
    /// ещё существует (для новостей — есть хоть кто-то, ради кого проверять).
    private func mayTouchState(profileId: String?) -> Bool {
        if WipeState.isPending() { return false }
        if let profileId {
            if profileId == legacyProfileId { return legacy.load() != nil }
            guard let loaded = profiles.load() else { return true }
            return loaded.state.profiles.contains { $0.id == profileId }
        }
        return hasSubscribers()
    }

    private func handle(_ task: BGTask) {
        // setTaskCompleted должен вызваться ровно один раз: либо по итогу
        // работы, либо по истечении времени. Иначе система штрафует приложение.
        let completionLock = NSLock()
        var completed = false
        func complete(_ success: Bool) {
            completionLock.lock()
            defer { completionLock.unlock() }
            if completed { return }
            completed = true
            task.setTaskCompleted(success: success)
        }
        let work = Task {
            await self.performSync()
            if Task.isCancelled {
                // Задача истекла: ничего не перезаявляем и не показываем.
                complete(false)
                return
            }
            // Разрешение могло быть отозвано: иначе будили бы себя каждый час впустую.
            if await NotificationPoster.notificationsAllowed() {
                // Выполнившаяся заявка потреблена системой: перезаявляем на
                // следующий цикл, иначе фоновые проверки закончатся навсегда.
                self.scheduleIfNeeded(force: true)
            }
            complete(true)
        }
        task.expirationHandler = {
            work.cancel()
            complete(false)
        }
    }

    @discardableResult
    private func submit(_ identifier: String) -> Bool {
        let request: BGTaskRequest
        if identifier == SyncSchedule.processingId {
            let processing = BGProcessingTaskRequest(identifier: identifier)
            processing.requiresNetworkConnectivity = true
            processing.earliestBeginDate = Date().addingTimeInterval(SyncSchedule.newsInterval)
            request = processing
        } else {
            let refresh = BGAppRefreshTaskRequest(identifier: identifier)
            refresh.earliestBeginDate = Date().addingTimeInterval(SyncSchedule.newsInterval)
            request = refresh
        }
        do {
            try BGTaskScheduler.shared.submit(request)
            return true
        } catch {
            return false
        }
    }

    /// Общий на процесс флаг: refresh и processing могут проснуться
    /// одновременно, а два прохода дали бы дубли уведомлений.
    private static let syncRunLock = NSLock()
    private static var syncRunning = false

    private func performSync() async {
        Self.syncRunLock.lock()
        if Self.syncRunning {
            Self.syncRunLock.unlock()
            return
        }
        Self.syncRunning = true
        Self.syncRunLock.unlock()
        defer {
            Self.syncRunLock.lock()
            Self.syncRunning = false
            Self.syncRunLock.unlock()
        }
        if WipeState.isPending() || Task.isCancelled { return }
        let preferences = state.preferences()
        guard await NotificationPoster.notificationsAllowed(), preferences.master else { return }
        if Task.isCancelled { return }
        guard let loaded = profiles.load() else { return }
        let saved = loaded.state.profiles
        let legacyCredentials = saved.isEmpty ? legacy.load() : nil
        guard !saved.isEmpty || legacyCredentials != nil else { return }
        let decision = syncDecision(
            now: Date(),
            preferences: preferences,
            notificationsEnabled: true,
            hasSubscriber: true,
            lastNewsCheckAt: state.lastNewsCheckAt,
            lastPaymentCheckAt: 0,
            lastBalanceCheckAt: 0,
            balanceNotifiedCycle: nil
        )
        if Task.isCancelled { return }
        // Сначала кабинет: зависшая лента VK не должна съедать бюджет BG-задачи
        // до проверки баланса и платежей.
        if preferences.balance || preferences.payments {
            await syncCabinetProfiles(
                saved: saved,
                legacyCredentials: legacyCredentials,
                preferences: preferences
            )
        }
        if Task.isCancelled { return }
        if decision.checkNews {
            // Пустой разбор не считаем проверкой: иначе сбойный ответ VK
            // откладывал бы новости на полный интервал.
            if let posts = try? await VkClient().latestPosts(), !posts.isEmpty {
                // expirationHandler отменяет Task: после сети работу не продолжаем.
                if Task.isCancelled { return }
                await publishNews(posts)
            }
        }
    }

    private func syncCabinetProfiles(
        saved: [Profile],
        legacyCredentials: (String, String)?,
        preferences: NotificationPreferences
    ) async {
        guard preferences.balance || preferences.payments else { return }
        if saved.isEmpty, let legacyCredentials {
            if Task.isCancelled { return }
            await processProfile(
                id: legacyProfileId,
                login: legacyCredentials.0,
                password: legacyCredentials.1,
                contract: nil,
                address: nil,
                preferences: preferences
            )
            return
        }
        for profile in saved {
            if WipeState.isPending() || Task.isCancelled { return }
            await processProfile(
                id: profile.id,
                login: profile.login,
                password: profile.password,
                contract: profile.contract ?? profile.login,
                address: profile.address,
                preferences: preferences
            )
        }
    }

    /// Показ новости ожидается: BG-задача не должна завершаться раньше
    /// реальной доставки (иначе система может убить приложение до показа).
    private func publishNews(_ posts: [VkPost]) async {
        // Под локом только чтение/запись состояния: ждать показ баннера
        // с удержанным NSLock нельзя (дедлок).
        let text: String? = VidikonLocks.notifications.withLock {
            if WipeState.isPending() { return nil }
            guard let loaded = profiles.load() else { return nil }
            guard !loaded.state.profiles.isEmpty || legacy.load() != nil else { return nil }
            let newest = posts.compactMap(\.id).max()
            if newest == nil || posts.contains(where: { $0.id == nil }) {
                return plannedNewsByKey(posts)
            }
            let previous = state.lastPostId
            if previous == 0 {
                markPostsSeen(posts)
                return nil
            }
            let fresh = freshVkPosts(posts, lastId: previous)
            return fresh.isEmpty ? nil : newsDigestText(fresh)
        }
        guard let text else {
            // Нечего показывать: проверку всё равно фиксируем после разбора.
            VidikonLocks.notifications.withLock {
                guard mayTouchState(profileId: nil) else { return }
                state.lastNewsCheckAt = Int64(Date().timeIntervalSince1970 * 1000)
            }
            return
        }
        if Task.isCancelled { return }
        let shown = await NotificationPoster.showNews(text)
        guard shown else { return }
        // Метку времени ставим только после показа: иначе сбой баннера
        // откладывал бы новости на полный интервал.
        VidikonLocks.notifications.withLock {
            guard mayTouchState(profileId: nil) else { return }
            state.lastNewsCheckAt = Int64(Date().timeIntervalSince1970 * 1000)
            markPostsSeen(posts)
        }
    }

    /// План показа для ленты без номеров постов (вызывается под локом).
    /// Показываем дайджест всех новых записей: раньше в уведомлении был
    /// только самый свежий пост, а помечались увиденными все, и остальные
    /// новые терялись.
    private func plannedNewsByKey(_ posts: [VkPost]) -> String? {
        guard let previousKey = state.lastPostKey else {
            // Первый запуск или очистка: текущую ленту считаем увиденной.
            markPostsSeen(posts)
            return nil
        }
        let previousId = state.lastPostId
        let previousOrder = postDateOrder(previousKey.components(separatedBy: "|").last ?? "")
        let fresh = posts.filter { post in
            let newerById = post.id != nil && previousId != 0 && (post.id ?? 0) > previousId
            let newerByDate = postDateOrder(post.date) > previousOrder
            return (newerById || newerByDate) && postKey(post) != previousKey
        }
        if fresh.isEmpty {
            markPostsSeen(posts)
            return nil
        }
        return newsDigestText(fresh)
    }

    private func markPostsSeen(_ posts: [VkPost]) {
        if let id = posts.compactMap(\.id).max() {
            state.lastPostId = max(id, state.lastPostId)
        }
        if let post = posts.max(by: { postDateOrder($0.date) < postDateOrder($1.date) }), let key = postKey(post) {
            // Ключ не откатываем назад: иначе старый пост «затеняет» новые.
            let previousOrder = postDateOrder(state.lastPostKey?.components(separatedBy: "|").last ?? "")
            if postDateOrder(post.date) >= previousOrder {
                state.lastPostKey = key
            }
        }
    }

    private func processProfile(
        id: String,
        login: String,
        password: String,
        contract: String?,
        address: String?,
        preferences: NotificationPreferences
    ) async {
        let scoped = NotificationStateStore(profileId: id)
        let now = Date()
        // Даты кабинета григорианские и московские: пояс устройства сдвинул бы
        // день баланса и границы месяца.
        let calendar = moscowCabinetCalendar()
        let parts = calendar.dateComponents([.year, .month, .day], from: now)
        let monthKey = String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
        let millis = Int64(now.timeIntervalSince1970 * 1000)
        let runPayments = preferences.payments
            && TimeInterval(millis - scoped.lastPaymentCheckAt) / 1000 >= SyncSchedule.billingInterval
        let runBalance = preferences.balance
            && scoped.balanceNotifiedCycle != monthKey
            && (parts.day ?? 0) >= SyncSchedule.balanceCheckDay
            && TimeInterval(millis - scoped.lastBalanceCheckAt) / 1000 >= SyncSchedule.billingInterval
        if !runPayments && !runBalance { return }
        let today = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 1)
        let monthStart = String(format: "%04d-%02d-01", parts.year ?? 0, parts.month ?? 0)
        let client = CabinetClient()
        let outcome = try? await client.login(login: login, password: password)
        if Task.isCancelled { return }
        guard case .success = outcome else {
            // Заведомо неверные данные частый повтор не исправит: откладываем
            // следующую попытку на общий интервал (сетевой сбой повторим).
            let definitive: Bool
            if case .failure(let message, _)? = outcome {
                definitive = LoginFailurePolicy.isDefinitive(message)
            } else {
                // nil — сетевой сбой; passwordChangeRequired — нужна смена пароля.
                definitive = outcome != nil
            }
            if definitive {
                VidikonLocks.notifications.withLock {
                    guard mayTouchState(profileId: id) else { return }
                    if runPayments { scoped.lastPaymentCheckAt = millis }
                    if runBalance { scoped.lastBalanceCheckAt = millis }
                }
            }
            return
        }
        let dashboard = runBalance ? (try? await client.dashboard()) : nil
        if Task.isCancelled { return }
        if let dashboard, id != legacyProfileId {
            _ = profiles.updateSnapshot(id: id, balance: dashboard.balance.balance, currency: dashboard.balance.currency)
        }
        let paymentItems = runPayments ? (try? await client.payments())?.items : nil
        if Task.isCancelled { return }
        let monthPayments = runBalance ? (try? await client.payments(from: monthStart, to: today))?.items : nil
        if Task.isCancelled { return }
        if runBalance, let dashboard, let monthPayments {
            let parsedBalance = parseMoney(dashboard.balance.balance) != nil
            let parsedRent = !unparsedRentSkipsBalanceOnly(dashboard.accounts)
            if dashboard.accounts.isEmpty
                || !balanceCheckShouldAdvance(parsedBalance: parsedBalance, parsedRent: parsedRent) {
                // Сумму не проверить: метку не двигаем, иначе неразобранный
                // ответ отложил бы следующую попытку на полный интервал.
            } else {
                let rents = dashboard.accounts.compactMap { parseMoney($0.rent) }
                let decision = balanceDecision(
                    balance: parseMoney(dashboard.balance.balance),
                    rents: rents,
                    payments: monthPayments,
                    day: parts.day ?? 0,
                    month: parts.month ?? 0,
                    year: parts.year ?? 0,
                    cycle: scoped.balanceNotifiedCycle,
                    notified: scoped.notifiedInsufficient
                )
                var shown = false
                if decision.shortfall != nil {
                    if Task.isCancelled { return }
                    shown = await NotificationPoster.showInsufficientFunds(
                        profileId: id,
                        contract: contract,
                        address: address,
                        shortfall: decision.shortfall!
                    )
                }
                let marker = "\(monthKey)|\(SyncSchedule.balanceMarker)"
                VidikonLocks.notifications.withLock {
                    // Перепроверка уже под локом: пока шли запросы, профиль могли
                    // удалить или начать полный выход.
                    if mayTouchState(profileId: id) {
                        // Метка времени — при успешно полученных данных, независимо
                        // от того, удалось ли показать баннер (иначе кабинет
                        // перезаходился бы при каждом BG-запуске).
                        // Маркер добавляется только если уведомление реально показано.
                        scoped.notifiedInsufficient = shown
                            ? decision.notified
                            : decision.notified.subtracting([marker])
                        // Пауза до следующего месяца только если предупреждение
                        // реально показано (или проверять больше нечего): неудачный
                        // показ не должен глушить баланс на весь месяц.
                        if decision.shortfall == nil || shown {
                            scoped.balanceNotifiedCycle = decision.cycle
                        }
                        scoped.lastBalanceCheckAt = Int64(Date().timeIntervalSince1970 * 1000)
                    }
                }
            }
        }
        if runPayments, let paymentItems {
            // Читаем под тем же lock, под которым пишем: иначе параллельная
            // проверка заявки успевает пометить платёж увиденным.
            let observation = VidikonLocks.notifications.withLock {
                PaymentObservation(
                    seen: scoped.seenPaymentKeys,
                    baselineReady: scoped.paymentBaselineReady
                )
            }
            let plan = observePayments(paymentItems, observation)
            var shown = true
            if let text = plan.text {
                if Task.isCancelled { return }
                shown = await NotificationPoster.showPayment(
                    profileId: id,
                    contract: contract,
                    address: address,
                    text: text
                )
            }
            VidikonLocks.notifications.withLock {
                guard mayTouchState(profileId: id) else { return }
                // Уведомление не показано — платежи не помечаем увиденными
                // и метку времени не ставим: попытка повторится в следующем запуске.
                guard shown else { return }
                scoped.seenPaymentKeys = mergedSeenPaymentKeys(
                    planned: plan.observation.seen,
                    current: scoped.seenPaymentKeys,
                    known: paymentItems.compactMap(paymentKey)
                )
                scoped.paymentBaselineReady = plan.observation.baselineReady || scoped.paymentBaselineReady
                scoped.lastPaymentCheckAt = Int64(Date().timeIntervalSince1970 * 1000)
            }
        }
    }

    private func postKey(_ post: VkPost) -> String? {
        [post.id.map(String.init) ?? "", post.date].joined(separator: "|")
    }

    private func postDateOrder(_ raw: String) -> Int {
        guard let date = parseCabinetDate(raw) else { return 0 }
        return date.year * 10_000 + date.month * 100 + date.day
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
