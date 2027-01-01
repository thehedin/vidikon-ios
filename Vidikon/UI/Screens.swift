import LocalAuthentication
import ObjectiveC
import SwiftUI
import UIKit
import WebKit

enum VidikonPalette {
    // Фирменная схема: синий Видикон #00A0E0, светло-серый фон и белые
    // карточки — как в финальной Android-версии (см. ui/Theme.kt).
    static let canvas = Color(red: 0.949, green: 0.949, blue: 0.949)      // #F2F2F2
    static let ink = Color(red: 0.122, green: 0.106, blue: 0.125)         // #1F1B20
    static let primary = Color(red: 0.0, green: 0.627, blue: 0.878)      // #00A0E0
    static let onPrimaryContainer = Color(red: 0.0, green: 0.204, blue: 0.294)   // #00344B
    static let secondaryContainer = Color(red: 0.827, green: 0.933, blue: 0.976) // #D3EEF9
    static let onSecondaryContainer = Color(red: 0.0, green: 0.204, blue: 0.294) // #00344B
    static let onSurfaceVariant = Color(red: 0.263, green: 0.278, blue: 0.306)   // #43474E
    static let outline = Color(red: 0.851, green: 0.867, blue: 0.882)            // #D9DDE1
    static let error = Color(red: 0.702, green: 0.149, blue: 0.118)       // #B3261E
    static let onErrorContainer = Color(red: 0.702, green: 0.149, blue: 0.118)   // #B3261E
    static let errorFill = Color(red: 0.992, green: 0.925, blue: 0.918)  // #FDECEA
    static let successFill = Color(red: 0.902, green: 0.965, blue: 0.918)        // #E6F6EA
    static let card = Color.white                                         // белые карточки на сером фоне
    // Шапки стартовых экранов: вертикальный градиент из трёх синих.
    static let headerBlue = Color(red: 0.0, green: 0.561, blue: 0.788)    // #008FC9
    static let headerBlueLight = Color(red: 0.169, green: 0.69, blue: 0.91)      // #2BB0E8
    static let buttonDisabled = Color(red: 0.749, green: 0.902, blue: 0.969)     // #BFE6F7
}

/// Фон под экраном приветствия после входа.
enum GreetingBackdrop: Equatable {
    case login
    case splash
    case home
}

/// Пока круг раскрывается, под приветствием остаётся логин или сплэш.
/// На уходе приветствие становится прозрачным: тогда под ним должен быть
/// кабинет, иначе около секунды виден экран входа с номером договора.
func greetingBackdrop(fromAutoLogin: Bool, exiting: Bool) -> GreetingBackdrop {
    if exiting { return .home }
    return fromAutoLogin ? .splash : .login
}

struct VidikonRoot: View {
    @EnvironmentObject private var model: VidikonModel
    @EnvironmentObject private var lock: AppLock
    @Environment(\.scenePhase) private var scenePhase
    // Приветствие живёт в модели (greetingActive): флаг ставится синхронно
    // с токеном, поэтому ни кабинет, ни стартовый экран не мелькают.

    /// Повтор deep-link, когда сессия освободилась: иначе неудачное
    /// переключение оставляло бы запрос без новой попытки.
    private var notificationTaskID: String {
        let request = model.pendingNotification
        return [
            String(request?.id ?? 0),
            model.state.activeProfileId ?? "",
            model.state.sessionBusy ? "1" : "0",
            model.state.token ?? "",
            lock.isLocked ? "1" : "0",
            model.state.autoLoggingIn ? "1" : "0",
            model.state.pendingToken ?? "",
            model.state.profilesLoaded ? "1" : "0",
            model.state.paymentGatewayUrl != nil ? "1" : "0",
        ].joined(separator: "|")
    }

    /// Текущая готовность deep-link: таймаут ожидания её не подменяет.
    private var notificationDeepLinkReadyNow: Bool {
        notificationDeepLinkIsReady(
            locked: lock.isLocked,
            pendingToken: model.state.pendingToken,
            profilesLoaded: model.state.profilesLoaded,
            sessionBusy: model.state.sessionBusy,
            autoLoggingIn: model.state.autoLoggingIn,
            paymentGatewayOpen: model.state.paymentGatewayUrl != nil
        )
    }

    /// Замок, повреждённая защита, окна оплаты и неактивная сцена закрывают
    /// кабинет: нижний слой нельзя оставлять в VoiceOver и в hit testing.
    private var paymentGatewayOpen: Bool {
        model.state.paymentGatewayUrl != nil
    }

    private var paymentResultVisible: Bool {
        model.state.paymentResult != nil
    }

    private var baseUIAccessibilityHidden: Bool {
        baseUIHiddenFromAccessibility(
            locked: lock.isLocked,
            corrupted: model.security.corrupted,
            paymentGatewayOpen: paymentGatewayOpen,
            paymentResultVisible: paymentResultVisible,
            sceneActive: scenePhase == .active
        )
    }

    private var paymentGatewayAccessibilityHidden: Bool {
        paymentOverlayHiddenFromAccessibility(
            locked: lock.isLocked,
            corrupted: model.security.corrupted,
            sceneActive: scenePhase == .active,
            coveredByLaterOverlay: paymentResultVisible
        )
    }

    private var paymentResultAccessibilityHidden: Bool {
        paymentOverlayHiddenFromAccessibility(
            locked: lock.isLocked,
            corrupted: model.security.corrupted,
            sceneActive: scenePhase == .active,
            coveredByLaterOverlay: false
        )
    }

    var body: some View {
        ZStack {
            // Кабинет и стартовые экраны — под замком и окнами оплаты.
            // LockScreen, шлюз и итог оплаты остаются доступными, пока они сверху.
            ZStack {
                VidikonPalette.canvas.ignoresSafeArea()
                if !model.state.profilesLoaded {
                    SplashView()
                } else if model.state.pendingToken != nil {
                    // Требование смены пароля важнее уже открытой сессии: оно может
                    // прийти при фоновом повторном входе, когда token ещё не сброшен.
                    ForcePasswordView()
                } else if model.state.token == nil && model.state.autoLoggingIn {
                    // Автовход по сохранённому профилю: стартовый флоу не мелькаем —
                    // брендовый сплэш, пока сессия восстанавливается.
                    SplashView()
                } else if model.state.profilesDamaged {
                    // Повреждение нельзя показывать как обычный пустой список:
                    // сначала явное решение пользователя.
                    ProfileDamageView()
                } else if model.state.token == nil {
                    StartFlowView()
                // Приветствие не стартует под PIN: иначе анимация досрочно
                // вызовет dismissGreeting, и после разблокировки имя не покажется.
                } else if model.greetingActive && !lock.isLocked && !model.security.corrupted {
                    GreetingHostView()
                } else {
                    HomeView()
                }
            }
            .accessibilityHidden(baseUIAccessibilityHidden)
            .allowsHitTesting(!baseUIAccessibilityHidden)
            // Нативное окно оплаты — поверх кабинета: шлюз внутри приложения,
            // ввод карты остаётся на HTTPS-странице шлюза. Закрытие окна
            // возвращает на вкладку «Баланс» и показывает итог — но только
            // если пользователь дошёл дальше страницы ввода карты.
            if let gatewayUrl = model.state.paymentGatewayUrl {
                PaymentGatewayScreen(
                    url: gatewayUrl,
                    onClose: { progressed in
                        model.paymentWindowClosed(progressed: progressed)
                        model.applyNotificationTab(.balance)
                    }
                )
                .accessibilityHidden(paymentGatewayAccessibilityHidden)
                .allowsHitTesting(!paymentGatewayAccessibilityHidden)
                .accessibilityAddTraits(.isModal)
                .accessibilityViewIsModal(true)
            }
            // Итог оплаты: крупный статус и свежий баланс при зачислении.
            if let result = model.state.paymentResult {
                PaymentResultScreen(result: result) {
                    model.dismissPaymentResult()
                }
                .accessibilityHidden(paymentResultAccessibilityHidden)
                .allowsHitTesting(!paymentResultAccessibilityHidden)
                .accessibilityAddTraits(.isModal)
                .accessibilityViewIsModal(true)
            }
            if model.security.corrupted {
                CorruptedProtectionView()
                    .accessibilityAddTraits(.isModal)
                    .accessibilityViewIsModal(true)
            } else if lock.isLocked {
                LockScreen()
                    .accessibilityAddTraits(.isModal)
                    .accessibilityViewIsModal(true)
            }
            if privacyCurtainVisible(
                sceneActive: scenePhase == .active,
                pinEnabled: model.security.enabled,
                corrupted: model.security.corrupted
            ) {
                VidikonPalette.canvas
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(VidikonPalette.ink)
        .tint(VidikonPalette.primary)
        .environment(\.calendar, moscowCabinetCalendar())
        .environment(\.timeZone, moscowTimeZone())
        .onAppear {
            model.initialize()
            JavaScriptAlertGate.shared.setAllowed(
                !lock.isLocked && !model.security.corrupted && scenePhase == .active
            )
        }
        .onChange(of: scenePhase) { phase in
            JavaScriptAlertGate.shared.setAllowed(
                !lock.isLocked && !model.security.corrupted && phase == .active
            )
            if pinLockShouldEngageOnSceneChange(
                sceneActive: phase == .active,
                pinEnabled: model.security.enabled,
                corrupted: model.security.corrupted
            ) {
                lock.lock()
            }
        }
        .onChange(of: lock.isLocked) { locked in
            JavaScriptAlertGate.shared.setAllowed(
                !locked && !model.security.corrupted && scenePhase == .active
            )
        }
        .onChange(of: model.security.enabled) { enabled in
            JavaScriptAlertGate.shared.setAllowed(
                !lock.isLocked && !model.security.corrupted && scenePhase == .active
            )
            if !enabled && !model.security.corrupted {
                lock.unlock()
            } else if pinLockShouldEngageOnSceneChange(
                sceneActive: scenePhase == .active,
                pinEnabled: enabled,
                corrupted: model.security.corrupted
            ) {
                lock.lock()
            }
        }
        .onChange(of: model.security.corrupted) { corrupted in
            JavaScriptAlertGate.shared.setAllowed(
                !lock.isLocked && !corrupted && scenePhase == .active
            )
            // Повторное чтение после сбоя: защиты нет — снимаем замок, иначе
            // останется LockScreen без валидного PIN.
            if !corrupted && !model.security.enabled { lock.unlock() }
        }
        .task(id: notificationTaskID) {
            while !Task.isCancelled {
            guard let request = model.pendingNotification else { return }
            // Ждём завершения блокировки и любой операции над сессией:
            // пока профиль/загрузка в процессе, переключать абонента и
            // применять вкладку нельзя — можно попасть в чужую сессию.
            let deadline = Date().addingTimeInterval(60)
            while !Task.isCancelled, Date() < deadline {
                if notificationDeepLinkReadyNow { break }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            guard !Task.isCancelled else { return }
            // После 60 с deep-link готов только при свободной сессии.
            // Таймаут запрос не съедает: ожидание начинается снова.
            guard !lock.isLocked,
                  model.state.pendingToken == nil,
                  model.state.profilesLoaded,
                  !model.state.sessionBusy,
                  !model.state.autoLoggingIn
            else {
                try? await Task.sleep(nanoseconds: 200_000_000)
                continue
            }
            guard notificationDeepLinkMayApply(
                ready: notificationDeepLinkReadyNow,
                locked: lock.isLocked,
                paymentGatewayOpen: model.state.paymentGatewayUrl != nil
            ) else {
                try? await Task.sleep(nanoseconds: 200_000_000)
                continue
            }
            // При тихом холодном старте сессии ещё может не быть:
            // поднимаем её без показа экрана входа и ошибок.
            if model.state.token == nil {
                model.loginForNotification()
                let loginDeadline = Date().addingTimeInterval(60)
                while !Task.isCancelled, Date() < loginDeadline {
                    if lock.isLocked { break }
                    if model.state.token != nil { break }
                    // Требуется смена пароля — без inplace-входа вкладку не применить.
                    if model.state.pendingToken != nil {
                        try? await Task.sleep(nanoseconds: 200_000_000)
                        continue
                    }
                    let settled = !model.state.loading && !model.state.autoLoggingIn
                    if settled { break }
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
            }
            guard !Task.isCancelled else { return }
            guard !lock.isLocked,
                  model.state.pendingToken == nil,
                  model.state.profilesLoaded,
                  !model.state.sessionBusy,
                  !model.state.autoLoggingIn
            else {
                try? await Task.sleep(nanoseconds: 200_000_000)
                continue
            }
            guard notificationDeepLinkMayApply(
                ready: notificationDeepLinkReadyNow,
                locked: lock.isLocked,
                paymentGatewayOpen: model.state.paymentGatewayUrl != nil
            ) else {
                try? await Task.sleep(nanoseconds: 200_000_000)
                continue
            }
            if let profileId = request.profileId,
               model.state.savedProfiles.contains(where: { $0.id == profileId }),
               model.state.activeProfileId != profileId {
                // Переключение может оказаться занятым (например, идёт загрузка
                // после автологина): повторяем до реального старта сессии.
                // Счётчик живёт в модели: смена profileBusy перезапускает task.
                let switchDeadline = Date().addingTimeInterval(15)
                while !Task.isCancelled, Date() < switchDeadline {
                    if lock.isLocked { break }
                    if model.state.activeProfileId == profileId { break }
                    if model.state.pendingToken != nil { break }
                    if model.notificationSwitchAttemptsExhausted() { break }
                    if model.state.profileBusy {
                        // Переключение уже идёт: дождёмся его конца.
                        try? await Task.sleep(nanoseconds: 200_000_000)
                        continue
                    }
                    // Отказ (занято, пауза, sessionBusy) лимит из трёх попыток не тратит.
                    let started = model.switchProfileForNotification(id: profileId)
                    if !started, model.state.sessionBusy || model.state.profileBusy {
                        try? await Task.sleep(nanoseconds: 200_000_000)
                        continue
                    }
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
            }
            guard !Task.isCancelled else { return }
            guard notificationDeepLinkMayApply(
                ready: notificationDeepLinkReadyNow,
                locked: lock.isLocked,
                paymentGatewayOpen: model.state.paymentGatewayUrl != nil
            ) else {
                try? await Task.sleep(nanoseconds: 200_000_000)
                continue
            }
            if let profileId = request.profileId,
               model.state.savedProfiles.contains(where: { $0.id == profileId }),
               model.state.activeProfileId != profileId {
                // Переключиться не удалось или лимит попыток исчерпан:
                // вкладку чужому абоненту не открываем и запрос не съедаем.
                try? await Task.sleep(nanoseconds: 200_000_000)
                continue
            }
            guard notificationTabMayApply(paymentGatewayOpen: model.state.paymentGatewayUrl != nil) else {
                try? await Task.sleep(nanoseconds: 200_000_000)
                continue
            }
            model.applyNotificationTab(request.tab)
            if request.openTopUp {
                model.showPayment(suggested: request.topUpAmount)
            }
            model.consumeNotification()
            return
            }
        }
        .onChange(of: model.state.wipeRecovered) { recovered in
            if recovered { model.refreshSecurity() }
        }
    }
}

struct LockScreen: View {
    @EnvironmentObject private var model: VidikonModel
    @EnvironmentObject private var lock: AppLock
    @Environment(\.scenePhase) private var scenePhase
    @State private var pin = ""
    @State private var message: String?
    @State private var busy = false
    @State private var confirmWipe = false
    @State private var prompted = false
    @State private var biometricReady = false

    /// Запрос биометрии запускается один раз за активный показ замка:
    /// в фоне его показывать нельзя, а при возврате в передний план
    /// identity меняется и `task(id:)` перезапускает запрос.
    private var biometricTaskID: String {
        [
            model.security.enabled ? "1" : "0",
            model.security.biometricEnabled ? "1" : "0",
            model.security.corrupted ? "1" : "0",
            scenePhase == .active ? "active" : "background",
        ].joined(separator: "|")
    }

    var body: some View {
        // При крупном шрифте кнопки и подписи не помещаются — экран прокручивается,
        // как остальные (см. LockContent в Android-версии).
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: "lock.fill").font(.system(size: 44)).foregroundStyle(VidikonPalette.primary)
                Text("Видикон").font(.title2)
                Text("Введите PIN-код для входа")
                PinDots(filled: pin.count)
                Text(message ?? " ").font(.footnote).foregroundStyle(VidikonPalette.error)
                if busy { ProgressView() } else { Spacer().frame(height: 24) }
                ForEach([["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]], id: \.self) { row in
                    HStack(spacing: 16) {
                        ForEach(row, id: \.self) { digit in
                            PinKey(title: digit, enabled: !busy) { append(digit) }
                        }
                    }
                }
                HStack(spacing: 16) {
                    Color.clear.frame(width: 72, height: 72)
                    PinKey(title: "0", enabled: !busy) { append("0") }
                    Button("Удалить") { if !pin.isEmpty { pin.removeLast() } }
                        .frame(width: 72, height: 72)
                        .disabled(busy || pin.isEmpty)
                }
                if biometricReady {
                    Button("вход по Face ID") { Task { await tryBiometric() } }.disabled(busy)
                }
                Button("Забыли PIN-код?") { confirmWipe = true }.disabled(busy)
            }
            .padding(32)
            .frame(maxWidth: .infinity)
        }
        .background(VidikonPalette.canvas)
        .confirmationDialog("Забыли PIN-код?", isPresented: $confirmWipe, titleVisibility: .visible) {
            Button("Удалить всё", role: .destructive) { model.wipeAll() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Все сохранённые абоненты, пароли и настройки уведомлений будут удалены.")
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active {
                confirmWipe = false
                // Уход в фон отменяет незавершённый запрос и разрешает
                // повторить его при возврате (см. biometricTaskID).
                prompted = false
            }
        }
        .task(id: biometricTaskID) {
            // Замок виден и до загрузки настроек безопасности: ждём их в
            // task(id:) — он перезапускается, когда настройки доезжают.
            // Проверяем биометрию в рантайме, как Android (canAuthenticate):
            // настройка могла остаться включённой, а сканер — исчезнуть
            // (биометрия снята в настройках устройства, сбой службы).
            // Биометрию не запрашиваем, пока сцена не в переднем плане:
            // при уходе в фон замок ставится сразу, запрос покажет при возврате.
            guard scenePhase == .active else { return }
            guard model.security.enabled || model.security.corrupted else { return }
            let context = LAContext()
            biometricReady = model.security.biometricEnabled
                && context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
            // Биометрия — вход по умолчанию: запрос показываем сразу при
            // появлении замка, один раз за активный показ экрана.
            guard biometricReady, !prompted else { return }
            prompted = true
            await tryBiometric()
        }
    }

    private func append(_ digit: String) {
        guard pin.count < 4, !busy else { return }
        message = nil
        pin.append(digit)
        if pin.count == 4 { submit(pin) }
    }

    private func submit(_ candidate: String) {
        busy = true
        Task {
            // PBKDF2 на 120 000 итераций не должен подвешивать UI.
            let ok = await Task.detached { PinStore().verify(pin: candidate) }.value
            let wait = await Task.detached { PinStore().lockoutRemaining() }.value
            busy = false
            pin = ""
            if ok {
                // Проверка PIN могла завершиться после ухода сцены в фон:
                // читаем живую фазу, а не копию View в замыкании.
                guard UIApplication.shared.applicationState == .active else { return }
                lock.unlock()
            } else if wait > 0 {
                // Честно объясняем паузу: иначе верный PIN выглядит «неверным».
                message = "Слишком много попыток. Повторите через \(Int(wait.rounded(.up))) с"
            } else {
                message = "Неверный PIN-код"
            }
        }
    }

    private func tryBiometric() async {
        // Face ID мог завершиться после ухода сцены в фон: читаем живую фазу,
        // а не устаревшую копию scenePhase.
        if await BiometricAuth.evaluate(), UIApplication.shared.applicationState == .active {
            lock.unlock()
        }
    }
}

struct CorruptedProtectionView: View {
    @EnvironmentObject private var model: VidikonModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirm = false

    var body: some View {
        // При крупном шрифте текст не помещается — экран прокручивается.
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: "lock.fill").font(.system(size: 44)).foregroundStyle(VidikonPalette.error)
                Text("Не удалось прочитать защиту PIN-кодом").font(.title3).multilineTextAlignment(.center)
                Text("Данные на устройстве недоступны без сброса. Сохранённые абоненты и пароли будут удалены.")
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    // Временный сбой Keychain не должен принуждать к удалению:
                    // повторное чтение может вернуть защиту.
                    Button("Повторить") { model.refreshSecurity() }
                        .buttonStyle(.bordered)
                    Button("Сбросить данные") { confirm = true }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(32)
            .frame(maxWidth: .infinity)
        }
        .background(VidikonPalette.canvas)
        .confirmationDialog("Сбросить данные?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Удалить всё", role: .destructive) { model.wipeAll() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Все сохранённые абоненты, пароли и настройки уведомлений будут удалены.")
        }
        .onChange(of: scenePhase) { phase in if phase != .active { confirm = false } }
    }
}

struct PinDots: View {
    var filled: Int
    var body: some View {
        HStack(spacing: 16) {
            ForEach(0..<4, id: \.self) { index in
                Circle().fill(index < filled ? VidikonPalette.primary : VidikonPalette.card).frame(width: 16, height: 16)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Введено \(filled) из 4 цифр PIN-кода")
    }
}

struct PinKey: View {
    var title: String
    var enabled: Bool
    var action: () -> Void
    var body: some View {
        Button(title, action: action)
            .font(.title2)
            .frame(width: 72, height: 72)
            .background(Circle().fill(VidikonPalette.card))
            .disabled(!enabled)
    }
}

/// Повреждённые сохранённые абоненты: запись закрыта, пока пользователь не решит.
struct ProfileDamageView: View {
    @EnvironmentObject private var model: VidikonModel
    @State private var confirmReset = false
    @State private var confirmContinue = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(VidikonPalette.error)
                Text(model.state.profilesUnknownVersion
                     ? ProfileDamageMessage.unknownVersion
                     : ProfileDamageMessage.banner)
                    .font(.title3)
                    .multilineTextAlignment(.center)
                Text("Запись новых данных закрыта, чтобы не закрепить потерю. Сохраните копию для восстановления, продолжите с уцелевшими абонентами или сбросьте данные.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(VidikonPalette.onSurfaceVariant)
                if !model.state.savedProfiles.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Уцелевшие абоненты").font(.headline)
                        ForEach(model.state.savedProfiles, id: \.id) { profile in
                            Text(profile.contract?.nilIfBlank ?? profile.login)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 10).fill(VidikonPalette.card))
                        }
                    }
                }
                if let success = model.state.successMessage { MessageCard(text: success, error: false) }
                if let message = model.state.profileMessage { MessageCard(text: message, error: true) }
                Button("Повторить чтение") { model.retryDamagedProfileLoad() }
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)
                Button("Сохранить копию") { model.saveDamagedProfileCopy() }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                if model.state.profilesCanRollback {
                    Button("Откатиться к копии") { model.rollbackDamagedProfiles() }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                    Button("Восстановить сохранённую копию") { model.rollbackDamagedProfilesToRescue() }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                }
                Button("Продолжить без повреждённых") { confirmContinue = true }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                Button("Сбросить", role: .destructive) { confirmReset = true }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
            }
            .padding(32)
            .frame(maxWidth: .infinity)
        }
        .background(VidikonPalette.canvas)
        .confirmationDialog("Продолжить без повреждённых?", isPresented: $confirmContinue, titleVisibility: .visible) {
            Button("Продолжить", role: .destructive) { model.continueWithoutDamagedProfiles() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text(ProfileDamageMessage.continueWarning)
        }
        .confirmationDialog("Сбросить данные?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Удалить всё", role: .destructive) { model.wipeAll() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Все сохранённые абоненты, пароли и настройки уведомлений будут удалены.")
        }
        .dismissWhenLocked {
            confirmContinue = false
            confirmReset = false
        }
    }
}

/// Приветствие после входа. Пока круг раскрывается, снизу логин или сплэш.
/// Когда сцена уходит вверх, под ней уже кабинет — экран входа не мелькает.
private struct GreetingHostView: View {
    @EnvironmentObject private var model: VidikonModel
    @State private var exiting = false

    var body: some View {
        ZStack {
            switch greetingBackdrop(fromAutoLogin: model.greetingFromAutoLogin, exiting: exiting) {
            case .home:
                HomeView()
            case .splash:
                SplashView()
            case .login:
                LoginView()
            }
            GreetingView(
                name: greetingName(model.state.activeProfile?.fio),
                onExitStarted: { exiting = true },
                onFinished: { model.dismissGreeting() },
            )
        }
    }
}

struct LoginView: View {
    @EnvironmentObject private var model: VidikonModel
    var onBack: (() -> Void)? = nil
    @State private var login = ""
    @State private var password = ""

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                // Синий брендированный хедер: логотип и заголовок «Вход».
                ZStack {
                    LinearGradient(
                        colors: [
                            VidikonPalette.headerBlue,
                            VidikonPalette.headerBlue,
                            VidikonPalette.headerBlueLight,
                        ],
                        startPoint: .top,
                        endPoint: .bottom,
                    )
                    VStack(spacing: 14) {
                        Image("StartLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 160)
                        Text("Вход")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(.white)
                    }
                    .padding(.top, 26)
                    .padding(.bottom, 42)
                }
                .clipShape(BottomRoundedRect(radius: 24))
                .overlay(alignment: .topLeading) {
                    if let onBack {
                        Button(action: onBack) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 44, height: 44)
                                .background(Circle().fill(Color.white.opacity(0.22)))
                        }
                        .padding(.top, 8)
                        .padding(.leading, 12)
                    }
                }
                // Карточка формы наплывает на скруглённый низ хедера.
                let loginEnabled = !model.state.loading && !model.state.wipePending
                    && !login.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty
                VStack(spacing: 16) {
                    StartField(label: "Логин", text: $login)
                        .textInputAutocapitalization(.never)
                    StartField(label: "Пароль", text: $password, isPassword: true)
                    // Пока не завершён прерванный выход, вход закрыт: новый
                    // профиль был бы стёрт при следующем старте.
                    Button {
                        model.login(login, password: password)
                    } label: {
                        Group {
                            if model.state.loading {
                                LogoLoader()
                                    .frame(width: 30, height: 30)
                            } else {
                                Text("Войти")
                                    .font(.system(size: 17, weight: .semibold))
                            }
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                    }
                    .buttonStyle(PressScaleButtonStyle())
                    .background(
                        Capsule().fill(
                            loginEnabled || model.state.loading
                                ? VidikonPalette.primary
                                : VidikonPalette.buttonDisabled,
                        ),
                    )
                    .disabled(!loginEnabled)
                    Link("Забыли пароль?", destination: URL(string: "tel:+74912709709")!)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(VidikonPalette.primary)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 22)
                .background(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Color.white)
                        .shadow(color: .black.opacity(0.1), radius: 12, y: 6),
                )
                .padding(.horizontal, 16)
                .padding(.top, 20)
                .padding(.bottom, 8)
                .offset(y: -20)

                VStack(spacing: 12) {
                    if let success = model.state.successMessage { MessageCard(text: success, error: false) }
                    if let message = model.state.message { MessageCard(text: message, error: true) }
                    if model.state.profilesDamaged {
                        MessageCard(text: ProfileDamageMessage.banner, error: true)
                    }
                    if !model.state.savedProfiles.isEmpty {
                        Text("Сохранённые абоненты").font(.headline)
                        ForEach(model.state.savedProfiles, id: \.id) { profile in
                            Button {
                                login = profile.login
                                password = profile.password
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(profile.contract?.nilIfBlank ?? profile.login).font(.headline)
                                        Text(profile.address?.nilIfBlank ?? profile.login).font(.caption)
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing) {
                                        if profile.id == model.state.activeProfileId {
                                            Text("Активный").font(.caption).foregroundStyle(VidikonPalette.primary)
                                        }
                                        Text("Выбрать").foregroundStyle(VidikonPalette.primary)
                                    }
                                }
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 10).fill(VidikonPalette.canvas))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Spacer(minLength: 24)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
        .onAppear {
            if login.isEmpty, let active = model.state.activeProfile { login = active.login }
        }
    }
}

struct ForcePasswordView: View {
    @EnvironmentObject private var model: VidikonModel
    @State private var newPassword = ""
    @State private var confirm = ""
    @State private var localError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Смена пароля").font(.title2)
                if let requirements = model.state.passwordChangeForm?.requirements {
                    Text(requirements).font(.footnote)
                }
                SecureField("Новый пароль", text: $newPassword).textFieldStyle(.roundedBorder)
                SecureField("Подтверждение пароля", text: $confirm).textFieldStyle(.roundedBorder)
                Button {
                    localError = nil
                    if newPassword.count < 6 { localError = "Пароль не должен быть меньше 6 символов" }
                    else if newPassword != confirm { localError = "Пароли не совпадают" }
                    else { model.changeForcedPassword(newPassword: newPassword, confirm: confirm) }
                } label: {
                    Text("Сменить пароль").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.state.loading || newPassword.isEmpty || confirm.isEmpty)
                Button("Не менять пароль") { model.skipPasswordChange() }
                    .disabled(model.state.loading)
                if let error = localError ?? model.state.message {
                    Text(error).foregroundStyle(VidikonPalette.error)
                }
            }
            .padding(16)
        }
    }
}

/// Компактная «чип»-кнопка для подэкранов внутри вкладки («Назад» в поддержке):
/// у подписи появляется ощутимая зона нажатия и фон, как у настоящей кнопки.
struct ChipButtonStyle: ButtonStyle {
    var foreground: Color = VidikonPalette.ink

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                Capsule()
                    .fill(VidikonPalette.card)
                    .opacity(configuration.isPressed ? 0.6 : 1)
            )
            .foregroundStyle(foreground)
            .contentShape(Capsule())
    }
}

/// Кнопки синей шапки кабинета: белый текст того же размера, что у чипа.
/// «Выйти» полужирный — белый на #008FC9 для мелкого текста ниже 4.5:1.
struct CabinetHeaderButtonStyle: ButtonStyle {
    var emphasized: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(emphasized ? .semibold : .medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .foregroundStyle(Color.white)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}

/// Локальный стиль статус-бара: глобальный UIStatusBarStyle в Info.plist
/// не трогаем. Пока открыт кабинет, корневой контроллер отдаёт стиль шапки;
/// после ухода из кабинета снова системное значение.
struct CabinetStatusBarStyle: UIViewControllerRepresentable {
    var style: UIStatusBarStyle

    func makeUIViewController(context: Context) -> CabinetStatusBarController {
        CabinetStatusBarController(style: style)
    }

    func updateUIViewController(_ controller: CabinetStatusBarController, context: Context) {
        controller.style = style
    }
}

final class CabinetStatusBarController: UIViewController {
    var style: UIStatusBarStyle {
        didSet { refresh() }
    }

    init(style: UIStatusBarStyle) {
        self.style = style
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        self.style = .default
        super.init(coder: coder)
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { style }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        refresh()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // Кабинет закрыли: статус-бар стартовых экранов снова системный.
        CabinetStatusBarHook.active = nil
        if let root = view.window?.rootViewController {
            CabinetStatusBarHook.uninstall(from: root)
            root.setNeedsStatusBarAppearanceUpdate()
        }
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        refresh()
    }

    fileprivate func refresh() {
        CabinetStatusBarHook.active = self
        if let root = view.window?.rootViewController {
            CabinetStatusBarHook.install(on: root)
            root.setNeedsStatusBarAppearanceUpdate()
        }
        setNeedsStatusBarAppearanceUpdate()
        parent?.setNeedsStatusBarAppearanceUpdate()
    }
}

/// UIHostingController перекрывает preferredStatusBarStyle и не спрашивает
/// вложенный representable. На время кабинета ставим локальный подкласс
/// корневого контроллера; обмен IMP и Info.plist не используем.
enum CabinetStatusBarHook {
    static weak var active: CabinetStatusBarController?
    private static var originalClasses: [ObjectIdentifier: AnyClass] = [:]

    static func install(on root: UIViewController) {
        let current: AnyClass = type(of: root)
        if NSStringFromClass(current).hasPrefix("VidikonStatusBar_") {
            root.setNeedsStatusBarAppearanceUpdate()
            return
        }
        originalClasses[ObjectIdentifier(root)] = current
        object_setClass(root, subclass(of: current))
        root.setNeedsStatusBarAppearanceUpdate()
    }

    static func uninstall(from root: UIViewController) {
        let id = ObjectIdentifier(root)
        guard let original = originalClasses.removeValue(forKey: id) else { return }
        object_setClass(root, original)
        root.setNeedsStatusBarAppearanceUpdate()
    }

    static func usesImplementationSwap() -> Bool { false }

    private static func subclass(of original: AnyClass) -> AnyClass {
        let name = "VidikonStatusBar_" + NSStringFromClass(original)
        if let existing = NSClassFromString(name) { return existing }
        guard let pair = objc_allocateClassPair(original, name, 0) else { return original }
        let selector = #selector(getter: UIViewController.preferredStatusBarStyle)
        let block: @convention(block) (UIViewController) -> Int = { controller in
            if let active = CabinetStatusBarHook.active, active.view.window != nil {
                return active.style.rawValue
            }
            guard let method = class_getInstanceMethod(original, selector) else {
                return UIStatusBarStyle.default.rawValue
            }
            typealias Getter = @convention(c) (AnyObject, Selector) -> Int
            let getter = unsafeBitCast(method_getImplementation(method), to: Getter.self)
            return getter(controller, selector)
        }
        let imp = imp_implementationWithBlock(block)
        var types: UnsafePointer<CChar>?
        if let method = class_getInstanceMethod(original, selector) {
            types = method_getTypeEncoding(method)
        }
        class_addMethod(pair, selector, imp, types)
        objc_registerClassPair(pair)
        return pair
    }
}

struct MessageCard: View {
    var text: String
    var error: Bool
    var body: some View {
        Text(text)
            .foregroundStyle(error ? VidikonPalette.onErrorContainer : VidikonPalette.onPrimaryContainer)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(error ? VidikonPalette.errorFill : VidikonPalette.successFill)
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// SwiftUI не объявляет UIKit `accessibilityViewIsModal`: ставим флаг на
/// ближайший UIView оверлея, чтобы VoiceOver не уходил на соседний слой.
extension View {
    func accessibilityViewIsModal(_ modal: Bool) -> some View {
        background(AccessibilityViewIsModalBridge(isModal: modal))
    }

    /// Системные листы и диалоги живут в отдельных окнах и не закрываются
    /// privacy-заставкой вместе с кабинетом: сбрасываем их presentation-флаги,
    /// когда встаёт замок или сцена уходит в фон.
    func dismissWhenLocked(_ reset: @escaping () -> Void) -> some View {
        modifier(DismissWhenLocked(reset: reset))
    }
}

private struct DismissWhenLocked: ViewModifier {
    @EnvironmentObject private var lock: AppLock
    @Environment(\.scenePhase) private var scenePhase
    let reset: () -> Void

    private var shouldDismiss: Bool {
        lock.isLocked || scenePhase != .active
    }

    func body(content: Content) -> some View {
        content
            .onAppear { if shouldDismiss { reset() } }
            .onChange(of: lock.isLocked) { locked in if locked { reset() } }
            .onChange(of: scenePhase) { phase in if phase != .active { reset() } }
    }
}

/// Один раз завершает JS-обработчик WKWebView: повторный вызов недопустим.
final class JavaScriptAlertCompletion {
    private var handler: (() -> Void)?
    private var cleanup: (() -> Void)?
    init(_ handler: @escaping () -> Void) { self.handler = handler }

    func setCleanup(_ action: @escaping () -> Void) { cleanup = action }

    /// Завершает обработчик выбранным исходом кнопки; при закрытии диалога
    /// замком вызывается `fire()` и отменяет запрос.
    func resolve(_ chosen: @escaping () -> Void) {
        guard handler != nil else { return }
        handler = chosen
        fire()
    }

    func fire() {
        let pending = handler
        let done = cleanup
        handler = nil
        cleanup = nil
        pending?()
        done?()
    }
}

private struct WeakAlertController {
    weak var controller: UIAlertController?
}

/// WKWebView показывает alert/confirm/prompt через UIAlertController в
/// отдельном окне — поверх SwiftUI-замка и privacy-заставки. Единый шлюз
/// запрещает показ при замке/неактивной сцене и закрывает уже открытый
/// диалог, завершая JS-обработчик отменой.
final class JavaScriptAlertGate {
    static let shared = JavaScriptAlertGate()

    private var allowed = true
    private var completions: [UUID: JavaScriptAlertCompletion] = [:]
    private var presented: [WeakAlertController] = []

    func setAllowed(_ allowed: Bool) {
        guard self.allowed != allowed else { return }
        self.allowed = allowed
        guard !allowed else { return }
        let pending = Array(completions.values)
        completions.removeAll()
        let visible = presented.compactMap { $0.controller }
        presented.removeAll()
        for alert in visible {
            alert.presentingViewController?.dismiss(animated: false, completion: nil)
        }
        for completion in pending { completion.fire() }
    }

    func present(
        _ alert: UIAlertController,
        completion: JavaScriptAlertCompletion,
        from view: WKWebView,
        nestedUnderAlert: Bool
    ) {
        guard allowed else {
            completion.fire()
            return
        }
        var host: UIViewController?
        if nestedUnderAlert {
            host = view.findViewController()
                ?? UIApplication.shared.connectedScenes
                    .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }
                    .first
            while let shown = host?.presentedViewController, shown is UIAlertController {
                host = shown
            }
        } else {
            host = view.window?.rootViewController
            while let shown = host?.presentedViewController { host = shown }
        }
        guard let host else {
            completion.fire()
            return
        }
        let id = UUID()
        completions[id] = completion
        completion.setCleanup { [weak self] in self?.completions.removeValue(forKey: id) }
        presented.append(WeakAlertController(controller: alert))
        host.present(alert, animated: true) { [weak self] in
            // Замок мог встать между проверкой и показом — закрываем сразу
            // и один раз завершаем JS-обработчик отменой.
            if self?.allowed == false {
                alert.presentingViewController?.dismiss(animated: false, completion: nil)
                completion.fire()
            }
        }
    }
}

private extension UIView {
    func findViewController() -> UIViewController? {
        var responder: UIResponder? = self
        while let current = responder {
            if let viewController = current as? UIViewController { return viewController }
            responder = current.next
        }
        return nil
    }
}

private struct AccessibilityViewIsModalBridge: UIViewRepresentable {
    var isModal: Bool

    func makeUIView(context: Context) -> AccessibilityModalAnchorView {
        let view = AccessibilityModalAnchorView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.isModal = isModal
        return view
    }

    func updateUIView(_ uiView: AccessibilityModalAnchorView, context: Context) {
        uiView.isModal = isModal
        uiView.applyModalFlag()
    }

    static func dismantleUIView(_ uiView: AccessibilityModalAnchorView, coordinator: ()) {
        uiView.isModal = false
        uiView.applyModalFlag()
    }
}

private final class AccessibilityModalAnchorView: UIView {
    var isModal = false

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        applyModalFlag()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        applyModalFlag()
    }

    func applyModalFlag() {
        accessibilityViewIsModal = isModal
        superview?.accessibilityViewIsModal = isModal
    }
}

/// Замена UnevenRoundedRectangle для iOS 16 (скруглены только нижние углы).
struct BottomRoundedRect: Shape {
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let bezier = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: [.bottomLeft, .bottomRight],
            cornerRadii: CGSize(width: radius, height: radius)
        )
        return Path(bezier.cgPath)
    }
}
