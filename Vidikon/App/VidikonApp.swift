import SwiftUI
import UserNotifications

@main
struct VidikonApp: App {
    private let lock: AppLock
    private let engine: NotificationEngine
    private let model: VidikonModel
    private let router: NotificationRouter
    @Environment(\.scenePhase) private var scenePhase

    private var curtainVisible: Bool {
        privacyCurtainVisible(
            sceneActive: scenePhase == .active,
            pinEnabled: model.security.enabled,
            corrupted: model.security.corrupted
        )
    }

    private var rootAccessibilityHidden: Bool {
        rootHiddenFromAccessibility(sceneActive: scenePhase == .active)
    }

    init() {
        if WipeState.isPending() {
            _ = WipeService().recoverIfNeeded()
        }
        let settings = PinStore().settings()
        // При ошибке чтения Keychain не показываем кабинет без замка: считаем,
        // что защита может быть включена, и блокируем до уточнения.
        let pinEnabledAtStart = settings.enabled && settings.hasPin && !settings.corrupted
        lock = AppLock(pinEnabled: pinEnabledAtStart || settings.corrupted)
        engine = NotificationEngine()
        engine.registerBackgroundTasks()
        if !WipeState.isPending() {
            engine.scheduleIfNeeded()
        }
        model = VidikonModel()
        router = NotificationRouter(model: model)
        // Если чтение настроек не удалось при старте, но потом Keychain стал
        // доступен и защита включена — дозащищаем экран.
        if settings.corrupted {
            let refreshed = PinStore().settings()
            // Если и повторное чтение не удалось, остаёмся запертыми:
            // «не прочитали» не значит «защиты нет».
            if !refreshed.corrupted {
                lock.sync(pinEnabled: refreshed.enabled && refreshed.hasPin)
            }
        }
        // Делегат нужен до первого показа уведомлений: willPresent (баннер
        // в foreground) и didReceive (deep-link: вкладка + абонент).
        UNUserNotificationCenter.current().delegate = router
        NotificationPoster.registerPreviewCategories()
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                // Пока сцена неактивна, кабинет и замок под занавесом не должны
                // попадать в VoiceOver и принимать касания.
                VidikonRoot()
                    .accessibilityHidden(rootAccessibilityHidden)
                    .allowsHitTesting(!rootAccessibilityHidden)
                // Снимок в переключателе приложений не должен показывать кабинет:
                // на .inactive достаточно занавеса, замок по-прежнему на фоне.
                if curtainVisible {
                    VidikonPalette.canvas
                        .ignoresSafeArea()
                        .overlay {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 44))
                                .foregroundStyle(VidikonPalette.primary)
                        }
                        // Сам занавес остаётся доступным: VoiceOver видит его,
                        // а не спрятанный кабинет.
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Видикон")
                        .accessibilityAddTraits(.isModal)
                        .accessibilityViewIsModal(true)
                }
            }
            .preferredColorScheme(.light)
            .environmentObject(lock)
            .environmentObject(model)
                .task {
                    #if DEBUG
                    // Демо-режим скриншотов: системный диалог уведомлений не нужен.
                    if DemoMode.isEnabled { return }
                    #endif
                    // Разрешение на уведомления спрашиваем сразу при первой
                    // установке: пока статус notDetermined, диалог показывается
                    // ровно один раз, повторных просьб после отказа нет.
                    if await NotificationPoster.needsPermissionPrompt() {
                        _ = await NotificationPoster.requestPermissionFromUser()
                    }
                }
                .onChange(of: scenePhase) { phase in
                    if phase == .background {
                        // Уход в фон запирает сразу (если защита включена):
                        // PIN защищает не только холодный старт.
                        if model.security.enabled || model.security.corrupted {
                            lock.lock()
                        }
                        return
                    }
                    // Возвращение приложения на передний план: заявка на
                    // оплату могла дождаться зачисления, пока процесс был
                    // закрыт, — тихо проверяем и обновляем баланс.
                    if phase == .active {
                        model.onAppResumed()
                    }
                }
        }
    }
}
