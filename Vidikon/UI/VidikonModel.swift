import Foundation
import UIKit

enum HomeTab: String, CaseIterable, Identifiable {
    case balance, payments, services, news, pin, support
    var id: String { rawValue }
    var title: String {
        switch self {
        case .balance: return "Баланс"
        case .payments: return "Платежи"
        // Большой заголовок над контентом (services_title), подпись
        // вкладки ниже остаётся «Услуги».
        case .services: return "Тарифы и услуги"
        case .news: return "Новости"
        // Пользовательское решение: заголовок «Безопасность», чтобы слово
        // PIN не повторялось трижды на одном экране (в Android-версии — «PIN-код»).
        case .pin: return "Безопасность"
        case .support: return "Помощь"
        }
    }
    var tabLabel: String {
        switch self {
        case .balance: return "Баланс"
        case .payments: return "Платежи"
        case .services: return "Услуги"
        case .news: return "Новости"
        case .pin: return "PIN"
        case .support: return "Помощь"
        }
    }
    // Иконки повторяют набор Android-версии (AccountCircle, List, Settings,
    // Notifications, Lock, Email).
    var tabIcon: String {
        switch self {
        case .balance: return "person.crop.circle.fill"
        case .payments: return "list.bullet"
        case .services: return "gearshape.fill"
        case .news: return "bell.fill"
        case .pin: return "lock.fill"
        case .support: return "envelope.fill"
        }
    }
}

enum HomeSubScreen: String, Identifiable {
    case pay, promised, spending, history, password, tariff, tariffList, tariffChange, notifications, voluntary, addProfile
    case availableInternet
    case marketAlbums, marketProducts, marketProduct
    var id: String { rawValue }
    var title: String {
        switch self {
        case .pay: return "Оплата"
        case .promised: return "Обещанный платеж"
        case .spending: return "Расход средств"
        case .history: return "История платежей"
        case .password: return "Изменение пароля"
        case .tariff: return "Смена тарифного плана"
        case .tariffList: return "Тарифы, доступные для смены"
        case .tariffChange: return "Смена тарифного плана"
        case .notifications: return "Настройка рассылок"
        case .voluntary: return "Добровольная блокировка"
        case .availableInternet: return "Доступный интернет"
        case .addProfile: return "Добавить новый договор"
        // У каталога заголовки динамические (название подборки/товара),
        // здесь — запасные на время загрузки.
        case .marketAlbums: return "Другие доступные тарифы"
        case .marketProducts: return "Тарифы"
        case .marketProduct: return "Тариф"
        }
    }
}

/// Запрос перехода из уведомления: применяется после разблокировки,
/// загрузки профилей и завершения текущих операций.
struct NotificationOpenRequest: Equatable {
    var tab: HomeTab
    var profileId: String?
    var id: Int
    var openTopUp: Bool = false
    var topUpAmount: String? = nil
}

/** Итог оплаты из нативного окна: показывается крупным экраном результата. */
struct PaymentResult: Equatable {
    /** Платёж найден в истории кабинета — зачислен. */
    var credited: Bool
    var amount: String?
    /** Свежий баланс — только при зачислении. */
    var balance: String?
}

struct CabinetUIState {
    var loading = false
    var message: String?
    var token: String?
    var balance: BalanceResponse?
    var accounts: [ServiceAccount] = []
    var payments: [Payment] = []
    var promisedPayments: [Payment] = []
    var invoiceMonthTotals: InvoiceMonthTotals?
    var invoiceMonthTotalsBusy = false
    var spendingForm: InvoiceChargesForm?
    var spendingResult: InvoiceChargesResult?
    var spendingApplied = false
    var spendingBusy = false
    var spendingMessage: String?
    var spendingYear: Int = currentSpendMonth().year
    var spendingMonth: Int = currentSpendMonth().month
    var profile: ProfileInfo?
    var vkPosts: [VkPost] = []
    var vkLoaded = false
    var vkMessage: String?
    var pendingToken: String?
    var passwordChangeForm: PasswordChangeForm?
    // Один расчёт на оба поля: два вызова на границе суток дали бы разный период.
    var periodFrom = CabinetUIState.defaultPeriod().0
    var periodTo = CabinetUIState.defaultPeriod().1
    var paymentForm: PaymentFormInfo?
    var paymentSuggestedSum: String?
    /** Нативное окно оплаты открыто: шлюз показывается внутри приложения. */
    var paymentGatewayUrl: String?
    /** Итог оплаты: крупный экран результата поверх вкладки «Баланс». */
    var paymentResult: PaymentResult?
    var promisedInfo: PromisedPaymentInfo?
    var paymentBusy = false
    var paymentMessage: String?
    var paymentMessageSuccess = false
    var passwordChangeBusy = false
    var passwordChangeMessage: String?
    var sessionLogin: String?
    var sessionPassword: String?
    var successMessage: String?
    var voluntaryForm: VoluntaryBlockForm?
    var voluntaryPreview: VoluntaryBlockPreview?
    var voluntaryBusy = false
    var voluntaryMessage: String?
    var voluntaryCompleted = false
    var availableInternetPage: AvailableInternetPage?
    var availableInternetBusy = false
    var availableInternetMessage: String?
    var availableInternetCompleted = false
    var tariffAccounts: [TariffChangeAccount] = []
    var tariffOptions: [TariffOption] = []
    var tariffVgid: String?
    var tariffListBusy = false
    var tariffListMessage: String?
    var selectedTariff: TariffOption?
    var tariffChangeInfo: TariffChangeInfo?
    var tariffChangeBusy = false
    var tariffChangeMessage: String?
    var tariffChangeMessageSuccess = false
    /** null — проверка доступности ещё идёт; true/false — результат проверки. */
    var tariffAvailable: Bool?
    var savedProfiles: [Profile] = []
    var activeProfileId: String?
    var profileBusy = false
    var profileMessage: String?
    var profilesLoaded = false
    /// Часть или весь blob профилей повреждён: запись закрыта до решения пользователя.
    var profilesDamaged = false
    var profilesUnknownVersion = false
    var profilesCanRollback = false
    var profileRescueSaved = false
    /** Идёт автоматический вход по сохранённому профилю при старте:
     *  стартовый флоу не показываем — только брендовый сплэш. */
    var autoLoggingIn = false
    var wipeRecovered = false
    var wipePending = false

    // Каталог «Другие доступные тарифы» (VK-маркет, публичные данные).
    var marketAlbums: [MarketAlbum] = []
    var marketAlbumsBusy = false
    var marketAlbumsMessage: String?
    var marketAlbumID: String?
    var marketAlbumTitle: String?
    var marketProducts: [MarketProduct] = []
    var marketProductsBusy = false
    var marketProductsMessage: String?
    var marketProduct: MarketProduct?
    /// Каталог открыт с экрана смены тарифа («подбором тарифов»).
    var marketFromTariff = false

    // Подключение: заявка «Стать клиентом» и «Проверка возможности подключения».
    var leadBusy = false
    /// Заявка отправлена — экран успеха.
    var leadDone = false
    var leadMessage: String?
    /// Улицы для проверки (action=city сайта).
    var checkStreets: [String] = []
    var checkStreetsBusy = false
    var checkStreetsMessage: String?
    /// База адресов (улица → дома) со страницы сайта.
    var checkAddressDb: AddressDb?
    var checkBusy = false
    /// Проверка отправлена — экран успеха.
    var checkDone = false
    var checkMessage: String?

    var activeProfile: Profile? { savedProfiles.first { $0.id == activeProfileId } }
    var sessionBusy: Bool {
        loading || paymentBusy || passwordChangeBusy || voluntaryBusy || profileBusy
            || tariffListBusy || tariffChangeBusy
            || marketAlbumsBusy || marketProductsBusy
            || spendingBusy
            || paymentGatewayUrl != nil
    }

    /// Григорианский календарь в поясе Москвы: даты кабинета не должны
    /// зависеть от пояса устройства или выбранного календаря.
    static func cabinetCalendar() -> Calendar {
        moscowCabinetCalendar()
    }

    static func defaultPeriod(now: Date = Date(), calendar: Calendar = CabinetUIState.cabinetCalendar()) -> (String, String) {
        let to = isoDate(now, calendar: calendar)
        let fromDate = calendar.date(byAdding: .month, value: -3, to: now) ?? now
        return (isoDate(fromDate, calendar: calendar), to)
    }

    static func isoDate(_ date: Date, calendar: Calendar = CabinetUIState.cabinetCalendar()) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

private struct SessionBackup {
    var client: CabinetClient
    var state: CabinetUIState
}

/// Отказ входа, который повтор не исправит: неверные данные, капча, лимит профилей.
enum LoginFailurePolicy {
    static func isDefinitive(_ message: String) -> Bool {
        let text = message.lowercased()
        return text.contains("неверный логин") ||
            text.contains("неверный пароль") ||
            text.contains("капч") ||
            text.contains("профилей")
    }
}

/// Захваченная операция ещё принадлежит текущей сессии и не отменена.
func sessionOpStillCurrent(captured: Int, current: Int, cancelled: Bool) -> Bool {
    !cancelled && captured == current
}

/// Соседняя операция не поднимает эпоху: иначе первая остаётся busy.
func sessionOpEpochForNewWork(_ epoch: Int) -> Int { epoch }

/// Wipe, смена абонента и потеря сессии поднимают эпоху.
func sessionOpEpochAfterInvalidate(_ epoch: Int) -> Int { epoch + 1 }

/// Отмена снимает busy, только если сессию ещё не инвалидировали.
func sessionOpClearsBusyOnCancel(captured: Int, current: Int) -> Bool {
    captured == current
}

/// applySuccess вернул false (отмена при подгрузке ФИО или смена эпохи):
/// не оставляем экран смены пароля в вечном busy, но и не показываем успех.
func sessionOpClearsBusyAfterFailedApply(stillCurrent: Bool, clearsOnCancel: Bool) -> Bool {
    stillCurrent || clearsOnCancel
}

/// Удаление активного абонента сначала гасит его сессию, потом входит в следующего.
func profileRemovalClearsSessionBeforeSwitch(removedActive: Bool) -> Bool {
    removedActive
}

func profileSwitchRequiresSetActive(_ saved: Bool) -> Bool { saved }

/// Активного абонента в хранилище меняем только после подтверждённого входа.
func profileSwitchMaySetActive(loginConfirmed: Bool) -> Bool { loginConfirmed }

/// После отмены смены пароля activeId берём из хранилища только если он
/// совпадает с восстановленной сессией.
func skipPasswordChangeMayAssignActiveId(saved: ProfileState, restoredLogin: String?) -> Bool {
    guard let restoredLogin, !restoredLogin.isEmpty else { return false }
    return sessionProfileMatchesLogin(saved, login: restoredLogin)
}

func emptyMarketCatalogMessage(isEmpty: Bool) -> String? {
    isEmpty ? "В каталоге пока нет тарифов" : nil
}

func emptyMarketProductsMessage(isEmpty: Bool) -> String? {
    isEmpty ? "В этой подборке пока нет тарифов" : nil
}

/// Сбой ленты при пустом списке нельзя показывать как «новостей нет».
func newsFeedFailureMessage(postsEmpty: Bool, errorMessage: String?) -> String? {
    guard postsEmpty else { return nil }
    let text = errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return text.isEmpty ? "Не удалось загрузить новости" : text
}

func connectWorkStillCurrent(captured: Int, current: Int) -> Bool {
    captured == current
}

func shouldCheckPendingCreditAfterCabinetLoad(hasToken: Bool) -> Bool {
    hasToken
}

/// При первом холодном входе снимок профиля ещё без ФИО: подгружаем имя до
/// показа приветствия, чтобы имя появилось сразу, а не со второго входа.
func shouldPrefetchGreetingFio(hadNoSession: Bool, savedFio: String?, demo: Bool) -> Bool {
    hadNoSession && !demo && (savedFio ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
}

func pinDialogResultApplies(cancelled: Bool) -> Bool { !cancelled }

func notificationMasterDeniedOpensSettings(granted: Bool) -> Bool { !granted }

func paymentGatewayUsesPersistentStore() -> Bool { false }

/// Данные прошлого абонента снимаем только после подтверждённого входа и записи.
func profileSwitchClearsSubscriberData(loginSucceeded: Bool, persistSucceeded: Bool) -> Bool {
    loginSucceeded && persistSucceeded
}

func wipeClearsNewsTask() -> Bool { true }

func wipeClearsNotificationOpenPending() -> Bool { true }

func wipeClearsConnectTask() -> Bool { true }

func wipeClearsStartupTask() -> Bool { true }

func wipeClearsGreetingFromAutoLogin() -> Bool { true }

func creditCheckMayRun(pendingToken: String?) -> Bool {
    pendingToken == nil
}

func profileMutationStillCurrent(captured: Int, current: Int) -> Bool {
    captured == current
}

func notificationWaitShouldRestart(
    ready: Bool,
    timedOut: Bool,
    attemptsExhausted: Bool
) -> Bool {
    (!ready && timedOut) || attemptsExhausted
}

/// Deep-link готов только при снятом замке и свободной сессии.
/// Истечение ожидания само по себе готовностью не считается.
func notificationDeepLinkIsReady(
    locked: Bool,
    pendingToken: String?,
    profilesLoaded: Bool,
    sessionBusy: Bool,
    autoLoggingIn: Bool,
    paymentGatewayOpen: Bool = false
) -> Bool {
    !locked
        && pendingToken == nil
        && profilesLoaded
        && !sessionBusy
        && !autoLoggingIn
        && !paymentGatewayOpen
}

/// После таймаута вкладку и абонента меняем только если deep-link
/// реально готов и замок не закрывает кабинет.
func notificationDeepLinkMayApply(
    ready: Bool,
    locked: Bool,
    paymentGatewayOpen: Bool = false
) -> Bool {
    ready && !locked && !paymentGatewayOpen
}

/// Пока открыт шлюз, deep-link не меняет вкладку кабинета под окном оплаты.
func notificationTabMayApply(paymentGatewayOpen: Bool) -> Bool {
    !paymentGatewayOpen
}

/// Закрытие шлюза без прогресса гасит заявку только того абонента,
/// который открыл окно. Чужая живая заявка остаётся.
func pendingPaymentMayClearOnAbandonedClose(
    progressed: Bool,
    profileBusy: Bool,
    gatewayProfileId: String?,
    pendingProfileId: String,
    gatewayStartedAt: Int64 = 0,
    pendingStartedAt: Int64 = 0
) -> Bool {
    guard !progressed, !profileBusy else { return false }
    guard let gatewayProfileId else { return false }
    guard gatewayProfileId == pendingProfileId else { return false }
    if gatewayStartedAt != 0, pendingStartedAt != 0, gatewayStartedAt != pendingStartedAt {
        return false
    }
    return true
}

/// Закрытие окна относится к той же заявке: тот же абонент и то же startedAt.
func paymentWindowCloseMatchesRequest(
    gatewayProfileId: String?,
    currentProfileId: String?,
    gatewayStartedAt: Int64,
    currentStartedAt: Int64
) -> Bool {
    guard let gatewayProfileId, let currentProfileId else { return false }
    guard gatewayProfileId == currentProfileId else { return false }
    if gatewayStartedAt == 0 { return currentStartedAt == 0 }
    return gatewayStartedAt == currentStartedAt
}

func privacyCurtainVisible(sceneActive: Bool, pinEnabled: Bool, corrupted: Bool) -> Bool {
    !sceneActive && (pinEnabled || corrupted)
}

/// Повторный вход использует снимок пары из read(), а не живые поля сессии.
func reauthCredentialPair(capturedLogin: String?, capturedPassword: String?) -> (login: String, password: String) {
    (capturedLogin ?? "", capturedPassword ?? "")
}

/// Нижний слой прячем от VoiceOver, пока сверху замок, оплата или неактивная сцена.
func baseUIHiddenFromAccessibility(
    locked: Bool,
    corrupted: Bool,
    paymentGatewayOpen: Bool,
    paymentResultVisible: Bool,
    sceneActive: Bool
) -> Bool {
    locked
        || corrupted
        || paymentGatewayOpen
        || paymentResultVisible
        || !sceneActive
}

/// Шлюз и итог оплаты остаются в дереве доступности, пока их не закрыл замок,
/// повреждённая защита, более поздний оверлей или уход сцены с переднего плана.
func paymentOverlayHiddenFromAccessibility(
    locked: Bool,
    corrupted: Bool,
    sceneActive: Bool,
    coveredByLaterOverlay: Bool
) -> Bool {
    locked || corrupted || !sceneActive || coveredByLaterOverlay
}

/// Пока приложение неактивно, кабинет и замок под занавесом не читаются VoiceOver.
func rootHiddenFromAccessibility(sceneActive: Bool) -> Bool {
    !sceneActive
}

/// Итог оплаты публикуем только для той же заявки и той же эпохи сессии.
func paymentResultStillApplies(
    capturedStartedAt: Int64,
    currentStartedAt: Int64,
    credited: Bool,
    epochCurrent: Bool
) -> Bool {
    guard epochCurrent, capturedStartedAt != 0 else { return false }
    if credited { return currentStartedAt == 0 || currentStartedAt == capturedStartedAt }
    return currentStartedAt == capturedStartedAt
}

func reauthMayPublishPendingChange(capturedGeneration: Int, currentGeneration: Int) -> Bool {
    capturedGeneration == currentGeneration
}

/// Чувствительную операцию не стартуем, пока меняется абонент или идёт вход.
func sensitiveSessionWorkMayStart(profileBusy: Bool, loading: Bool) -> Bool {
    !profileBusy && !loading
}

/// Публикация только в том же поколении и той же эпохе сессии.
func sessionWorkMayPublish(
    capturedGeneration: Int,
    currentGeneration: Int,
    capturedEpoch: Int,
    currentEpoch: Int,
    cancelled: Bool
) -> Bool {
    capturedGeneration == currentGeneration
        && sessionOpStillCurrent(captured: capturedEpoch, current: currentEpoch, cancelled: cancelled)
}

/// Пока открыт шлюз оплаты, deep-link не переключает абонента сразу.
func profileSwitchMayStartNow(paymentGatewayOpen: Bool) -> Bool {
    !paymentGatewayOpen
}

/// startProfile не входит в другого абонента, пока открыто окно оплаты.
func startProfileMayRun(paymentGatewayOpen: Bool) -> Bool {
    !paymentGatewayOpen
}

/// Возврат в приложение не проверяет зачисление, пока меняется абонент.
func appResumeMayCheckCredit(profileBusy: Bool, notificationOpenPending: Bool, paymentGatewayOpen: Bool) -> Bool {
    !profileBusy && !notificationOpenPending && !paymentGatewayOpen
}

/// detached loadStartup не пишет Keychain после смены поколения или wipe.
func startupMayWriteKeychain(capturedGeneration: Int, currentGeneration: Int, wipePending: Bool) -> Bool {
    capturedGeneration == currentGeneration && !wipePending
}

/// Поколение старта видно из detached-задачи без гонки с MainActor.
final class StartupEpoch: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func get() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ value: Int) {
        lock.lock()
        defer { lock.unlock() }
        self.value = value
    }
}

/// Повтор тихого переключения абонента из deep-link: общий потолок и пауза
/// на профиль, чтобы перезапуск `.task(id:)` не крутил вход бесконечно.
enum NotificationSwitchPolicy {
    static let maxAttempts = 3
    static let cooldown: TimeInterval = 1.0

    static func canAttempt(attempts: Int, maxAttempts: Int = maxAttempts) -> Bool {
        attempts < maxAttempts
    }

    static func cooldownActive(lastAttempt: Date?, now: Date, interval: TimeInterval = cooldown) -> Bool {
        guard let lastAttempt else { return false }
        return now.timeIntervalSince(lastAttempt) < interval
    }
}

/// Лимит тихих переключений тратим только если switchProfile реально стартовал.
func notificationSwitchCountsAttempt(switchStarted: Bool) -> Bool { switchStarted }

/// Можно ли тихо войти по сохранённому профилю для тапа по уведомлению.
enum NotificationLoginPolicy {
    /// Общий потолок тихих попыток на один тап: счётчик живёт в модели
    /// и переживает перезапуск эффекта deep-link.
    static let maxSilentAttempts = 3

    static func shouldStart(
        token: String?,
        alreadyAttempted: Bool,
        pendingToken: String?,
        loading: Bool,
        profileBusy: Bool,
        profilesLoaded: Bool,
        hasActiveProfile: Bool,
        attempts: Int = 0,
        maxAttempts: Int = maxSilentAttempts
    ) -> Bool {
        token == nil &&
            !alreadyAttempted &&
            pendingToken == nil &&
            !loading &&
            !profileBusy &&
            profilesLoaded &&
            hasActiveProfile &&
            attempts < maxAttempts
    }
}

/// Сессию применяем только к профилю той же пары логина, иначе снимок
/// баланса и адреса запишется чужому активному абоненту.
func sessionProfileMatchesLogin(_ saved: ProfileState, login: String) -> Bool {
    let normalized = ProfileRules.normalizeLogin(login)
    guard let active = saved.active else { return false }
    return ProfileRules.normalizeLogin(active.login) == normalized
}

@MainActor
final class VidikonModel: ObservableObject, @preconcurrency CustomStringConvertible {
    @Published private(set) var state = CabinetUIState()
    @Published private(set) var security = SecuritySettings()
    /// Приветствие по имени: ставится синхронно с токеном при переходе
    /// «нет сессии → сессия», гасится по завершении анимации — иначе
    /// кабинет успевает отрисоваться кадром раньше приветствия.
    @Published private(set) var greetingActive = false
    /// Приветствие после автовхода: под ним сплэш, а не экран логина.
    @Published private(set) var greetingFromAutoLogin = false
    @Published var tab: HomeTab = .balance
    @Published var subScreen: HomeSubScreen?
    /// Тап по уведомлению: потребляется в VidikonRoot (см. task по id).
    @Published private(set) var pendingNotification: NotificationOpenRequest? = nil
    private var notificationRequestId = 0
    /// Deep-link жив, пока не подтвердится сессия и вкладка не будет применена.
    private var notificationOpenPending = false
    /// Одна тихая попытка входа на каждый тап по уведомлению.
    private var notificationLoginAttempted = false
    /// Сколько тихих входов уже было по текущему deep-link. Не сбрасывается
    /// при потере сессии и переживает перезапуск `.task(id:)`.
    private var notificationLoginAttempts = 0
    /// Сколько тихих переключений абонента уже было по текущему deep-link.
    private var notificationSwitchAttempts = 0
    /// Последняя тихая попытка switchProfile по id абонента.
    private var silentSwitchAt: [String: Date] = [:]

    private var client = CabinetClient()
    private let market = MarketClient()
    private let profiles = ProfileStore()
    private let legacy = LegacyCredentialStore()
    private let pin = PinStore()
    private let notifications = NotificationStateStore()
    private let engine = NotificationEngine()
    private let gate = SessionGate()
    private let connect = ConnectClient()
    private let captchaTokens = CaptchaTokenProvider.shared
    private var connectTask: Task<Void, Never>?
    private var connectGeneration = 0
    private var generation = 0
    private let startupEpoch = StartupEpoch()
    private var opEpoch = 0
    /// Deep-link или смена абонента, отложенные пока открыт шлюз оплаты.
    private var deferredProfileSwitch: (id: String, silent: Bool)?
    /// Абонент, для которого открыт шлюз: закрытие окна не должно гасить
    /// живую заявку другого профиля.
    private var paymentGatewayProfileId: String?
    /// startedAt заявки, для которой открыт шлюз: запоздалое закрытие
    /// не должно гасить уже новую оплату.
    private var paymentGatewayStartedAt: Int64 = 0
    private var backup: SessionBackup?
    private var vkTask: Task<Void, Never>?
    /// Холодный старт: wipe отменяет задачу, иначе migrateLegacy успеет записать пару.
    private var startupTask: Task<Void, Never>?
    private var initialized = false
    /// Задачи оплаты/тарифа/проверки зачисления: wipe, смена абонента и
    /// потеря сессии отменяют их, а не только поднимают opEpoch.
    private var opJobs: [UUID: Task<Void, Never>] = [:]
    /** Опрос зачисления, пока открыт экран результата оплаты. */
    private var resultPollJob: Task<Void, Never>?
    /// Поколение опроса: завершающийся старый Task не обнуляет ссылку нового.
    private var creditPollGeneration = 0
    /// Тихая проверка зачисления уже идёт: второй запуск не нужен.
    private var quietCreditRunning = false
    /** Экран результата уже закрывали в этом процессе: не показывать снова. */
    private var resultDismissed = false

    var description: String {
        "VidikonModel(login=\(state.sessionLogin ?? ""), password=<hidden>)"
    }

    var notificationPreferences: NotificationPreferences { notifications.preferences() }

    func initialize() {
        guard !initialized else { return }
        initialized = true
        let generation = self.generation
        let epoch = startupEpoch
        startupTask = Task {
            let startup = await Task.detached {
                VidikonModel.loadStartup(capturedGeneration: generation, epoch: epoch)
            }.value
            // Пока читалось хранилище, мог пройти полный выход: старое
            // состояние не должно вернуть удалённые профили и автовход.
            guard !Task.isCancelled else { return }
            guard self.generation == generation else { return }
            security = PinStore().settings()
            guard let saved = startup.profiles else {
                state.wipePending = true
                state.message = WipeMessage.incomplete
                state.profilesLoaded = true
                return
            }
            applyProfileLoad(saved)
            state.profilesLoaded = true
            state.wipeRecovered = startup.wipeRecovered
            if startup.wipeRecovered {
                security = PinStore().settings()
            }
            if saved.damaged {
                // Повреждение нельзя маскировать пустым списком и автовходом:
                // пользователь сначала сохраняет копию, откатывается или сбрасывает.
                return
            }
            if !saved.state.profiles.isEmpty {
                engine.scheduleIfNeeded()
            }
            if let active = saved.state.active,
               state.token == nil,
               state.pendingToken == nil,
               !state.loading,
               !state.profileBusy {
                // Холодный старт по тапу из уведомления тоже тихий: пользователь
                // ждёт вкладку, а не экран входа с ошибкой.
                login(
                    active.login,
                    password: active.password,
                    auto: true,
                    silent: notificationOpenPending,
                )
            }
        }
    }

    /// Число попыток и пауза для автовхода после долгого простоя: разовый
    /// сетевой сбой не должен выбрасывать пользователя на экран входа.
    private static let autoLoginAttempts = 2
    private static let autoLoginRetryDelayMs: UInt64 = 1_200

    /// Автовход: повторяем только transient-ошибки, не показывая логин-флоу.
    private func loginWithRetry(login: String, password: String, retry: Bool) async throws -> LoginResult {
        guard retry else { return try await client.login(login: login, password: password) }
        var lastFailure: LoginResult?
        for attempt in 0..<Self.autoLoginAttempts {
            do {
                let result = try await client.login(login: login, password: password)
                switch result {
                case .success, .passwordChangeRequired:
                    return result
                case .failure(let message, _):
                    if LoginFailurePolicy.isDefinitive(message) { return result }
                    lastFailure = result
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastFailure = .failure(
                    message: (error as? CabinetFailure)?.message ?? "Не удалось подключиться к кабинету",
                    passwordChanged: false,
                )
            }
            if attempt < Self.autoLoginAttempts - 1 {
                try await Task.sleep(nanoseconds: Self.autoLoginRetryDelayMs * 1_000_000)
            }
        }
        return lastFailure ?? .failure(
            message: "Не удалось подключиться к кабинету",
            passwordChanged: false,
        )
    }

    /// [silent] используется при тапе по уведомлению: ошибки входа не показываются,
    /// пользователь видит брендовый сплэш и затем запрошенную вкладку.
    func login(_ login: String, password: String, auto: Bool = false, silent: Bool = false) {
        if state.loading || state.profileBusy { return }
        if state.wipePending {
            state.message = silent ? nil : WipeMessage.stillDeleting
            return
        }
        if state.profilesDamaged {
            state.message = silent ? nil : ProfileDamageMessage.blocked
            return
        }
        let generation = bump()
        state.loading = true
        state.autoLoggingIn = auto
        state.message = nil
        state.successMessage = nil
        state.profileMessage = nil
        Task {
            let result: LoginResult
            do {
                result = try await loginWithRetry(login: login, password: password, retry: auto)
            } catch is CancellationError {
                return
            } catch {
                guard self.generation == generation else { return }
                state.loading = false
                state.autoLoggingIn = false
                state.message = silent
                    ? nil
                    : ((error as? CabinetFailure)?.message ?? "Не удалось подключиться к кабинету")
                return
            }
            guard self.generation == generation else { return }
            switch result {
            case .success:
                let saved = saveProfile(login: login, password: password, activate: true)
                if saved?.activeFor(login) == nil {
                    client.clearSession()
                    client = CabinetClient()
                    bindSessionGate()
                    let limit = (saved?.profiles.count ?? 0) >= ProfileRules.maxProfiles
                    state.loading = false
                    state.autoLoggingIn = false
                    state.message = silent ? nil : (
                        limit
                            ? "Можно сохранить не больше \(ProfileRules.maxProfiles) профилей. Вход не выполнен."
                            : "Не удалось сохранить профиль. Вход не выполнен."
                    )
                    // Сбой чтения не должен стереть уже показанный список абонентов.
                    if let saved {
                        state.savedProfiles = saved.profiles
                        state.activeProfileId = saved.activeId
                    }
                    return
                }
                guard await applySuccess(login: login, password: password, result: result, saved: saved!) else {
                    return
                }
                loadAll()
            case .passwordChangeRequired(let token, let form):
                state.loading = false
                state.autoLoggingIn = false
                state.sessionLogin = login
                state.sessionPassword = password
                state.pendingToken = token
                state.passwordChangeForm = form
                state.message = silent ? nil : form?.requirements
            case .failure(let message, let changed):
                if changed {
                    _ = saveProfile(login: login, password: password, activate: true)
                    loseSession(message)
                } else {
                    state.loading = false
                    state.autoLoggingIn = false
                    state.message = silent ? nil : message
                }
            }
        }
    }

    func changeForcedPassword(newPassword: String, confirm: String) {
        if state.loading { return }
        guard let pending = state.pendingToken, let current = state.sessionPassword, !current.isEmpty else {
            state.message = "Нет активной сессии смены пароля"
            return
        }
        let generation = bump()
        state.loading = true
        state.message = nil
        Task {
            do {
                let result = try await client.changePassword(
                    pendingToken: pending,
                    currentPassword: current,
                    newPassword: newPassword,
                    confirmPassword: confirm
                )
                guard self.generation == generation else { return }
                let loginName = state.sessionLogin ?? ""
                switch result {
                case .success:
                    let saved = saveProfile(login: loginName, password: newPassword, activate: true)
                    if saved?.activeFor(loginName) == nil {
                        loseSession("Пароль изменён, но не удалось сохранить профиль. Войдите снова.")
                    } else {
                        backup = nil
                        guard await applySuccess(
                            login: loginName,
                            password: newPassword,
                            result: result,
                            saved: saved!,
                        ) else { return }
                        loadAll()
                    }
                case .failure(let message, let changed):
                    if changed {
                        _ = saveProfile(login: loginName, password: newPassword, activate: true)
                        loseSession(message)
                    } else {
                        state.loading = false
                        state.message = message
                    }
                case .passwordChangeRequired(let token, let form):
                    state.loading = false
                    state.pendingToken = token
                    state.passwordChangeForm = form
                }
            } catch is SessionExpiredError {
                guard self.generation == generation else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                return
            } catch {
                guard self.generation == generation else { return }
                state.loading = false
                state.message = (error as? CabinetFailure)?.message ?? "Не удалось сменить пароль"
            }
        }
    }

    func skipPasswordChange() {
        if state.loading { return }
        if let saved = backup {
            client.clearSession()
            client = saved.client
            bindSessionGate()
            let profilesNow = profiles.state()
            state = saved.state
            state.loading = false
            state.profileBusy = false
            state.pendingToken = nil
            state.passwordChangeForm = nil
            state.passwordChangeMessage = nil
            state.successMessage = nil
            state.message = "Вход в профиль отменён: требуется смена пароля"
            if let profilesNow {
                state.savedProfiles = profilesNow.profiles
                // Иначе чужой activeId из хранилища перекроет восстановленную сессию.
                if skipPasswordChangeMayAssignActiveId(
                    saved: profilesNow,
                    restoredLogin: saved.state.sessionLogin
                ) {
                    state.activeProfileId = profilesNow.activeId
                }
            }
            backup = nil
            bump()
            return
        }
        let loginName = state.sessionLogin ?? ""
        let password = state.sessionPassword ?? ""
        if loginName.isEmpty || password.isEmpty {
            state.message = "Нет сохранённых данных для входа"
            return
        }
        let generation = bump()
        state.loading = true
        state.message = nil
        Task {
            do {
                let continued = try await client.continueWithCurrentPassword()
                guard self.generation == generation else { return }
                if case .success = continued {
                    guard let saved = saveProfile(login: loginName, password: password, activate: true),
                          sessionProfileMatchesLogin(saved, login: loginName)
                    else {
                        state.loading = false
                        state.message = "Не удалось сохранить профиль после входа"
                        return
                    }
                    if await applySuccess(login: loginName, password: password, result: continued, saved: saved) {
                        loadAll()
                    } else {
                        guard self.generation == generation else { return }
                        state.loading = false
                        state.message = "Не удалось сохранить профиль после входа"
                    }
                    return
                }
            } catch is CancellationError {
                return
            } catch {
                guard self.generation == generation else { return }
            }
            // Повторный логин выполняем здесь, не через login(), чтобы не
            // упереться в guard state.loading.
            do {
                let result = try await client.login(login: loginName, password: password)
                guard self.generation == generation else { return }
                switch result {
                case .success:
                    guard let saved = saveProfile(login: loginName, password: password, activate: true),
                          sessionProfileMatchesLogin(saved, login: loginName)
                    else {
                        state.loading = false
                        state.message = "Не удалось сохранить профиль после входа"
                        return
                    }
                    if await applySuccess(login: loginName, password: password, result: result, saved: saved) {
                        loadAll()
                    } else {
                        guard self.generation == generation else { return }
                        state.loading = false
                        state.message = "Не удалось сохранить профиль после входа"
                    }
                case .passwordChangeRequired(let token, let form):
                    state.loading = false
                    state.pendingToken = token
                    state.passwordChangeForm = form
                    state.sessionLogin = loginName
                    state.sessionPassword = password
                    state.message = "Требуется задать новый пароль"
                case .failure(let message, _):
                    state.loading = false
                    state.message = message
                }
            } catch is CancellationError {
                return
            } catch is SessionExpiredError {
                guard self.generation == generation else { return }
                loseSession("Сессия истекла. Войдите в аккаунт снова.")
            } catch {
                guard self.generation == generation else { return }
                state.loading = false
                state.message = (error as? CabinetFailure)?.message ?? "Не удалось войти"
            }
        }
    }

    func loadAll() {
        if !sensitiveSessionWorkMayStart(profileBusy: state.profileBusy, loading: false) { return }
        startNews()
        let from = state.periodFrom
        let to = state.periodTo
        let generation = bump()
        state.loading = true
        state.message = nil
        Task {
            do {
                let data = try await read { client in
                    let dashboard = try await client.dashboard()
                    let payments = try await client.payments(from: from, to: to)
                    let profile = try await client.profile()
                    return (dashboard, payments, profile)
                }
                guard self.generation == generation else { return }
                state.loading = false
                state.balance = data.0.balance
                state.accounts = data.0.accounts
                state.payments = data.1.items
                state.promisedPayments = data.1.promised
                state.profile = data.2
                updateSnapshot(dashboard: data.0, profile: data.2)
                considerMonthlyBalanceBlockNotice()
                if shouldCheckPendingCreditAfterCabinetLoad(hasToken: state.token != nil) {
                    if resultDismissed {
                        quietCreditCheck()
                    } else {
                        checkPendingCredit()
                    }
                }
            } catch is SessionExpiredError {
                guard self.generation == generation else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                return
            } catch let required as PasswordChangeRequiredError {
                guard self.generation == generation else { return }
                invalidateOps()
                state.loading = false
                // Реальный токен из ошибки нужен экрану смены пароля: с
                // заглушкой «required» он не нашёл бы pendingChanges.
                state.pendingToken = required.pendingToken.isEmpty
                    ? (state.pendingToken ?? "required")
                    : required.pendingToken
                if let form = required.form {
                    state.passwordChangeForm = form
                }
                state.message = "Кабинет требует смены пароля перед входом"
            } catch {
                guard self.generation == generation else { return }
                state.loading = false
                state.message = (error as? CabinetFailure)?.message ?? "Не удалось загрузить данные кабинета"
            }
        }
    }

    func setPeriod(from: String, to: String) {
        guard historyPeriodValid(from: from, to: to) else { return }
        state.periodFrom = from
        state.periodTo = to
        let generation = bump()
        state.loading = true
        Task {
            do {
                let result = try await read { try await $0.payments(from: from, to: to) }
                guard self.generation == generation else { return }
                state.loading = false
                state.payments = result.items
                state.promisedPayments = result.promised
            } catch is SessionExpiredError {
                guard self.generation == generation else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                return
            } catch {
                guard self.generation == generation else { return }
                state.loading = false
                state.message = (error as? CabinetFailure)?.message ?? "Не удалось загрузить историю платежей"
            }
        }
    }

    func loadInvoiceMonthTotals() {
        if state.invoiceMonthTotalsBusy { return }
        if !sensitiveSessionWorkMayStart(profileBusy: state.profileBusy, loading: false) { return }
        state.invoiceMonthTotalsBusy = true
        let generation = nextOp()
        launchOp { Task {
            do {
                let totals = try await read { try await $0.invoiceMonthTotals() }
                guard self.opStillCurrent(generation) else { return }
                state.invoiceMonthTotalsBusy = false
                state.invoiceMonthTotals = totals
            } catch is SessionExpiredError {
                guard self.opStillCurrent(generation) else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                if sessionOpClearsBusyOnCancel(captured: generation, current: self.opEpoch) {
                    state.invoiceMonthTotalsBusy = false
                }
                return
            } catch {
                guard self.opStillCurrent(generation) else { return }
                state.invoiceMonthTotalsBusy = false
            }
        } }
    }

    func openSpending() {
        if state.spendingBusy { return }
        if !sensitiveSessionWorkMayStart(profileBusy: state.profileBusy, loading: state.loading) { return }
        state.spendingMessage = nil
        state.spendingResult = nil
        state.spendingApplied = false
        state.spendingBusy = true
        let generation = nextOp()
        launchOp { Task {
            do {
                let page = try await read { try await $0.invoiceChargesPage() }
                guard self.opStillCurrent(generation) else { return }
                state.spendingBusy = false
                state.spendingForm = page.form
                let period = page.form.period ?? currentSpendMonth()
                state.spendingYear = period.year
                state.spendingMonth = period.month
                state.spendingResult = page.result
                state.spendingApplied = !page.result.rows.isEmpty
            } catch is SessionExpiredError {
                guard self.opStillCurrent(generation) else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                if sessionOpClearsBusyOnCancel(captured: generation, current: self.opEpoch) { state.spendingBusy = false }
                return
            } catch {
                guard self.opStillCurrent(generation) else { return }
                state.spendingBusy = false
                state.spendingMessage = (error as? CabinetFailure)?.message ?? "Не удалось загрузить расход средств"
            }
        } }
    }

    func shiftSpendingMonth(_ delta: Int) {
        let next = spendMonthShift(SpendMonth(year: state.spendingYear, month: state.spendingMonth), by: delta)
        state.spendingYear = next.year
        state.spendingMonth = next.month
    }

    func setSpendingMonth(_ month: Int) {
        guard (1...12).contains(month) else { return }
        // Picker после «Применить» может снова записать тот же месяц и стереть таблицу.
        guard spendingPeriodSelectionChanged(current: state.spendingMonth, next: month) else { return }
        state.spendingMonth = month
    }

    func setSpendingYear(_ year: Int) {
        guard spendingPeriodSelectionChanged(current: state.spendingYear, next: year) else { return }
        state.spendingYear = year
    }

    func applySpending() {
        guard let form = state.spendingForm else { return }
        guard let agrmid = form.agrmid, !agrmid.isEmpty, agrmid != "0" else {
            state.spendingMessage = "Не удалось определить договор"
            return
        }
        if state.spendingBusy { return }
        if !sensitiveSessionWorkMayStart(profileBusy: state.profileBusy, loading: state.loading) { return }
        state.spendingBusy = true
        state.spendingMessage = nil
        let vgid = form.vgid?.isEmpty == false ? (form.vgid ?? "0") : "0"
        let period = spendMonthPeriodValue(SpendMonth(year: state.spendingYear, month: state.spendingMonth))
        let generation = nextOp()
        launchOp { Task {
            do {
                let result = try await read { try await $0.invoiceCharges(agrmid: agrmid, vgid: vgid, period: period) }
                guard self.opStillCurrent(generation) else { return }
                state.spendingBusy = false
                state.spendingResult = result
                state.spendingApplied = true
                if result.rows.isEmpty {
                    state.spendingMessage = "Кабинет не вернул расход за выбранный месяц"
                }
            } catch is SessionExpiredError {
                guard self.opStillCurrent(generation) else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                if sessionOpClearsBusyOnCancel(captured: generation, current: self.opEpoch) { state.spendingBusy = false }
                return
            } catch {
                guard self.opStillCurrent(generation) else { return }
                state.spendingBusy = false
                state.spendingMessage = (error as? CabinetFailure)?.message ?? "Не удалось загрузить расход средств"
            }
        } }
    }

    func closeSpending() {
        if state.spendingBusy { return }
        state.spendingForm = nil
        state.spendingResult = nil
        state.spendingApplied = false
        state.spendingMessage = nil
    }

    func showPayment(suggested: String?) {
        state.paymentSuggestedSum = suggested
        subScreen = .pay
    }

    func openPayment(suggested: String?) {
        if state.paymentBusy { return }
        if !sensitiveSessionWorkMayStart(profileBusy: state.profileBusy, loading: state.loading) { return }
        state.paymentSuggestedSum = suggested
        state.paymentMessage = nil
        state.paymentMessageSuccess = false
        state.paymentBusy = true
        let generation = nextOp()
        launchOp { Task {
            do {
                let form = try await read { try await $0.paymentForm() }
                guard self.opStillCurrent(generation) else { return }
                state.paymentBusy = false
                state.paymentForm = form
            } catch is SessionExpiredError {
                guard self.opStillCurrent(generation) else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                if sessionOpClearsBusyOnCancel(captured: generation, current: self.opEpoch) { state.paymentBusy = false }
                return
            } catch {
                guard self.opStillCurrent(generation) else { return }
                state.paymentBusy = false
                state.paymentMessage = (error as? CabinetFailure)?.message ?? "Не удалось загрузить форму оплаты"
            }
        } }
    }

    func openPromised() {
        if state.paymentBusy { return }
        if !sensitiveSessionWorkMayStart(profileBusy: state.profileBusy, loading: state.loading) { return }
        state.paymentMessage = nil
        state.paymentMessageSuccess = false
        state.paymentBusy = true
        let generation = nextOp()
        launchOp { Task {
            do {
                let info = try await read { try await $0.promisedPayment() }
                guard self.opStillCurrent(generation) else { return }
                state.paymentBusy = false
                state.promisedInfo = info
            } catch is SessionExpiredError {
                guard self.opStillCurrent(generation) else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                if sessionOpClearsBusyOnCancel(captured: generation, current: self.opEpoch) { state.paymentBusy = false }
                return
            } catch {
                guard self.opStillCurrent(generation) else { return }
                state.paymentBusy = false
                state.paymentMessage = (error as? CabinetFailure)?.message ?? "Не удалось загрузить обещанный платёж"
            }
        } }
    }

    func closePayment() {
        if state.paymentBusy { return }
        state.paymentForm = nil
        state.promisedInfo = nil
        state.paymentMessage = nil
        state.paymentMessageSuccess = false
        state.paymentSuggestedSum = nil
        state.paymentGatewayUrl = nil
        paymentGatewayProfileId = nil
        paymentGatewayStartedAt = 0
    }

    func submitPayment(sum: String, email: String) {
        if state.paymentBusy { return }
        if !sensitiveSessionWorkMayStart(profileBusy: state.profileBusy, loading: state.loading) { return }
        state.paymentBusy = true
        state.paymentMessage = nil
        state.paymentMessageSuccess = false
        let generation = nextOp()
        launchOp { Task {
            do {
                let url = try await read(retryOnExpiry: false) { try await $0.submitPayment(sum: sum, email: email) }
                // Побочный эффект (заявка и окно шлюза) только в живой сессии.
                guard self.opStillCurrent(generation) else { return }
                // Шлюз принят заявку: фиксируем её до зачисления и открываем
                // нативное окно оплаты вместо системного браузера.
                rememberPendingPayment(sum)
                state.paymentBusy = false
                state.paymentGatewayUrl = url
                // Запоминаем владельца окна до возможной смены абонента.
                paymentGatewayProfileId = state.activeProfileId ?? legacyProfileId
                paymentGatewayStartedAt = VidikonLocks.notifications.withLock {
                    NotificationStateStore(profileId: paymentGatewayProfileId ?? legacyProfileId)
                        .pendingPaymentStartedAt
                }
            } catch is SessionExpiredError {
                guard self.opStillCurrent(generation) else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                if sessionOpClearsBusyOnCancel(captured: generation, current: self.opEpoch) { state.paymentBusy = false }
                return
            } catch {
                guard self.opStillCurrent(generation) else { return }
                state.paymentBusy = false
                state.paymentMessage = (error as? CabinetFailure)?.message ?? "Не удалось начать оплату"
            }
        } }
    }

    private func clearPendingPayment() {
        let profileId = state.activeProfileId ?? legacyProfileId
        VidikonLocks.notifications.withLock {
            let store = NotificationStateStore(profileId: profileId)
            store.pendingPaymentSum = nil
            store.pendingPaymentStartedAt = 0
        }
    }

    /** Заявка ждёт зачисления: сумма и время отправки хранятся в состоянии абонента. */
    private func rememberPendingPayment(_ sum: String) {
        let profileId = state.activeProfileId ?? legacyProfileId
        VidikonLocks.notifications.withLock {
            let store = NotificationStateStore(profileId: profileId)
            store.pendingPaymentSum = sum.trimmingCharacters(in: .whitespaces)
            store.pendingPaymentStartedAt = Int64(Date().timeIntervalSince1970 * 1000)
        }
        // Новая заявка — экран результата снова можно показывать.
        resultDismissed = false
    }

    /**
     * Окно оплаты закрыто (кнопкой, системной навигацией или возвратом шлюза
     * на домен кабинета): сразу проверяем историю — зачисление могло пройти
     * уже сейчас.
     *
     * [progressed] — пользователь уходил со стартовой страницы шлюза (жал
     * «Оплатить», попадал на 3-D Secure). Если нет — оплаты, скорее всего,
     * не было: экран результата не показываем, заявку оставляем тихо (её
     * закроет тихая проверка при возвращении в приложение или срок жизни).
     */
    func paymentWindowClosed(progressed: Bool) {
        let gatewayProfileId = paymentGatewayProfileId
        let gatewayStartedAt = paymentGatewayStartedAt
        paymentGatewayProfileId = nil
        paymentGatewayStartedAt = 0
        state.paymentGatewayUrl = nil
        let deferred = deferredProfileSwitch
        deferredProfileSwitch = nil
        // Пока меняется абонент, закрытие шлюза не должно чистить чужую
        // заявку и публиковать итог прошлого кабинета.
        if !state.profileBusy {
            let pendingProfileId = state.activeProfileId ?? legacyProfileId
            let pendingStartedAt = VidikonLocks.notifications.withLock {
                NotificationStateStore(profileId: pendingProfileId).pendingPaymentStartedAt
            }
            let sameRequest = paymentWindowCloseMatchesRequest(
                gatewayProfileId: gatewayProfileId,
                currentProfileId: pendingProfileId,
                gatewayStartedAt: gatewayStartedAt,
                currentStartedAt: pendingStartedAt
            )
            if progressed {
                if sameRequest { checkPendingCredit() }
            } else {
                // Пользователь ушёл со стартовой страницы шлюза, не начав оплату:
                // не показываем «Ожидание зачисления...» при следующем возвращении.
                // Чужая живая заявка (другой абонент) при этом не гасится.
                if pendingPaymentMayClearOnAbandonedClose(
                    progressed: progressed,
                    profileBusy: state.profileBusy,
                    gatewayProfileId: gatewayProfileId,
                    pendingProfileId: pendingProfileId,
                    gatewayStartedAt: gatewayStartedAt,
                    pendingStartedAt: pendingStartedAt
                ) {
                    clearPendingPayment()
                }
            }
        }
        if let deferred {
            _ = switchProfile(id: deferred.id, silent: deferred.silent)
        }
    }

    /** Итоговый экран закрыт — возвращаемся на вкладку «Баланс». */
    func dismissPaymentResult() {
        resultDismissed = true
        resultPollJob?.cancel()
        resultPollJob = nil
        state.paymentResult = nil
        // Окно закрыто — фоновую проверку останавливаем: зачисление дойдёт
        // до пользователя тихой проверкой при возвращении в приложение.
    }

    /** Приложение вернулось на передний план: заявка могла ждать зачисления,
     *  пока процесс был закрыт, — проверяем сразу и обновляем баланс. */
    func onAppResumed() {
        // Тап по уведомлению: сначала восстанавливаем сессию и открываем
        // запрошенную вкладку — проверка заявки на оплату может вызвать
        // потерю сессии и перезаписать навигацию.
        // Пока меняется абонент, проверка зачисления смотрела бы чужой кабинет.
        guard appResumeMayCheckCredit(
            profileBusy: state.profileBusy,
            notificationOpenPending: notificationOpenPending,
            paymentGatewayOpen: state.paymentGatewayUrl != nil
        ) else { return }
        guard creditCheckMayRun(pendingToken: state.pendingToken) else { return }
        // Экран результата уже опрашивает зачисление сам.
        if resultPollJob != nil { return }
        if resultDismissed {
            // Экран закрывали сами: тихая проверка без показа результата.
            quietCreditCheck()
            return
        }
        checkPendingCredit()
    }

    /**
     * Проверка заявки на зачисление. При зачислении сразу тянет свежий
     * дашборд — вкладка «Баланс» не должна показывать старое до перезапуска.
     */
    private func checkPendingCredit() {
        // Без активной сессии проверять нечем: холодный старт сначала логинится.
        guard state.token != nil else { return }
        guard creditCheckMayRun(pendingToken: state.pendingToken) else { return }
        if resultDismissed {
            quietCreditCheck()
            return
        }
        guard sensitiveSessionWorkMayStart(profileBusy: state.profileBusy, loading: false) else { return }
        let profileId = state.activeProfileId ?? legacyProfileId
        let store = NotificationStateStore(profileId: profileId)
        let startedAt = store.pendingPaymentStartedAt
        guard startedAt != 0 else { return }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if nowMs - startedAt >= paymentPendingTtlMs {
            // Срок истёк: не показываем «не зачислено» и не запускаем опрос.
            VidikonLocks.notifications.withLock {
                if store.pendingPaymentStartedAt == startedAt {
                    store.pendingPaymentSum = nil
                    store.pendingPaymentStartedAt = 0
                }
            }
            return
        }
        let attemptSum = store.pendingPaymentSum
        resultPollJob?.cancel()
        resultPollJob = nil
        let generation = nextOp()
        launchOp { Task {
            var credited: Payment? = nil
            var balanceText: String? = nil
            do {
                let payments = try await read { try await $0.paymentHistory() }
                VidikonLocks.notifications.withLock {
                    // Пока шёл запрос, заявку могли закрыть (опрос): не
                    // публикуем по ней устаревший «не зачислено».
                    guard self.opStillCurrent(generation), store.pendingPaymentStartedAt == startedAt else { return }
                    let match = matchPendingPayment(
                        payments: payments,
                        seenKeys: store.seenPaymentKeys,
                        startedAt: startedAt,
                        expectedSum: attemptSum
                    )
                    if let match {
                        credited = match
                        // Платёж показан в приложении — помечаем его увиденным,
                        // чтобы общее уведомление «новый платёж» не повторилось.
                        let known = payments.compactMap { paymentKey($0) }
                        store.seenPaymentKeys = mergePaymentKeys(known, store.seenPaymentKeys)
                        store.pendingPaymentSum = nil
                        store.pendingPaymentStartedAt = 0
                    }
                }
                if let credited {
                    let dashboard = try await read { try await $0.dashboard() }
                    // После await сессию могли стереть: баланс и экран
                    // результата чужой/пустой сессии не публикуем.
                    guard self.opStillCurrent(generation) else { return }
                    balanceText = [dashboard.balance.balance, dashboard.balance.currency]
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
                    // Баланс в состоянии тоже обновляем: вкладка «Баланс»
                    // под результатом должна показывать свежую сумму.
                    state.balance = dashboard.balance
                    state.accounts = dashboard.accounts
                }
            } catch is SessionExpiredError {
                guard self.opStillCurrent(generation) else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
                return
            } catch is CancellationError {
                return
            } catch {
                // Проверка не удалась — заявка осталась, опрос догонит её сам.
            }
            guard self.opStillCurrent(generation) else { return }
            let currentStarted = VidikonLocks.notifications.withLock { store.pendingPaymentStartedAt }
            guard paymentResultStillApplies(
                capturedStartedAt: startedAt,
                currentStartedAt: currentStarted,
                credited: credited != nil,
                epochCurrent: true
            ) else { return }
            let trimmed = credited?.amount?.trimmingCharacters(in: .whitespaces) ?? ""
            state.paymentResult = PaymentResult(
                credited: credited != nil,
                amount: trimmed.isEmpty ? attemptSum : trimmed,
                balance: balanceText
            )
            if credited == nil {
                // Пока экран результата открыт — проверяем каждые 10 секунд.
                startCreditPolling(startedAt: startedAt, profileId: profileId)
            }
        } }
    }

    /**
     * Опрос зачисления, пока открыт экран результата: платёж появился —
     * экран живо превращается в «Выполнен» с обновлённым балансом.
     * Экран закрыли — проверку останавливаем.
     */
    private func startCreditPolling(startedAt: Int64, profileId: String) {
        resultPollJob?.cancel()
        creditPollGeneration += 1
        let pollGeneration = creditPollGeneration
        let epoch = opEpoch
        let store = NotificationStateStore(profileId: profileId)
        let profile = state.activeProfile
        resultPollJob = Task {
            let pollDeadline = Int64(Date().timeIntervalSince1970 * 1000) + creditPollMaxMs
            // Опрашиваем, пока открыто окно: закрытие экрана отменяет задачу.
            while !Task.isCancelled, state.paymentResult != nil {
                try? await Task.sleep(nanoseconds: paymentPollIntervalMs)
                if Task.isCancelled || state.paymentResult == nil { break }
                // Новый опрос уже запущен, абонента сменили или заявка
                // просрочена: этот цикл больше не про неё.
                if pollGeneration != creditPollGeneration { break }
                if !self.opStillCurrent(epoch) { break }
                if (state.activeProfileId ?? legacyProfileId) != profileId { break }
                let now = Int64(Date().timeIntervalSince1970 * 1000)
                if now - startedAt >= paymentPendingTtlMs { break }
                // Опрос открытого экрана ограничен по времени: дальше заявку
                // догоняют фон и возвращение в приложение.
                if now >= pollDeadline { break }
                do {
                    let payments = try await read { try await $0.paymentHistory() }
                    guard self.opStillCurrent(epoch) else { break }
                    var credited: Payment? = nil
                    VidikonLocks.notifications.withLock {
                        guard self.opStillCurrent(epoch), store.pendingPaymentStartedAt == startedAt else { return }
                        let match = matchPendingPayment(
                            payments: payments,
                            seenKeys: store.seenPaymentKeys,
                            startedAt: startedAt,
                            expectedSum: store.pendingPaymentSum
                        )
                        if let match {
                            credited = match
                            let known = payments.compactMap { paymentKey($0) }
                            store.seenPaymentKeys = mergePaymentKeys(known, store.seenPaymentKeys)
                            store.pendingPaymentSum = nil
                            store.pendingPaymentStartedAt = 0
                        }
                    }
                    if let credited {
                        let dashboard = try await read { try await $0.dashboard() }
                        guard self.opStillCurrent(epoch) else { break }
                        let balanceText = [dashboard.balance.balance, dashboard.balance.currency]
                            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
                        state.balance = dashboard.balance
                        state.accounts = dashboard.accounts
                        state.paymentResult = PaymentResult(
                            credited: true,
                            amount: credited.amount?.trimmingCharacters(in: .whitespaces) ?? "",
                            balance: balanceText
                        )
                        _ = await NotificationPoster.showPaymentCredited(
                            profileId: profileId,
                            contract: profile?.contract,
                            address: profile?.address,
                            amount: parseMoney(credited.amount)
                        )
                        break
                    }
                } catch is SessionExpiredError {
                    guard self.opStillCurrent(epoch) else { break }
                    loseSession("Сессия истекла. Войдите в кабинет снова.")
                    break
                } catch is CancellationError {
                    break
                } catch {
                    // Одиночный сбой сети — следующий тик повторит.
                }
            }
            // Только свой Task: иначе завершение старого опроса обнулило бы
            // ссылку на уже запущенный новый.
            if pollGeneration == creditPollGeneration { resultPollJob = nil }
        }
    }

    /**
     * Тихая проверка после закрытого экрана результата: при зачислении
     * обновляем баланс и показываем уведомление, экран не открываем заново.
     */
    private func quietCreditCheck() {
        guard creditCheckMayRun(pendingToken: state.pendingToken) else { return }
        let profileId = state.activeProfileId ?? legacyProfileId
        let store = NotificationStateStore(profileId: profileId)
        let startedAt = store.pendingPaymentStartedAt
        guard startedAt != 0, state.token != nil, !quietCreditRunning else { return }
        quietCreditRunning = true
        let epoch = opEpoch
        launchOp { Task {
            defer { quietCreditRunning = false }
            do {
                let now = Int64(Date().timeIntervalSince1970 * 1000)
                if now - startedAt >= paymentPendingTtlMs {
                    // Срок истёк: шлюз, скорее всего, покинули без оплаты.
                    VidikonLocks.notifications.withLock {
                        store.pendingPaymentSum = nil
                        store.pendingPaymentStartedAt = 0
                    }
                    return
                }
                let payments = try await read { try await $0.paymentHistory() }
                guard self.opStillCurrent(epoch) else { return }
                var credited: Payment? = nil
                VidikonLocks.notifications.withLock {
                    guard self.opStillCurrent(epoch), store.pendingPaymentStartedAt == startedAt else { return }
                    let match = matchPendingPayment(
                        payments: payments,
                        seenKeys: store.seenPaymentKeys,
                        startedAt: startedAt,
                        expectedSum: store.pendingPaymentSum
                    )
                    if let match {
                        credited = match
                        let known = payments.compactMap { paymentKey($0) }
                        store.seenPaymentKeys = mergePaymentKeys(known, store.seenPaymentKeys)
                        store.pendingPaymentSum = nil
                        store.pendingPaymentStartedAt = 0
                    }
                }
                if let credited {
                    let dashboard = try await read { try await $0.dashboard() }
                    guard self.opStillCurrent(epoch) else { return }
                    state.balance = dashboard.balance
                    state.accounts = dashboard.accounts
                    let profile = state.activeProfile
                    _ = await NotificationPoster.showPaymentCredited(
                        profileId: profileId,
                        contract: profile?.contract,
                        address: profile?.address,
                        amount: parseMoney(credited.amount)
                    )
                }
            } catch is SessionExpiredError {
                // Тихая проверка не должна ронять сессию: проверка повторится.
            } catch is CancellationError {
                // Отмена не критична.
            } catch {
                // Одиночный сбой — не критично.
            }
        } }
    }

    func submitPromised(sum: String) {
        if state.paymentBusy { return }
        guard let info = state.promisedInfo else {
            state.paymentMessage = "Данные обещанного платежа не загружены"
            return
        }
        state.paymentBusy = true
        state.paymentMessage = nil
        state.paymentMessageSuccess = false
        let generation = nextOp()
        launchOp { Task {
            do {
                _ = try await read(retryOnExpiry: false) { try await $0.submitPromisedPayment(info: info, sum: sum) }
                guard self.opStillCurrent(generation) else { return }
                state.paymentBusy = false
                state.paymentMessage = promisedPaymentSuccessMessage
                state.paymentMessageSuccess = true
                let from = state.periodFrom
                let to = state.periodTo
                if let result = try? await read({ try await $0.payments(from: from, to: to) }) {
                    guard self.opStillCurrent(generation) else { return }
                    state.payments = result.items
                    state.promisedPayments = result.promised
                }
            } catch is SessionExpiredError {
                guard self.opStillCurrent(generation) else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                if sessionOpClearsBusyOnCancel(captured: generation, current: self.opEpoch) { state.paymentBusy = false }
                return
            } catch {
                guard self.opStillCurrent(generation) else { return }
                state.paymentBusy = false
                state.paymentMessage = (error as? CabinetFailure)?.message ?? "Не удалось провести обещанный платеж"
            }
        } }
    }

    func openPasswordChange() {
        if state.passwordChangeBusy { return }
        state.passwordChangeBusy = true
        state.passwordChangeMessage = nil
        let generation = nextOp()
        launchOp { Task {
            do {
                let form = try await read { try await $0.passwordChangeForm() }
                guard self.opStillCurrent(generation) else { return }
                state.passwordChangeBusy = false
                state.passwordChangeForm = form
            } catch is SessionExpiredError {
                guard self.opStillCurrent(generation) else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                if sessionOpClearsBusyOnCancel(captured: generation, current: self.opEpoch) { state.passwordChangeBusy = false }
                return
            } catch {
                guard self.opStillCurrent(generation) else { return }
                state.passwordChangeBusy = false
                state.passwordChangeMessage = (error as? CabinetFailure)?.message ?? "Не удалось загрузить форму смены пароля"
            }
        } }
    }

    func changePasswordInSession(current: String, newPassword: String, confirm: String) {
        if state.passwordChangeBusy { return }
        guard let form = state.passwordChangeForm else {
            state.passwordChangeMessage = "Форма смены пароля ещё не загружена"
            return
        }
        let loginName = state.sessionLogin ?? ""
        state.passwordChangeBusy = true
        state.passwordChangeMessage = nil
        let generation = nextOp()
        let screen = subScreen
        launchOp { Task {
            do {
                let result = try await client.changePasswordInSession(
                    form: form,
                    currentPassword: current,
                    newPassword: newPassword,
                    confirmPassword: confirm,
                    loginName: loginName
                )
                guard self.opStillCurrent(generation) else { return }
                switch result {
                case .changed(let session):
                    let saved = saveProfile(login: loginName, password: newPassword, activate: true)
                    if saved?.activeFor(loginName) == nil {
                        loseSession("Пароль изменён, но не удалось сохранить профиль. Войдите снова.")
                    } else {
                        guard await applySuccess(
                            login: loginName,
                            password: newPassword,
                            result: session,
                            saved: saved!,
                        ) else {
                            if sessionOpClearsBusyAfterFailedApply(
                                stillCurrent: self.opStillCurrent(generation),
                                clearsOnCancel: sessionOpClearsBusyOnCancel(
                                    captured: generation,
                                    current: self.opEpoch,
                                ),
                            ) {
                                state.passwordChangeBusy = false
                            }
                            return
                        }
                        guard self.opStillCurrent(generation) else { return }
                        state.successMessage = "Пароль успешно изменен"
                        state.passwordChangeBusy = false
                        if self.subScreen == screen { self.subScreen = nil }
                    }
                case .failure(let message, let refreshed, let changed):
                    if changed {
                        _ = saveProfile(login: loginName, password: newPassword, activate: true)
                        loseSession(message)
                    } else {
                        state.passwordChangeBusy = false
                        state.passwordChangeMessage = message
                        if let refreshed { state.passwordChangeForm = refreshed }
                    }
                }
            } catch is SessionExpiredError {
                guard self.opStillCurrent(generation) else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                if sessionOpClearsBusyOnCancel(captured: generation, current: self.opEpoch) { state.passwordChangeBusy = false }
                return
            } catch {
                guard self.opStillCurrent(generation) else { return }
                state.passwordChangeBusy = false
                state.passwordChangeMessage = (error as? CabinetFailure)?.message ?? "Не удалось сменить пароль"
            }
        } }
    }

    func openVoluntary() {
        if state.voluntaryBusy { return }
        state.voluntaryBusy = true
        state.voluntaryMessage = nil
        state.voluntaryCompleted = false
        let generation = nextOp()
        launchOp { Task {
            do {
                let form = try await read { try await $0.voluntaryBlockForm() }
                guard self.opStillCurrent(generation) else { return }
                state.voluntaryBusy = false
                state.voluntaryForm = form
            } catch is SessionExpiredError {
                guard self.opStillCurrent(generation) else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                if sessionOpClearsBusyOnCancel(captured: generation, current: self.opEpoch) { state.voluntaryBusy = false }
                return
            } catch {
                guard self.opStillCurrent(generation) else { return }
                state.voluntaryBusy = false
                state.voluntaryMessage = (error as? CabinetFailure)?.message ?? "Не удалось загрузить добровольную блокировку"
            }
        } }
    }

    func submitVoluntary(start: String, end: String, days: Int) {
        if state.voluntaryBusy { return }
        guard let form = state.voluntaryForm else { return }
        guard voluntaryDurationAllowed(days), voluntaryStartDateAllowed(start) else { return }
        state.voluntaryBusy = true
        state.voluntaryMessage = nil
        state.voluntaryCompleted = false
        let generation = nextOp()
        launchOp { Task {
            do {
                let result = try await read(retryOnExpiry: false) {
                    try await $0.submitVoluntaryBlock(form: form, startDate: start, endDate: end, duration: days)
                }
                guard self.opStillCurrent(generation) else { return }
                state.voluntaryBusy = false
                switch result {
                case .needConfirm(let preview):
                    state.voluntaryPreview = preview
                case .failure(let message):
                    state.voluntaryMessage = message
                case .success(let message):
                    state.voluntaryMessage = message
                    state.voluntaryCompleted = true
                }
            } catch is SessionExpiredError {
                guard self.opStillCurrent(generation) else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                if sessionOpClearsBusyOnCancel(captured: generation, current: self.opEpoch) { state.voluntaryBusy = false }
                return
            } catch {
                guard self.opStillCurrent(generation) else { return }
                state.voluntaryBusy = false
                state.voluntaryMessage = (error as? CabinetFailure)?.message ?? "Не удалось назначить блокировку"
            }
        } }
    }

    func confirmVoluntary() {
        if state.voluntaryBusy { return }
        guard let preview = state.voluntaryPreview else { return }
        state.voluntaryBusy = true
        let generation = nextOp()
        launchOp { Task {
            do {
                let result = try await read(retryOnExpiry: false) { try await $0.confirmVoluntaryBlock(preview) }
                guard self.opStillCurrent(generation) else { return }
                state.voluntaryBusy = false
                state.voluntaryPreview = nil
                switch result {
                case .success(let message):
                    state.voluntaryMessage = message
                    state.voluntaryCompleted = true
                    state.voluntaryForm = nil
                case .failure(let message):
                    state.voluntaryMessage = message
                    state.voluntaryCompleted = false
                case .needConfirm(let again):
                    state.voluntaryPreview = again
                    state.voluntaryMessage = "Подтверждение не было принято кабинетом"
                }
            } catch is SessionExpiredError {
                guard self.opStillCurrent(generation) else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                if sessionOpClearsBusyOnCancel(captured: generation, current: self.opEpoch) { state.voluntaryBusy = false }
                return
            } catch {
                guard self.opStillCurrent(generation) else { return }
                state.voluntaryBusy = false
                state.voluntaryMessage = (error as? CabinetFailure)?.message ?? "Не удалось подтвердить блокировку"
            }
        } }
    }

    func dismissVoluntaryPreview() {
        if state.voluntaryBusy { return }
        state.voluntaryPreview = nil
    }

    func closeVoluntary() {
        if state.voluntaryBusy { return }
        state.voluntaryForm = nil
        state.voluntaryPreview = nil
        state.voluntaryMessage = nil
        state.voluntaryCompleted = false
    }

    func openAvailableInternet() {
        if state.availableInternetBusy { return }
        state.availableInternetBusy = true
        state.availableInternetMessage = nil
        state.availableInternetCompleted = false
        let generation = nextOp()
        launchOp { Task {
            do {
                let page = try await read { try await $0.availableInternetPage() }
                guard self.opStillCurrent(generation) else { return }
                guard self.subScreen == .availableInternet else {
                    state.availableInternetBusy = false
                    return
                }
                state.availableInternetBusy = false
                state.availableInternetPage = page
            } catch is SessionExpiredError {
                guard self.opStillCurrent(generation) else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                if sessionOpClearsBusyOnCancel(captured: generation, current: self.opEpoch) {
                    state.availableInternetBusy = false
                }
                return
            } catch {
                guard self.opStillCurrent(generation) else { return }
                state.availableInternetBusy = false
                state.availableInternetPage = availableInternetFallbackPage()
                state.availableInternetMessage = (error as? CabinetFailure)?.message
                    ?? "Не удалось загрузить услугу «Доступный интернет»"
            }
        } }
    }

    /// «Отмена»: вкладка «Баланс», без запроса кабинета.
    func cancelAvailableInternet() {
        if state.availableInternetBusy, state.availableInternetPage != nil { return }
        closeAvailableInternet()
        subScreen = nil
        tab = .balance
    }

    func closeAvailableInternet() {
        if state.availableInternetBusy, state.availableInternetPage != nil { return }
        state.availableInternetBusy = false
        state.availableInternetPage = nil
        state.availableInternetMessage = nil
        state.availableInternetCompleted = false
    }

    /// Собирает GET подключения и follow-up «Мои аккаунты». На проверке не нажимать.
    func connectAvailableInternet() {
        if state.availableInternetBusy { return }
        let page = state.availableInternetPage ?? availableInternetFallbackPage()
        guard page.connectRequest.method == "GET",
              page.connectRequest.path == availableInternetConnectPath,
              page.followUpRequest.method == "GET",
              page.followUpRequest.path == availableInternetFollowUpPath
        else { return }
        state.availableInternetBusy = true
        state.availableInternetMessage = nil
        state.availableInternetCompleted = false
        let generation = nextOp()
        launchOp { Task {
            do {
                let dashboard = try await read(retryOnExpiry: false) {
                    try await $0.connectAvailableInternet()
                }
                guard self.opStillCurrent(generation) else { return }
                state.balance = dashboard.balance
                state.accounts = dashboard.accounts
                state.availableInternetBusy = false
                state.availableInternetCompleted = true
                closeAvailableInternet()
                subScreen = nil
                tab = .balance
            } catch is SessionExpiredError {
                guard self.opStillCurrent(generation) else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                if sessionOpClearsBusyOnCancel(captured: generation, current: self.opEpoch) {
                    state.availableInternetBusy = false
                }
                return
            } catch {
                guard self.opStillCurrent(generation) else { return }
                state.availableInternetBusy = false
                state.availableInternetMessage = (error as? CabinetFailure)?.message
                    ?? "Не удалось подключить услугу"
            }
        } }
    }

    // MARK: Смена тарифного плана

    func checkTariffAvailability() {
        if state.tariffListBusy || state.tariffChangeBusy { return }
        let generation = nextOp()
        launchOp { Task {
            do {
                _ = try await read { try await $0.tariffChangeAccounts() }
                guard self.opStillCurrent(generation) else { return }
                state.tariffAvailable = true
            } catch is SessionExpiredError {
                guard self.opStillCurrent(generation) else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                return
            } catch {
                guard self.opStillCurrent(generation) else { return }
                state.tariffAvailable = false
            }
        } }
    }

    func openTariffList() {
        if state.tariffListBusy { return }
        state.tariffListBusy = true
        state.tariffListMessage = nil
        subScreen = .tariffList
        let generation = nextOp()
        launchOp { Task {
            do {
                let accounts = try await read { try await $0.tariffChangeAccounts() }
                guard self.opStillCurrent(generation) else { return }
                state.tariffAccounts = accounts
                // step=1 отражает сессию: первый vgid и есть учётная запись
                // активного абонента (у остальных логинов будут свои).
                let options = try await read { try await $0.tariffOptions(vgid: accounts[0].vgid) }
                guard self.opStillCurrent(generation) else { return }
                state.tariffVgid = accounts[0].vgid
                state.tariffOptions = options
                state.tariffListBusy = false
            } catch is SessionExpiredError {
                guard self.opStillCurrent(generation) else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                if sessionOpClearsBusyOnCancel(captured: generation, current: self.opEpoch) { state.tariffListBusy = false }
                return
            } catch {
                guard self.opStillCurrent(generation) else { return }
                state.tariffListBusy = false
                state.tariffListMessage = (error as? CabinetFailure)?.message ?? "Не удалось загрузить тарифы"
            }
        } }
    }

    func selectTariff(_ option: TariffOption) {
        if state.tariffChangeBusy { return }
        guard let vgid = state.tariffVgid, !vgid.isEmpty else { return }
        state.selectedTariff = option
        state.tariffChangeInfo = nil
        state.tariffChangeMessage = nil
        state.tariffChangeMessageSuccess = false
        state.tariffChangeBusy = true
        subScreen = .tariffChange
        let generation = nextOp()
        launchOp { Task {
            do {
                let info = try await read { try await $0.tariffChangeInfo(vgid: vgid, tarid: option.tarid) }
                guard self.opStillCurrent(generation) else { return }
                state.tariffChangeInfo = info
                state.tariffChangeBusy = false
            } catch is SessionExpiredError {
                guard self.opStillCurrent(generation) else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                if sessionOpClearsBusyOnCancel(captured: generation, current: self.opEpoch) { state.tariffChangeBusy = false }
                return
            } catch {
                guard self.opStillCurrent(generation) else { return }
                state.tariffChangeBusy = false
                state.tariffChangeMessage = (error as? CabinetFailure)?.message ?? "Не удалось открыть форму смены тарифа"
            }
        } }
    }

    func submitTariffChange(date: String) {
        if state.tariffChangeBusy { return }
        guard let info = state.tariffChangeInfo else { return }
        state.tariffChangeBusy = true
        state.tariffChangeMessage = nil
        state.tariffChangeMessageSuccess = false
        let generation = nextOp()
        launchOp { Task {
            do {
                let message = try await read(retryOnExpiry: false) { try await $0.submitTariffChange(vgid: info.vgid, tarid: info.tarid, date: date) }
                guard self.opStillCurrent(generation) else { return }
                // Успех: закрываем подэкран, сообщение показывает вкладка «Услуги».
                state.tariffChangeBusy = false
                state.tariffOptions = []
                subScreen = nil
                state.successMessage = message
            } catch is SessionExpiredError {
                guard self.opStillCurrent(generation) else { return }
                loseSession("Сессия истекла. Войдите в кабинет снова.")
            } catch is CancellationError {
                if sessionOpClearsBusyOnCancel(captured: generation, current: self.opEpoch) { state.tariffChangeBusy = false }
                return
            } catch {
                guard self.opStillCurrent(generation) else { return }
                state.tariffChangeBusy = false
                state.tariffChangeMessage = (error as? CabinetFailure)?.message ?? "Не удалось запланировать смену тарифа"
            }
        } }
    }

    // MARK: Каталог «Другие доступные тарифы» (VK-маркет, публичные данные)

    /// Вход в каталог с вкладки «Тарифы и услуги».
    // --- Подключение: заявка «Стать клиентом» и «Проверка возможности подключения». ---

    /// Вход на экран заявки: сбрасываем прошлое состояние формы.
    func openLeadForm() {
        state.leadBusy = false
        state.leadDone = false
        state.leadMessage = nil
    }

    /// Вход на экран проверки: адреса всегда тянутся с сайта заново.
    func openConnectionCheck() {
        state.checkStreets = []
        state.checkStreetsBusy = false
        state.checkStreetsMessage = nil
        state.checkAddressDb = nil
        state.checkBusy = false
        state.checkDone = false
        state.checkMessage = nil
        loadConnectionCheckData()
    }

    func retryConnectionCheckData() {
        loadConnectionCheckData()
    }

    private func loadConnectionCheckData() {
        guard !state.checkStreetsBusy else { return }
        state.checkStreetsBusy = true
        state.checkStreetsMessage = nil
        connectTask?.cancel()
        connectGeneration += 1
        let generation = connectGeneration
        connectTask = Task { [weak self] in
            guard let self else { return }
            do {
                let streets = try await connect.streets()
                let db = try await connect.addressDb()
                guard connectWorkStillCurrent(captured: generation, current: self.connectGeneration) else { return }
                state.checkStreets = streets
                state.checkAddressDb = db
                state.checkStreetsBusy = false
                state.checkStreetsMessage = nil
            } catch is CancellationError {
                // Игнорируем: отменённая загрузка не показатель ошибки.
            } catch {
                guard connectWorkStillCurrent(captured: generation, current: self.connectGeneration) else { return }
                state.checkStreetsBusy = false
                state.checkStreetsMessage =
                    (error as? LocalizedError)?.errorDescription
                    ?? "Не удалось загрузить адреса. Проверьте интернет и попробуйте ещё раз."
            }
        }
    }

    /// Отправка заявки «Оставить заявку» (Имя + Телефон).
    func submitLead(name: String, phone: String) {
        guard !state.leadBusy else { return }
        state.leadBusy = true
        state.leadMessage = nil
        connectTask?.cancel()
        connectGeneration += 1
        let generation = connectGeneration
        connectTask = Task { [weak self] in
            guard let self else { return }
            await submitConnect(
                onSuccess: {
                    guard connectWorkStillCurrent(captured: generation, current: self.connectGeneration) else { return }
                    self.state.leadBusy = false
                    self.state.leadDone = true
                    self.state.leadMessage = nil
                },
                onError: { text in
                    guard connectWorkStillCurrent(captured: generation, current: self.connectGeneration) else { return }
                    self.state.leadBusy = false
                    self.state.leadMessage = text
                },
            ) { token in
                try await self.connect.submitLead(name: name, phone: phone, captchaToken: token)
            }
        }
    }

    /// Отправка «Проверки возможности подключения».
    func submitConnectionCheck(street: String, building: String, flat: String, name: String, phone: String) {
        guard !state.checkBusy else { return }
        state.checkBusy = true
        state.checkMessage = nil
        connectTask?.cancel()
        connectGeneration += 1
        let generation = connectGeneration
        connectTask = Task { [weak self] in
            guard let self else { return }
            await submitConnect(
                onSuccess: {
                    guard connectWorkStillCurrent(captured: generation, current: self.connectGeneration) else { return }
                    self.state.checkBusy = false
                    self.state.checkDone = true
                    self.state.checkMessage = nil
                },
                onError: { text in
                    guard connectWorkStillCurrent(captured: generation, current: self.connectGeneration) else { return }
                    self.state.checkBusy = false
                    self.state.checkMessage = text
                },
            ) { token in
                try await self.connect.submitConnectionCheck(
                    street: street,
                    building: building,
                    flat: flat,
                    name: name,
                    phone: phone,
                    captchaToken: token,
                )
            }
        }
    }

    private func submitConnect(
        onSuccess: @escaping () -> Void,
        onError: @escaping (String) -> Void,
        send: @escaping (String) async throws -> FormSubmitResult,
    ) async {
        do {
            guard let token = await captchaTokens.token() else {
                onError("Не удалось пройти проверку защиты. Попробуйте ещё раз.")
                return
            }
            let result = try await send(token)
            if result.success {
                onSuccess()
            } else {
                onError(result.message ?? "Не удалось отправить заявку. Попробуйте позже.")
            }
        } catch is CancellationError {
            // Отменённая отправка не показатель ошибки.
        } catch {
            onError(
                (error as? LocalizedError)?.errorDescription
                    ?? "Не удалось отправить заявку. Проверьте интернет и попробуйте ещё раз."
            )
        }
    }

    /// Выход с экранов подключения: состояние формы и загрузка сбрасываются.
    func closeConnectScreens() {
        connectTask?.cancel()
        connectGeneration += 1
        state.leadBusy = false
        state.leadDone = false
        state.leadMessage = nil
        state.checkStreets = []
        state.checkStreetsBusy = false
        state.checkStreetsMessage = nil
        state.checkAddressDb = nil
        state.checkBusy = false
        state.checkDone = false
        state.checkMessage = nil
    }

    func openMarketCatalog() {
        state.marketFromTariff = false
        subScreen = .marketAlbums
    }

    /// Вход в каталог с экрана смены тарифа («подбором тарифов»):
    /// «Назад» из подборок вернёт туда же, а не на вкладку.
    func openTariffCatalog() {
        state.marketFromTariff = true
        subScreen = .marketAlbums
    }

    /// Подборки каталога: загрузка при открытии экрана.
    func openMarketAlbums() {
        if state.marketAlbumsBusy || state.marketProductsBusy { return }
        state.marketAlbumsBusy = true
        state.marketAlbumsMessage = nil
        let generation = nextOp()
        launchOp { Task {
            do {
                let albums = try await market.albums()
                guard self.opStillCurrent(generation) else { return }
                state.marketAlbums = albums
                state.marketAlbumsBusy = false
                state.marketAlbumsMessage = emptyMarketCatalogMessage(isEmpty: albums.isEmpty)
            } catch is CancellationError {
                if sessionOpClearsBusyOnCancel(captured: generation, current: self.opEpoch) { state.marketAlbumsBusy = false }
                return
            } catch {
                guard self.opStillCurrent(generation) else { return }
                state.marketAlbumsBusy = false
                state.marketAlbumsMessage =
                    (error as? CabinetFailure)?.message ?? "Не удалось загрузить каталог"
            }
        } }
    }

    /// Товары выбранной подборки: загрузка при открытии экрана.
    func openMarketAlbum(_ album: MarketAlbum) {
        loadMarketProducts(albumID: album.id, albumTitle: album.title)
    }

    /// Повтор после ошибки на экране товаров: та же подборка.
    func retryMarketProducts() {
        guard let albumID = state.marketAlbumID else { return }
        loadMarketProducts(albumID: albumID, albumTitle: state.marketAlbumTitle)
    }

    private func loadMarketProducts(albumID: String, albumTitle: String?) {
        if state.marketAlbumsBusy || state.marketProductsBusy { return }
        state.marketAlbumID = albumID
        state.marketAlbumTitle = albumTitle
        state.marketProducts = []
        state.marketProductsBusy = true
        state.marketProductsMessage = nil
        state.marketProduct = nil
        subScreen = .marketProducts
        let generation = nextOp()
        launchOp { Task {
            do {
                let products = try await market.products(albumID: albumID)
                guard self.opStillCurrent(generation) else { return }
                state.marketProducts = products
                state.marketProductsBusy = false
                if products.isEmpty {
                    state.marketProductsMessage = emptyMarketProductsMessage(isEmpty: true)
                }
            } catch is CancellationError {
                if sessionOpClearsBusyOnCancel(captured: generation, current: self.opEpoch) { state.marketProductsBusy = false }
                return
            } catch {
                guard self.opStillCurrent(generation) else { return }
                state.marketProductsBusy = false
                state.marketProductsMessage =
                    (error as? CabinetFailure)?.message ?? "Не удалось загрузить тарифы"
            }
        } }
    }

    /// Детальный экран товара: данные уже в состоянии, сеть не нужна.
    func openMarketProduct(_ product: MarketProduct) {
        state.marketProduct = product
        subScreen = .marketProduct
    }

    /// Выход с экранов каталога: состояние сбрасываем целиком,
    /// следующий вход загрузит свежие данные из VK.
    func closeMarketCatalog() {
        // Экран закрываем всегда: busy-guard ниже защищает только данные,
        // иначе каталог оставался открытым в кабинете после входа.
        subScreen = nil
        if state.marketAlbumsBusy || state.marketProductsBusy { return }
        state.marketAlbums = []
        state.marketAlbumsBusy = false
        state.marketAlbumsMessage = nil
        state.marketAlbumID = nil
        state.marketAlbumTitle = nil
        state.marketProducts = []
        state.marketProductsBusy = false
        state.marketProductsMessage = nil
        state.marketProduct = nil
        state.marketFromTariff = false
    }

    /// Запуск переключения абонента. Возвращает false, если переключение
    /// не началось (занято, профиль не найден или уже активен) — карусель
    /// по этому признаку откатывается на фактическую страницу.
    @discardableResult
    func switchProfile(id: String, silent: Bool = false) -> Bool {
        if state.profileBusy { return false }
        // Шлюз оплаты ещё открыт: переключение после закрытия окна,
        // иначе итог и заявка уйдут другому абоненту.
        if !profileSwitchMayStartNow(paymentGatewayOpen: state.paymentGatewayUrl != nil) {
            deferredProfileSwitch = (id, silent)
            return false
        }
        if state.sessionBusy {
            if !silent { state.profileMessage = "Дождитесь завершения текущей операции" }
            return false
        }
        guard let stored = profiles.load() else {
            if !silent { state.profileMessage = "Не удалось прочитать сохранённые профили" }
            return false
        }
        if stored.damaged {
            applyProfileLoad(stored)
            if !silent { state.profileMessage = ProfileDamageMessage.blocked }
            return false
        }
        guard let target = stored.state.profiles.first(where: { $0.id == id }) else {
            return false
        }
        if target.id == stored.state.activeId, state.token != nil { return false }
        if silent, NotificationSwitchPolicy.cooldownActive(lastAttempt: silentSwitchAt[id], now: Date()) {
            return false
        }
        if silent { silentSwitchAt[id] = Date() }
        state.profileBusy = true
        state.profileMessage = nil
        Task {
            await startProfile(target, adding: false, silent: silent)
        }
        return true
    }

    /// Тихое переключение из уведомления: считает попытки на модели, а не в `.task`.
    @discardableResult
    func switchProfileForNotification(id: String) -> Bool {
        // Пока открыт шлюз, попытку deep-link не считаем: иначе лимит
        // кончится раньше, чем закроется окно оплаты.
        if !profileSwitchMayStartNow(paymentGatewayOpen: state.paymentGatewayUrl != nil)
            || !startProfileMayRun(paymentGatewayOpen: state.paymentGatewayUrl != nil) {
            deferredProfileSwitch = (id, true)
            return false
        }
        guard NotificationSwitchPolicy.canAttempt(attempts: notificationSwitchAttempts) else { return false }
        if NotificationSwitchPolicy.cooldownActive(lastAttempt: silentSwitchAt[id], now: Date()) {
            return false
        }
        let started = switchProfile(id: id, silent: true)
        if notificationSwitchCountsAttempt(switchStarted: started) {
            notificationSwitchAttempts += 1
        }
        return started
    }

    func notificationSwitchAttemptsExhausted() -> Bool {
        !NotificationSwitchPolicy.canAttempt(attempts: notificationSwitchAttempts)
    }

    func addProfile(login: String, password: String) {
        if state.profileBusy { return }
        if state.sessionBusy {
            state.profileMessage = "Дождитесь завершения текущей операции"
            return
        }
        let clean = login.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty || password.isEmpty {
            state.profileMessage = "Введите логин и пароль"
            return
        }
        state.profileBusy = true
        state.profileMessage = nil
        Task {
            let captured = self.generation
            guard profileMutationStillCurrent(captured: captured, current: self.generation) else { return }
            guard let stored = profiles.load() else {
                state.profileBusy = false
                state.profileMessage = "Не удалось прочитать сохранённые профили"
                return
            }
            if stored.damaged {
                applyProfileLoad(stored)
                state.profileBusy = false
                state.profileMessage = ProfileDamageMessage.blocked
                return
            }
            let existing = stored.state.profiles.first {
                ProfileRules.normalizeLogin($0.login) == ProfileRules.normalizeLogin(clean)
            }
            if existing == nil, stored.state.profiles.count >= ProfileRules.maxProfiles {
                state.profileBusy = false
                state.profileMessage = "Можно сохранить не больше \(ProfileRules.maxProfiles) профилей"
                return
            }
            if let existing, existing.id == stored.state.activeId, existing.password == password, state.token != nil {
                state.profileBusy = false
                state.profileMessage = "Этот профиль уже открыт"
                return
            }
            let temporary = Profile(
                id: existing?.id ?? ProfileRules.newId(),
                login: clean,
                password: password
            )
            let started = await startProfile(temporary, adding: true)
            guard profileMutationStillCurrent(captured: started, current: self.generation) else { return }
        }
    }

    func removeProfile(id: String) {
        if state.profileBusy { return }
        if state.sessionBusy {
            state.profileMessage = "Дождитесь завершения текущей операции"
            return
        }
        let previousActiveId = state.activeProfileId
        let removedLogin = profiles.state()?.profiles.first(where: { $0.id == id })?.login
        state.profileBusy = true
        state.profileMessage = nil
        Task {
            let captured = self.generation
            guard let next = profiles.remove(id: id) else {
                state.profileBusy = false
                state.profileMessage = "Не удалось удалить профиль"
                return
            }
            guard profileMutationStillCurrent(captured: captured, current: self.generation) else { return }
            // Состояние и уведомления абонента чистим под общим с фоновым
            // движком локом: иначе параллельный синк успел бы показать
            // уведомление удалённого абонента или записать его состояние заново.
            VidikonLocks.notifications.withLock {
                notifications.clearProfile(id)
                NotificationPoster.removeProfile(id)
            }
            state.savedProfiles = next.profiles
            if next.profiles.isEmpty {
                wipeAll(success: "Профиль удалён")
                return
            }
            let removedActive = (id == previousActiveId)
                || (state.token != nil && removedLogin.map { ProfileRules.normalizeLogin($0) == ProfileRules.normalizeLogin(state.sessionLogin ?? "") } == true)
            if !removedActive, state.token != nil, let active = next.active, active.id == previousActiveId {
                state.activeProfileId = previousActiveId
                state.profileBusy = false
                return
            }
            // Активного абонента уже нет в хранилище: не переключаем
            // activeProfileId и не оставляем его token/клиент до успешного входа.
            if profileRemovalClearsSessionBeforeSwitch(removedActive: removedActive) {
                client.clearSession()
                client = CabinetClient()
                bindSessionGate()
                state.token = nil
                state.sessionLogin = nil
                state.sessionPassword = nil
                state.activeProfileId = nil
            }
            if let active = next.active {
                let started = await startProfile(active, adding: false)
                guard profileMutationStillCurrent(captured: started, current: self.generation) else { return }
            } else {
                state.activeProfileId = next.activeId
                state.profileBusy = false
            }
        }
    }

    func dismissGreeting() {
        greetingActive = false
        greetingFromAutoLogin = false
    }

    func wipeAll(success: String? = nil) {
        if state.loading && state.wipePending { return }
        // Инвалидируем все in-flight задачи до начала очистки: иначе доработавшая
        // проверка поколения успеет записать профиль поверх wipe.
        bump()
        invalidateOps()
        deferredProfileSwitch = nil
        if wipeClearsStartupTask() {
            startupTask?.cancel()
            startupTask = nil
        }
        let outcome = WipeService(profiles: profiles).wipe()
        vkTask?.cancel()
        if wipeClearsNewsTask() { vkTask = nil }
        // Иначе доработавшая заявка на подключение запишет улицы и busy
        // уже в пустое состояние после wipe.
        if wipeClearsConnectTask() {
            connectTask?.cancel()
            connectTask = nil
            connectGeneration += 1
        }
        resultPollJob?.cancel()
        resultPollJob = nil
        paymentGatewayProfileId = nil
        paymentGatewayStartedAt = 0
        client.clearSession()
        client = CabinetClient()
        bindSessionGate()
        backup = nil
        if wipeClearsNotificationOpenPending() {
            pendingNotification = nil
            notificationOpenPending = false
            notificationLoginAttempted = false
            notificationLoginAttempts = 0
            notificationSwitchAttempts = 0
        }
        security = PinStore().settings()
        subScreen = nil
        greetingActive = false
        if wipeClearsGreetingFromAutoLogin() {
            greetingFromAutoLogin = false
        }
        state = CabinetUIState()
        state.profilesLoaded = true
        state.wipePending = outcome != .completed
        state.profilesDamaged = false
        state.profilesUnknownVersion = false
        state.profilesCanRollback = false
        state.profileRescueSaved = false
        state.successMessage = outcome == .completed ? success : nil
        state.message = wipeUserMessage(outcome)
    }

    func saveDamagedProfileCopy() {
        if profiles.saveRescueCopy() {
            state.profileRescueSaved = true
            state.profileMessage = nil
            state.successMessage = ProfileDamageMessage.copySaved
        } else {
            state.successMessage = nil
            state.profileMessage = ProfileDamageMessage.copyFailed
        }
    }

    func continueWithoutDamagedProfiles() {
        guard let loaded = profiles.acceptSurviving() else {
            state.profileMessage = ProfileDamageMessage.continueFailed
            return
        }
        applyProfileLoad(loaded)
        state.profileMessage = nil
        state.successMessage = ProfileDamageMessage.continued
        if !loaded.damaged, !loaded.state.profiles.isEmpty {
            engine.scheduleIfNeeded()
        }
    }

    /// Повторное чтение Keychain после временного сбоя: без записи и без сброса.
    func retryDamagedProfileLoad() {
        guard let loaded = profiles.load() else {
            applyProfileLoad(ProfileStore.unreadableLoad())
            state.profileMessage = ProfileDamageMessage.retryFailed
            return
        }
        applyProfileLoad(loaded)
        state.profileMessage = nil
        if loaded.damaged {
            state.successMessage = nil
            return
        }
        state.successMessage = ProfileDamageMessage.retryRecovered
        if !loaded.state.profiles.isEmpty {
            engine.scheduleIfNeeded()
        }
        if let active = loaded.state.active,
           state.token == nil,
           state.pendingToken == nil,
           !state.loading,
           !state.profileBusy {
            login(active.login, password: active.password, auto: true)
        }
    }

    func rollbackDamagedProfiles() {
        guard let loaded = profiles.rollbackToBackup() else {
            state.profileMessage = ProfileDamageMessage.rollbackFailed
            return
        }
        applyProfileLoad(loaded)
        state.profileMessage = nil
        if loaded.damaged {
            state.successMessage = nil
            state.profileMessage = ProfileDamageMessage.rollbackStillDamaged
            return
        }
        state.successMessage = ProfileDamageMessage.rolledBack
        if !loaded.state.profiles.isEmpty {
            engine.scheduleIfNeeded()
        }
        if let active = loaded.state.active,
           state.token == nil,
           state.pendingToken == nil,
           !state.loading,
           !state.profileBusy {
            login(active.login, password: active.password, auto: true)
        }
    }

    func rollbackDamagedProfilesToRescue() {
        guard let loaded = profiles.rollbackToRescue() else {
            state.profileMessage = ProfileDamageMessage.rescueFailed
            return
        }
        applyProfileLoad(loaded)
        state.profileMessage = nil
        if loaded.damaged {
            state.successMessage = nil
            state.profileMessage = ProfileDamageMessage.rollbackStillDamaged
            return
        }
        state.successMessage = ProfileDamageMessage.rescued
        if !loaded.state.profiles.isEmpty {
            engine.scheduleIfNeeded()
        }
        if let active = loaded.state.active,
           state.token == nil,
           state.pendingToken == nil,
           !state.loading,
           !state.profileBusy {
            login(active.login, password: active.password, auto: true)
        }
    }

    func saveNotificationPreferences(_ value: NotificationPreferences) {
        notifications.savePreferences(value)
        objectWillChange.send()
        if value.master {
            if !state.savedProfiles.isEmpty {
                engine.scheduleIfNeeded()
            }
        } else {
            // Выключили уведомления — снимаем и фоновые задачи, чтобы они
            // не будили приложение впустую.
            engine.cancel()
        }
    }

    /// Тап по уведомлению: вкладка и (если указан) абонент. Применение
    /// отложено до снятия замка, чтения профилей и подтверждения сессии.
    func enqueueNotificationOpen(
        tab raw: String?,
        profileId: String?,
        openTopUp: Bool = false,
        topUpAmount: String? = nil
    ) {
        notificationRequestId += 1
        notificationOpenPending = true
        notificationLoginAttempted = false
        notificationLoginAttempts = 0
        notificationSwitchAttempts = 0
        // Тап по уведомлению не должен наследовать прежнюю ошибку входа.
        state.message = nil
        let tab: HomeTab
        switch raw {
        case NotificationPoster.tabNews: tab = .news
        case NotificationPoster.tabPayments: tab = .payments
        default: tab = .balance
        }
        pendingNotification = NotificationOpenRequest(
            tab: tab,
            profileId: profileId,
            id: notificationRequestId,
            openTopUp: openTopUp,
            topUpAmount: topUpAmount
        )
    }

    /// Тихий автологин из уведомления. loseSession сбрасывает флаг попытки,
    /// поэтому временная потеря сессии не «съедает» deep-link.
    func loginForNotification() {
        guard notificationTabMayApply(paymentGatewayOpen: state.paymentGatewayUrl != nil) else { return }
        guard !state.profilesDamaged else { return }
        guard NotificationLoginPolicy.shouldStart(
            token: state.token,
            alreadyAttempted: notificationLoginAttempted,
            pendingToken: state.pendingToken,
            loading: state.loading,
            profileBusy: state.profileBusy,
            profilesLoaded: state.profilesLoaded,
            hasActiveProfile: state.activeProfile != nil,
            attempts: notificationLoginAttempts
        ) else { return }
        guard let active = state.activeProfile else { return }
        notificationLoginAttempted = true
        notificationLoginAttempts += 1
        login(active.login, password: active.password, auto: true, silent: true)
    }

    func applyNotificationTab(_ tab: HomeTab) {
        guard notificationTabMayApply(paymentGatewayOpen: state.paymentGatewayUrl != nil) else { return }
        subScreen = nil
        self.tab = tab
    }

    /// 1-е число: если кабинет уже открыт, проверяем блокировку по балансу
    /// по свежему дашборду, без отдельного фонового входа.
    private func considerMonthlyBalanceBlockNotice() {
        #if DEBUG
        if DemoMode.isEnabled { return }
        #endif
        guard let profileId = state.activeProfileId ?? (legacy.load() != nil ? legacyProfileId : nil) else { return }
        let balance = state.balance?.balance
        let accounts = state.accounts
        Task {
            await engine.considerBalanceBlockNotice(
                profileId: profileId,
                balance: balance,
                accounts: accounts,
                respectInterval: false
            )
        }
    }

    /// Запрос применён потребителем — сбрасываем, чтобы после выхода
    /// и повторного входа он не сработал снова.
    func consumeNotification() {
        pendingNotification = nil
        notificationOpenPending = false
        notificationLoginAttempted = false
        notificationLoginAttempts = 0
        notificationSwitchAttempts = 0
    }

    func refreshSecurity() {
        security = pin.settings()
    }

    func clearMessage() { state.message = nil }
    func clearSuccess() { state.successMessage = nil }
    func clearProfileMessage() { state.profileMessage = nil }

    func openExternal(_ url: String) {
        guard let parsed = URL(string: url), let scheme = parsed.scheme?.lowercased(),
              ["http", "https", "tel", "mailto"].contains(scheme)
        else { return }
        UIApplication.shared.open(parsed)
    }

    /// Данные вкладок относятся к абоненту: сбрасываем только после подтверждённого входа.
    private func clearSubscriberScopedState() {
        state.tariffAvailable = nil
        state.tariffAccounts = []
        state.tariffOptions = []
        state.tariffVgid = nil
        state.tariffListBusy = false
        state.tariffListMessage = nil
        state.selectedTariff = nil
        state.tariffChangeInfo = nil
        state.tariffChangeBusy = false
        state.tariffChangeMessage = nil
        state.tariffChangeMessageSuccess = false
        state.paymentForm = nil
        state.paymentSuggestedSum = nil
        state.paymentGatewayUrl = nil
        paymentGatewayProfileId = nil
        paymentGatewayStartedAt = 0
        state.paymentResult = nil
        state.paymentBusy = false
        state.paymentMessage = nil
        state.paymentMessageSuccess = false
        state.promisedInfo = nil
        state.voluntaryForm = nil
        state.voluntaryPreview = nil
        state.voluntaryBusy = false
        state.voluntaryMessage = nil
        state.voluntaryCompleted = false
        state.availableInternetPage = nil
        state.availableInternetBusy = false
        state.availableInternetMessage = nil
        state.availableInternetCompleted = false
        state.marketAlbums = []
        state.marketAlbumsBusy = false
        state.marketAlbumsMessage = nil
        state.marketAlbumID = nil
        state.marketAlbumTitle = nil
        state.marketProducts = []
        state.marketProductsBusy = false
        state.marketProductsMessage = nil
        state.marketProduct = nil
        state.marketFromTariff = false
        state.passwordChangeForm = nil
        state.passwordChangeMessage = nil
        state.passwordChangeBusy = false
        state.profile = nil
        state.payments = []
        state.promisedPayments = []
        state.invoiceMonthTotals = nil
        state.invoiceMonthTotalsBusy = false
        state.spendingForm = nil
        state.spendingResult = nil
        state.spendingApplied = false
        state.spendingBusy = false
        state.spendingMessage = nil
        subScreen = nil
    }

    @discardableResult
    private func startProfile(_ target: Profile, adding: Bool, silent: Bool = false) async -> Int {
        // Окно оплаты ещё открыто: вход другого абонента унёс бы заявку и итог.
        if !startProfileMayRun(paymentGatewayOpen: state.paymentGatewayUrl != nil) {
            state.profileBusy = false
            return generation
        }
        let previous = state.token == nil ? nil : SessionBackup(client: client, state: state)
        let next = CabinetClient()
        let generation = bump()
        invalidateOps()
        state.profileBusy = true
        state.message = nil
        state.profileMessage = nil
        state.successMessage = nil
        let result: LoginResult
        do {
            result = try await next.login(login: target.login, password: target.password)
        } catch is CancellationError {
            if self.generation == generation { state.profileBusy = false }
            return self.generation
        } catch {
            guard self.generation == generation else { return self.generation }
            state.profileBusy = false
            state.profileMessage = silent
                ? nil
                : ((error as? CabinetFailure)?.message ?? "Не удалось подключиться к кабинету")
            return self.generation
        }
        guard self.generation == generation else { return self.generation }
        switch result {
        case .success:
            // Пока ждали вход, могла стартовать операция со старым client:
            // её публикацию отсекаем новой эпохой до смены абонента.
            invalidateOps()
            var applied = false
            if adding {
                let saved = saveProfile(login: target.login, password: target.password, activate: true)
                if saved?.activeFor(target.login) == nil {
                    next.clearSession()
                    let limit = (saved?.profiles.count ?? 0) >= ProfileRules.maxProfiles
                    state.profileBusy = false
                    state.profileMessage = silent ? nil : (
                        limit
                            ? "Можно сохранить не больше \(ProfileRules.maxProfiles) профилей"
                            : "Не удалось сохранить профиль"
                    )
                    return self.generation
                }
                if profileSwitchClearsSubscriberData(loginSucceeded: true, persistSucceeded: true) {
                    clearSubscriberScopedState()
                }
                client.clearSession()
                client = next
                bindSessionGate()
                backup = nil
                applied = await applySuccess(
                    login: target.login,
                    password: target.password,
                    result: result,
                    saved: saved!,
                )
            } else {
                guard profileSwitchMaySetActive(loginConfirmed: true),
                      profileSwitchRequiresSetActive(profiles.setActive(id: target.id)) else {
                    next.clearSession()
                    state.profileBusy = false
                    state.profileMessage = silent ? nil : "Не удалось переключить профиль"
                    return self.generation
                }
                guard let saved = profiles.state(),
                      sessionProfileMatchesLogin(saved, login: target.login)
                else {
                    next.clearSession()
                    state.profileBusy = false
                    state.profileMessage = silent ? nil : "Не удалось прочитать сохранённые профили"
                    return self.generation
                }
                if profileSwitchClearsSubscriberData(loginSucceeded: true, persistSucceeded: true) {
                    clearSubscriberScopedState()
                }
                client.clearSession()
                client = next
                bindSessionGate()
                backup = nil
                applied = await applySuccess(
                    login: target.login,
                    password: target.password,
                    result: result,
                    saved: saved,
                )
            }
            guard applied, self.generation == generation else { return self.generation }
            state.profileBusy = false
            loadAll()
        case .passwordChangeRequired(let token, let form):
            // Вход ещё не подтверждён: пароль можно обновить, activeId оставляем прежним.
            let previousActiveId = previous?.state.activeProfileId ?? profiles.state()?.activeId
            _ = saveProfile(
                login: target.login,
                password: target.password,
                activate: profileSwitchMaySetActive(loginConfirmed: false)
            )
            restoreActiveProfileId(previousActiveId)
            if let previous {
                backup?.client.clearSession()
                backup = previous
            } else {
                client.clearSession()
                backup = nil
            }
            client = next
            bindSessionGate()
            state.profileBusy = false
            state.loading = false
            state.token = nil
            state.autoLoggingIn = false
            greetingActive = false
            state.pendingToken = token
            state.passwordChangeForm = form
            state.sessionLogin = target.login
            state.sessionPassword = target.password
            state.message = silent ? nil : form?.requirements
            if let saved = profiles.state() {
                state.savedProfiles = saved.profiles
            }
        case .failure(let message, _):
            next.clearSession()
            restoreActiveProfileId(previous?.state.activeProfileId ?? state.activeProfileId)
            state.profileBusy = false
            state.profileMessage = silent ? nil : message
        }
        return self.generation
    }

    /// Если смена абонента не подтвердилась, возвращаем прежний activeId в хранилище и UI.
    private func restoreActiveProfileId(_ previousActiveId: String?) {
        if let previousActiveId {
            _ = profiles.setActive(id: previousActiveId)
        }
        if let saved = profiles.state() {
            state.savedProfiles = saved.profiles
            state.activeProfileId = saved.activeId ?? previousActiveId
        } else {
            state.activeProfileId = previousActiveId
        }
    }

    @discardableResult
    private func applySuccess(login: String, password: String, result: LoginResult, saved: ProfileState) async -> Bool {
        guard case .success(let token, let balance, let accounts) = result else { return false }
        guard sessionProfileMatchesLogin(saved, login: login) else { return false }
        // Приветствие — только при переходе «нет сессии → сессия»;
        // выставляем синхронно с токеном (см. greetingActive).
        //
        // Фон приветствия зависит от источника входа: после автовхода под ним
        // сплэш, после ручного — экран логина. Сам autoLoggingIn при успехе
        // гасим (иначе deep-link ждёт его сброса до таймаута), поэтому
        // запоминаем значение отдельно.
        let hadNoSession = state.token == nil
        let greetingFromAuto = state.autoLoggingIn
        let generation = self.generation
        let client = self.client
        var greetingSaved = saved
        // При первом холодном входе снимок профиля ещё без ФИО: подгружаем имя
        // до показа приветствия, иначе приветствие нового пользователя без имени.
        if let active = saved.activeFor(login),
           shouldPrefetchGreetingFio(
               hadNoSession: hadNoSession,
               savedFio: active.fio,
               demo: DemoMode.isEnabled,
           ) {
            do {
                let info = try await client.profile()
                if let fio = info.fio,
                   !fio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   self.generation == generation {
                    _ = profiles.updateSnapshot(id: active.id, fio: fio)
                    greetingSaved = profiles.state() ?? saved
                }
            } catch is CancellationError {
                return false
            } catch {
                // Имя не загрузилось — не срываем вход, приветствие будет без имени.
            }
        }
        guard self.generation == generation else { return false }
        state.loading = false
        state.autoLoggingIn = false
        state.profileBusy = false
        state.token = token
        state.pendingToken = nil
        state.passwordChangeForm = nil
        state.sessionLogin = login
        state.sessionPassword = password
        state.balance = balance
        state.accounts = accounts
        state.savedProfiles = greetingSaved.profiles
        state.activeProfileId = greetingSaved.activeId
        state.message = nil
        considerMonthlyBalanceBlockNotice()
        // После выхода расписание было отменено — успешный вход возвращает его.
        engine.scheduleIfNeeded()
        // Цикл новостей тоже: после loseSession он был отменён, а экран
        // кабинета не пересоздаётся — без этого посты грузились бы
        // только после рестарта приложения.
        startNews()
        greetingActive = hadNoSession
        greetingFromAutoLogin = hadNoSession && greetingFromAuto
        return true
    }

    private func loseSession(_ message: String?) {
        // Пока deep-link из уведомления не применён, потеря сессии не должна
        // показывать ошибку: тихий автологин повторит вход из профиля.
        let silentNotification = notificationOpenPending
        if silentNotification { notificationLoginAttempted = false }
        vkTask?.cancel()
        // Отменённую задачу обнуляем: иначе startNews() решит, что цикл
        // уже работает, и после повторного входа новости не загрузятся
        // до рестарта приложения.
        vkTask = nil
        invalidateOps()
        deferredProfileSwitch = nil
        resultPollJob?.cancel()
        resultPollJob = nil
        paymentGatewayProfileId = nil
        paymentGatewayStartedAt = 0
        client.clearSession()
        client = CabinetClient()
        bindSessionGate()
        backup = nil
        greetingActive = false
        let saved = profiles.state()
        let previousProfiles = state.savedProfiles
        let previousActiveId = state.activeProfileId
        let profilesLoaded = true
        state = CabinetUIState()
        state.message = silentNotification ? nil : message
        // Сбой чтения не подменяем пустым списком: иначе экран входа решит,
        // что сохранённых абонентов нет.
        if let saved {
            state.savedProfiles = saved.profiles
            state.activeProfileId = saved.activeId
        } else {
            state.savedProfiles = previousProfiles
            state.activeProfileId = previousActiveId
        }
        state.profilesLoaded = profilesLoaded
        if let loaded = profiles.load() {
            state.profilesDamaged = loaded.damaged
            state.profilesUnknownVersion = loaded.unknownVersion
            state.profilesCanRollback = loaded.canRollback
        }
        subScreen = nil
        bump()
    }

    private func saveProfile(login: String, password: String, activate: Bool) -> ProfileState? {
        guard let current = profiles.state() else { return nil }
        let normalized = ProfileRules.normalizeLogin(login)
        let existing = current.profiles.first { ProfileRules.normalizeLogin($0.login) == normalized }
        let savedId: String?
        if let existing {
            savedId = profiles.update(id: existing.id) { current in
                var copy = current
                copy.password = password
                copy.login = login.trimmingCharacters(in: .whitespacesAndNewlines)
                return copy
            }?.id
        } else {
            switch profiles.add(login: login, password: password) {
            case .added(let profile):
                savedId = profile.id
            case .alreadyExists(let profile):
                savedId = profiles.update(id: profile.id) { current in
                    var copy = current
                    copy.password = password
                    return copy
                }?.id
            default:
                savedId = nil
            }
        }
        guard let savedId else {
            return activate ? ProfileState(profiles: current.profiles, activeId: nil) : current
        }
        if activate {
            _ = profiles.setActive(id: savedId)
        }
        return profiles.state()
    }

    private func updateSnapshot(dashboard: Dashboard, profile: ProfileInfo) {
        guard let login = state.sessionLogin,
              let saved = profiles.state(),
              sessionProfileMatchesLogin(saved, login: login),
              let id = saved.activeId
        else { return }
        let address = dashboard.accounts.compactMap { $0.address?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
            ?? profile.address
        _ = profiles.updateSnapshot(
            id: id,
            contract: login,
            address: address,
            phone: profile.phone,
            fio: profile.fio,
            balance: dashboard.balance.balance,
            currency: dashboard.balance.currency
        )
        guard let saved = profiles.state() else { return }
        state.savedProfiles = saved.profiles
        state.activeProfileId = saved.activeId
    }

    private func startNews() {
        if vkTask != nil { return }
        let generation = self.generation
        vkTask = Task {
            while !Task.isCancelled {
                do {
                    let posts = try await VkClient().latestPosts()
                    // Wipe или потеря сессии подняли поколение: после await
                    // устаревшая лента не должна вернуться в пустое состояние.
                    guard sessionOpStillCurrent(
                        captured: generation,
                        current: self.generation,
                        cancelled: Task.isCancelled
                    ) else { return }
                    if !posts.isEmpty {
                        state.vkPosts = posts
                        state.vkMessage = nil
                    } else if state.vkPosts.isEmpty {
                        state.vkMessage = nil
                    }
                } catch is CancellationError {
                    return
                } catch {
                    guard sessionOpStillCurrent(
                        captured: generation,
                        current: self.generation,
                        cancelled: Task.isCancelled
                    ) else { return }
                    // Соцсеть может временно отдать заглушку — прошлые посты оставляем.
                    // Пустую ленту без сообщения нельзя выдавать за «новостей нет».
                    state.vkMessage = newsFeedFailureMessage(
                        postsEmpty: state.vkPosts.isEmpty,
                        errorMessage: (error as? CabinetFailure)?.message
                    )
                }
                guard sessionOpStillCurrent(
                    captured: generation,
                    current: self.generation,
                    cancelled: Task.isCancelled
                ) else { return }
                state.vkLoaded = true
                try? await Task.sleep(nanoseconds: 15 * 60 * 1_000_000_000)
            }
        }
    }

    /// [retryOnExpiry] false для неидемпотентных POST: после тихого повторного
    /// входа действие не повторяем автоматически (первый запрос мог дойти до
    /// кабинета), а сообщаем, что сессия восстановлена и действие нужно повторить.
    private func read<T>(
        retryOnExpiry: Bool = true,
        _ block: (CabinetClient) async throws -> T
    ) async throws -> T {
        let active = client
        let generation = self.generation
        let startedAt = Date()
        do {
            return try await block(active)
        } catch is SessionExpiredError {
            // Повторный вход выполняется только с сохранённой парой. Сетевой
            // сбой доходит до UI как обычная ошибка — экран входа из-за плохой
            // связи не открываем. Отказ кабинета по паре закрывает сессию.
            // Пару захватываем до входа: perform не должен читать уже
            // сменившиеся login/password другого поколения.
            let login = state.sessionLogin
            let password = state.sessionPassword
            let credentials = reauthCredentialPair(capturedLogin: login, capturedPassword: password)
            // Живые клиент и поколение закрывают чужие полёты до повторного входа.
            await gate.bind(client: self.client, generation: self.generation)
            try await gate.reauthenticate(
                enteredAt: startedAt,
                client: active,
                generation: generation,
                login: credentials.login,
                password: credentials.password
            ) {
                guard self.generation == generation else {
                    throw CabinetFailure(message: "Сессия восстановлена. Повторите действие.")
                }
                let outcome = try await active.login(
                    login: credentials.login,
                    password: credentials.password
                )
                if case .passwordChangeRequired(let token, let form) = outcome,
                   reauthMayPublishPendingChange(capturedGeneration: generation, currentGeneration: self.generation) {
                    self.state.pendingToken = token
                    self.state.passwordChangeForm = form
                }
                return outcome
            }
            // Пока шёл повторный вход, сессию могли сменить или стереть:
            // повторять запрос в ней уже нельзя. Обычная ошибка (не
            // CancellationError), чтобы экран снял busy и показал сообщение.
            if self.generation != generation || self.client !== active || !retryOnExpiry {
                throw CabinetFailure(message: "Сессия восстановлена. Повторите действие.")
            }
            return try await block(active)
        }
    }

    @discardableResult
    private func bump() -> Int {
        generation += 1
        startupEpoch.set(generation)
        bindSessionGate()
        return generation
    }

    /// Смена поколения или клиента отменяет чужой повторный вход в SessionGate.
    private func bindSessionGate() {
        let current = client
        let currentGeneration = generation
        Task { await gate.bind(client: current, generation: currentGeneration) }
    }

    /// Эпоха сессии, а не номер операции: новая оплата/тариф не должна
    /// инвалидировать уже идущую соседнюю операцию и оставлять её busy.
    private func nextOp() -> Int {
        sessionOpEpochForNewWork(opEpoch)
    }

    /// Отмена оплаты/тарифа/зачисления: одной смены opEpoch мало — задача
    /// после await ещё может успеть записать баланс или вызвать loseSession.
    private func invalidateOps() {
        opEpoch = sessionOpEpochAfterInvalidate(opEpoch)
        creditPollGeneration += 1
        resultPollJob?.cancel()
        resultPollJob = nil
        quietCreditRunning = false
        for job in opJobs.values { job.cancel() }
        opJobs.removeAll()
    }

    private func opStillCurrent(_ captured: Int) -> Bool {
        sessionOpStillCurrent(captured: captured, current: opEpoch, cancelled: Task.isCancelled)
    }

    private func launchOp(_ make: () -> Task<Void, Never>) {
        let id = UUID()
        let task = make()
        opJobs[id] = task
        Task { @MainActor in
            await task.value
            self.opJobs[id] = nil
        }
    }

    private func applyProfileLoad(_ loaded: ProfileLoad) {
        state.savedProfiles = loaded.state.profiles
        state.activeProfileId = loaded.state.activeId
        state.profilesDamaged = loaded.damaged
        state.profilesUnknownVersion = loaded.unknownVersion
        state.profilesCanRollback = loaded.canRollback
        if !loaded.damaged { state.profileRescueSaved = false }
    }

    private struct Startup: Sendable {
        var profiles: ProfileLoad?
        var wipeRecovered: Bool
    }

    private nonisolated static func loadStartup(capturedGeneration: Int, epoch: StartupEpoch) -> Startup {
        // Поколение Keychain фиксируем на старте: свежий snapshot после wipe
        // снова совпал бы с текущим и записал бы уже стёртую легаси-пару.
        let capturedMutationEpoch = ProfileMutationEpoch.snapshot()
        func mayWrite() -> Bool {
            startupMayWriteKeychain(
                capturedGeneration: capturedGeneration,
                currentGeneration: epoch.get(),
                wipePending: WipeState.isPending()
            )
        }
        func migrateLegacyIfAllowed(store: ProfileStore, login: String, password: String) -> Profile? {
            guard mayWrite() else { return nil }
            return store.migrateLegacy(
                login: login,
                password: password,
                capturedGeneration: capturedMutationEpoch
            )
        }
        if WipeState.isPending() {
            // Пока читали старт, мог начаться новый wipe или смениться поколение:
            // повторно не пишем Keychain и не поднимаем старые профили.
            guard epoch.get() == capturedGeneration else {
                return Startup(profiles: ProfileStore().load() ?? ProfileStore.unreadableLoad(), wipeRecovered: false)
            }
            let done = WipeService().recoverIfNeeded()
            if !done { return Startup(profiles: nil, wipeRecovered: false) }
            let store = ProfileStore()
            if mayWrite() {
                _ = LegacyCredentialStore().load().map {
                    migrateLegacyIfAllowed(store: store, login: $0.0, password: $0.1)
                }
            }
            return Startup(profiles: store.load() ?? ProfileStore.unreadableLoad(), wipeRecovered: true)
        }
        let store = ProfileStore()
        if let loaded = store.load(), loaded.damaged {
            // Пока пользователь не решил, легаси не мигрируем поверх повреждения.
            return Startup(profiles: loaded, wipeRecovered: false)
        }
        if mayWrite(), let legacy = LegacyCredentialStore().load() {
            if let snapshot = store.state(), !snapshot.profiles.isEmpty {
                // Профили уже есть — легаси-пара больше не нужна.
                _ = LegacyCredentialStore().clear()
            } else if store.state() == nil {
                // Сбой чтения: легаси не стираем и не мигрируем поверх неизвестного blob.
            } else if migrateLegacyIfAllowed(
                store: store,
                login: legacy.0,
                password: legacy.1
            ) != nil {
                // Миграция реально сохранилась — легаси можно стереть.
                _ = LegacyCredentialStore().clear()
            }
            // Иначе хранилище профилей нечитаемо или запись не удалась:
            // единственную копию пароля не стираем — миграция повторится
            // на следующем холодном старте.
        }
        return Startup(profiles: store.load() ?? ProfileStore.unreadableLoad(), wipeRecovered: false)
    }
}

enum ProfileDamageMessage {
    static let banner = "Часть сохранённых абонентов повреждена"
    static let unknownVersion = "Сохранённые абоненты записаны в более новой версии приложения"
    static let blocked = "Сохранённые абоненты повреждены. Сначала сохраните копию, продолжите без повреждённых или сбросьте данные."
    static let copySaved = "Копия сохранена в защищённом хранилище"
    static let copyFailed = "Не удалось сохранить копию"
    static let continued = "Повреждённые записи отброшены. Можно продолжить работу."
    static let continueFailed = "Не удалось продолжить без повреждённых записей"
    static let rolledBack = "Восстановлена предыдущая копия сохранённых абонентов"
    static let rollbackFailed = "Не удалось откатиться к предыдущей копии"
    static let rollbackStillDamaged = "Предыдущая копия тоже повреждена"
    static let retryFailed = "Хранилище по-прежнему не читается. Попробуйте ещё раз."
    static let retryRecovered = "Сохранённые абоненты снова читаются"
    static let rescueFailed = "Не удалось восстановить сохранённую копию"
    static let rescued = "Восстановлена сохранённая копия повреждённых абонентов"
    static let continueWarning = "Повреждённые записи будут отброшены. Резервная копия не перезаписывается, пока вы явно не продолжите. Сначала сохраните копию, если она ещё нужна."
}

private extension ProfileState {
    func activeFor(_ login: String) -> Profile? {
        let normalized = ProfileRules.normalizeLogin(login)
        guard let profile = profiles.first(where: { ProfileRules.normalizeLogin($0.login) == normalized }) else {
            return nil
        }
        return profile.id == activeId ? profile : nil
    }
}

/** Интервал опроса зачисления, пока открыт экран результата оплаты. */
private let paymentPollIntervalMs: UInt64 = 10_000_000_000

/** Срок жизни заявки на оплату: дольше платить обычно не зачисляют. */
private let paymentPendingTtlMs: Int64 = 72 * 60 * 60 * 1000

/** Сколько опрашивать зачисление на открытом экране результата. */
private let creditPollMaxMs: Int64 = 30 * 60 * 1000
