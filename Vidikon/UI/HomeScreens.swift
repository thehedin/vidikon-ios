import SwiftUI
import UIKit
import WebKit

/// Картинка новости из защищённого загрузчика (см. RemoteImageCache):
/// при смене поста прежняя картинка не показывается.
struct RemoteImageView: View {
    let urlString: String
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: 280)
        .accessibilityLabel("Изображение новости")
        .task(id: urlString) {
            image = nil
            let loaded = await RemoteImageCache.load(urlString)
            // Смена поста отменяет задачу: старый ответ не должен
            // перезаписать картинку нового.
            if !Task.isCancelled { image = loaded }
        }
    }
}

struct HomeView: View {
    @EnvironmentObject private var model: VidikonModel
    @EnvironmentObject private var lock: AppLock
    @StateObject private var supportHost = SupportWebViewHost()
    @State private var panelOpen = false
    @State private var confirmLogout = false
    @State private var pendingRemoval: Profile?
    @State private var loadedSubscreen: HomeSubScreen?

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                cabinetHeader
                ZStack {
                    VStack(alignment: .leading, spacing: 12) {
                        if let sub = model.subScreen {
                            // Заголовок подэкрана остаётся под шапкой: длинные
                            // названия («Добавить новый договор») в строку с
                            // «Назад» и «Выйти» не помещаются.
                            Text(subScreenTitle(sub))
                                .font(.title3)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity)
                            // Формы опущены ниже заголовка: тап по «Назад» и первому
                            // полю формы не конкурируют.
                            subContent(sub)
                                .padding(.top, 8)
                                .transition(.asymmetric(
                                    insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity),
                                ))
                        } else {
                            messages
                            if model.tab == .balance, model.state.savedProfiles.count < 2 { identity }
                            // На «Балансе» заголовок остаётся в контенте: в шапке там
                            // «+», список договоров и «Выйти». На остальных вкладках
                            // название уже стоит в синей шапке — дубль не нужен.
                            if model.tab == .balance {
                                Text(model.tab.title).font(.title2).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            tabContent
                                .id(model.tab)
                                .transition(.opacity.combined(with: .move(edge: .trailing)))
                            // Панель вкладок прижата к низу экрана (как bottomBar
                            // в Android-версии), иначе на коротких вкладках весь
                            // контент всплывает в вертикальный центр.
                            Spacer(minLength: 12)
                            tabBar
                        }
                    }
                    .padding(.top, 12)
                    .animation(.easeInOut(duration: 0.25), value: model.subScreen)
                    .animation(.easeInOut(duration: 0.22), value: model.tab)
                    // Панель договоров — на верхнем уровне ZStack: если держать её
                    // оверлеем у шапки, контент вкладки рисуется поверх панели и
                    // «роняет» её под основной экран. Задник ловит тапы вне списка
                    // и закрывает панель.
                    if panelOpen, model.subScreen == nil {
                        Rectangle()
                            .fill(Color.black.opacity(0.12))
                            .contentShape(Rectangle())
                            .ignoresSafeArea()
                            .onTapGesture { panelOpen = false }
                            .accessibilityLabel("Закрыть список абонентов")
                    }
                    if panelOpen, model.subScreen == nil {
                        profilePanel
                            // Выезжает сразу под шапкой, не закрывая «+», стрелку и «Выйти».
                            .padding(.top, 8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .padding(.horizontal, 8)
                    }
                }
                .padding(.horizontal, 16)
            }
            // Оверлей загрузки поглощает касания: во время смены профиля тапы
            // не должны доходить до кнопок — иначе оплата или подэкран
            // открылись бы ещё не сменившемуся абоненту.
            if model.state.loading || model.state.profileBusy {
                ZStack {
                    VidikonPalette.canvas.opacity(0.85)
                    ProgressView()
                }
                .contentShape(Rectangle())
            }
        }
        .background {
            // Светлый статус-бар только на синей шапке кабинета. Замок и итог
            // оплаты закрывают кабинет светлым фоном — там оставляем тёмные иконки.
            CabinetStatusBarStyle(
                style: cabinetWantsLightStatusBar ? .lightContent : .default
            )
        }
        .dismissWhenLocked {
            confirmLogout = false
            pendingRemoval = nil
            panelOpen = false
        }
        .confirmationDialog("Выйти из всех профилей?", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("Выйти", role: .destructive) {
                panelOpen = false
                model.wipeAll()
            }
            Button("Отмена", role: .cancel) {}
        }
        .confirmationDialog("Удалить абонента?", isPresented: removalPresented, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                if let profile = pendingRemoval {
                    if profile.id == model.state.activeProfileId { panelOpen = false }
                    model.removeProfile(id: profile.id)
                }
                pendingRemoval = nil
            }
            Button("Отмена", role: .cancel) { pendingRemoval = nil }
        } message: {
            if let profile = pendingRemoval {
                Text([profile.contract?.nilIfBlank ?? profile.login, profile.address?.nilIfBlank].compactMap { $0 }.joined(separator: "\n"))
            }
        }
        .onAppear {
            // После входа loadAll уже запущен: повторный вызов из onAppear
            // дублировал бы все запросы кабинета. Догружаем только пустой экран.
            if !model.state.loading, model.state.payments.isEmpty && model.state.accounts.isEmpty {
                model.loadAll()
            }
        }
        .task {
            #if DEBUG
            // Демо-режим скриншотов: системный диалог не нужен.
            if DemoMode.isEnabled { return }
            #endif
            // Уведомления включены по умолчанию (как в Android-версии на
            // Android 12 и ниже): если системное разрешение ещё не спрашивали,
            // просим его при первом входе в кабинет.
            if model.notificationPreferences.master, await NotificationPoster.needsPermissionPrompt() {
                _ = await NotificationPoster.requestPermissionFromUser()
            }
        }
        .onDisappear {
            // Выход из кабинета: черновик формы поддержки, история и cookies
            // стираем (см. destroy) — не оставляем их на устройстве.
            supportHost.destroy()
        }
        .onChange(of: model.tab) { _ in
            // Смена вкладки (в т.ч. из deep-link) закрывает подэкран:
            // сбрасываем флаг автозагрузки, иначе повторное открытие
            // подэкрана застряло бы на «Загружаем…».
            loadedSubscreen = nil
            panelOpen = false
        }
        .onChange(of: model.state.activeProfileId) { _ in
            panelOpen = false
        }
        .onChange(of: model.subScreen) { screen in
            panelOpen = false
            guard let screen else {
                // Подэкран закрыли не через closeSub (выход, смена абонента,
                // wipe): следующее открытие должно загрузить данные заново,
                // иначе показали бы форму прошлого абонента.
                loadedSubscreen = nil
                return
            }
            guard loadedSubscreen != screen else { return }
            switch screen {
            case .pay where model.state.paymentForm == nil && !model.state.paymentBusy:
                loadedSubscreen = screen
                model.openPayment(suggested: model.state.paymentSuggestedSum)
            case .promised where model.state.promisedInfo == nil && !model.state.paymentBusy:
                loadedSubscreen = screen
                model.openPromised()
            case .spending where model.state.spendingForm == nil && !model.state.spendingBusy:
                loadedSubscreen = screen
                model.openSpending()
            case .history:
                loadedSubscreen = screen
                model.loadInvoiceMonthTotals()
            case .password where model.state.passwordChangeForm == nil && !model.state.passwordChangeBusy:
                loadedSubscreen = screen
                model.openPasswordChange()
            case .tariffList where !model.state.tariffListBusy:
                loadedSubscreen = screen
                model.openTariffList()
            case .voluntary where model.state.voluntaryForm == nil && !model.state.voluntaryBusy:
                loadedSubscreen = screen
                model.openVoluntary()
            case .availableInternet where model.state.availableInternetPage == nil && !model.state.availableInternetBusy:
                loadedSubscreen = screen
                model.openAvailableInternet()
            case .marketAlbums where model.state.marketAlbums.isEmpty && model.state.marketAlbumsMessage == nil:
                loadedSubscreen = screen
                model.openMarketAlbums()
            default:
                // Загрузки остальных подэкранов запускаются действиями
                // пользователя (кнопки, тапы), здесь их не повторяем.
                loadedSubscreen = screen
            }
        }
        .task(id: model.state.successMessage) {
            // Привязка к id отменяет прошлую задачу: старое сообщение не
            // очистит новое раньше времени.
            guard model.state.successMessage != nil else { return }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { model.clearSuccess() }
        }
    }

    private var removalPresented: Binding<Bool> {
        Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } })
    }

    /// Синяя шапка на всю ширину, включая зону статус-бара. Высота ряда
    /// одна и та же на вкладках и подэкранах, чтобы контент не прыгал.
    private var cabinetHeader: some View {
        HStack(spacing: 8) {
            if model.subScreen != nil {
                Button { closeSub() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left")
                            .font(.subheadline.weight(.semibold))
                        Text("Назад")
                    }
                }
                .buttonStyle(CabinetHeaderButtonStyle())
                .accessibilityLabel("Назад")
                Spacer()
                logoutButton
            } else {
                if model.tab == .balance {
                    Button {
                        panelOpen = false
                        model.clearProfileMessage()
                        model.subScreen = .addProfile
                    } label: {
                        Image(systemName: "plus")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(Color.white.opacity(0.22)))
                    }
                    .buttonStyle(.plain)
                    .disabled(model.state.sessionBusy || model.state.savedProfiles.count >= ProfileRules.maxProfiles)
                    .opacity(model.state.sessionBusy || model.state.savedProfiles.count >= ProfileRules.maxProfiles ? 0.45 : 1)
                    .accessibilityLabel(model.state.savedProfiles.count >= ProfileRules.maxProfiles ? "Достигнут лимит договоров" : "Добавить договор")
                    Spacer()
                    if model.state.savedProfiles.count >= 2 {
                        Button { panelOpen.toggle() } label: {
                            Image(systemName: "chevron.down")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.white)
                                .rotationEffect(.degrees(panelOpen ? 180 : 0))
                                .frame(width: 40, height: 40)
                                .background(Circle().fill(Color.white.opacity(0.22)))
                        }
                        .buttonStyle(.plain)
                        .disabled(model.state.sessionBusy)
                        .opacity(model.state.sessionBusy ? 0.45 : 1)
                        .accessibilityLabel(panelOpen ? "Скрыть список абонентов" : "Список абонентов")
                    }
                    Spacer()
                } else {
                    // Платежи, услуги, новости, PIN и помощь: название вкладки
                    // слева белым, без «Назад». Длинное «Тарифы и услуги»
                    // сжимается и не выталкивает «Выйти» за край.
                    Text(model.tab.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 8)
                }
                logoutButton
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .background(VidikonPalette.headerBlue.ignoresSafeArea(edges: .top))
    }

    private var logoutButton: some View {
        Button { confirmLogout = true } label: { Text("Выйти") }
            .buttonStyle(CabinetHeaderButtonStyle(emphasized: true))
            .disabled(model.state.sessionBusy)
            .opacity(model.state.sessionBusy ? 0.45 : 1)
    }

    /// Замок и экран итога оплаты рисуют светлый фон поверх кабинета.
    private var cabinetWantsLightStatusBar: Bool {
        !lock.isLocked && model.state.paymentResult == nil && !model.security.corrupted
    }

    private var profilePanel: some View {
        VStack(spacing: 0) {
            Capsule().fill(Color.gray.opacity(0.4)).frame(width: 36, height: 4).padding(.vertical, 8)
                .gesture(DragGesture().onEnded { if $0.translation.height < -40 { panelOpen = false } })
            ForEach(model.state.savedProfiles, id: \.id) { profile in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(profile.contract?.nilIfBlank ?? profile.login).font(.headline).lineLimit(1)
                        if let phone = profile.phone?.nilIfBlank { Text(phone).font(.caption).lineLimit(1) }
                        Text(profile.address?.nilIfBlank ?? "Адрес подключения не загружен").font(.caption).lineLimit(2)
                        Text(profileBalance(profile)).font(.body)
                    }
                    Spacer()
                    VStack {
                        if profile.id == model.state.activeProfileId {
                            // Отметка активного абонента: галочка + подпись
                            // (как в панели Android-версии).
                            HStack(spacing: 4) {
                                Image(systemName: "checkmark")
                                    .font(.caption2)
                                    .foregroundStyle(VidikonPalette.primary)
                                Text("Активный").font(.caption).foregroundStyle(VidikonPalette.primary)
                            }
                        }
                        Button("Удалить") { pendingRemoval = profile }.disabled(model.state.sessionBusy)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    panelOpen = false
                    model.switchProfile(id: profile.id)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
        }
        .padding(8)
        .background(VidikonPalette.card)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(radius: 6)
    }

    private var messages: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let success = model.state.successMessage {
                Text(success).foregroundStyle(VidikonPalette.primary)
            }
            if let profileMessage = model.state.profileMessage { MessageCard(text: profileMessage, error: true) }
            if let error = model.state.message {
                HStack {
                    Text(error).foregroundStyle(VidikonPalette.onErrorContainer)
                    Spacer()
                    Button("Скрыть") { model.clearMessage() }
                }
                .padding(12)
                .background(VidikonPalette.errorFill)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var identity: some View {
        let profile = model.state.activeProfile
        let address = model.state.accounts.compactMap { $0.address?.nilIfBlank }.first
        return VStack(alignment: .leading, spacing: 8) {
            if let fio = model.state.profile?.fio?.nilIfBlank ?? profile?.fio?.nilIfBlank { Text(fio).lineLimit(1) }
            if let contract = profile?.contract?.nilIfBlank ?? model.state.sessionLogin?.nilIfBlank {
                Text("Договор: \(contract)").font(.caption).lineLimit(1)
            }
            if let phone = model.state.profile?.phone?.nilIfBlank ?? profile?.phone?.nilIfBlank {
                Text(phone).font(.caption).lineLimit(1)
            }
            if let address = address ?? model.state.profile?.address?.nilIfBlank ?? profile?.address?.nilIfBlank {
                Text(address).font(.caption).lineLimit(2)
            }
            if address == nil, let detail = model.state.profile?.addressDetail?.nilIfBlank {
                Text(detail).font(.caption).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var tabContent: some View {
        switch model.tab {
        case .balance:
            if model.state.savedProfiles.count >= 2 {
                BalanceCarousel()
            } else {
                BalancePage(
                    fio: nil, contract: nil, phone: nil, address: nil,
                    balance: model.state.balance,
                    accounts: model.state.accounts,
                    snapshot: false,
                    updatedAt: 0,
                    onAvailableInternet: { model.subScreen = .availableInternet }
                ) { model.showPayment(suggested: $0) }
            }
        case .payments:
            // «Оплатить» всегда подставляет месячную абонплату по договору;
            // сумма в форме остаётся редактируемой.
            let rent = model.state.accounts.compactMap { parseMoney($0.rent) }.filter { $0 > 0 }.reduce(0, +)
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    model.showPayment(suggested: rent > 0 ? amountInput(rent) : nil)
                } label: {
                    Text("Оплатить").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                Button { model.subScreen = .promised } label: {
                    Text("Обещанный платеж").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                Button { model.subScreen = .spending } label: {
                    Text("Расход средств").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                Button { model.subScreen = .history } label: {
                    Text("История платежей").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
            }
        case .services:
            ServicesView()
        case .news:
            NewsView()
        case .pin:
            PinSettingsView()
        case .support:
            SupportView(host: supportHost)
        }
    }

    private var tabBar: some View {
        // Нижняя навигация как в Android-версии: иконка + подпись,
        // у выбранной вкладки капсула-подложка за иконкой.
        VStack(spacing: 0) {
            Rectangle()
                .fill(Color.gray.opacity(0.28))
                .frame(height: 0.5)
                .padding(.horizontal, -16)
            HStack(spacing: 0) {
                ForEach(HomeTab.allCases) { tab in
                    Button {
                        model.tab = tab
                        panelOpen = false
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: tab.tabIcon)
                                .font(.system(size: 19))
                                .frame(width: 56, height: 28)
                                .background {
                                    if model.tab == tab {
                                        Capsule().fill(VidikonPalette.secondaryContainer)
                                    }
                                }
                                .foregroundStyle(model.tab == tab
                                    ? VidikonPalette.onSecondaryContainer
                                    : VidikonPalette.onSurfaceVariant)
                            Text(tab.tabLabel)
                                .font(.system(size: 11.5))
                                .lineLimit(1)
                                .foregroundStyle(model.tab == tab
                                    ? VidikonPalette.ink
                                    : VidikonPalette.onSurfaceVariant)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 6)
        }
    }

    @ViewBuilder private func subContent(_ sub: HomeSubScreen) -> some View {
        switch sub {
        case .pay: PaymentFormView()
        case .promised: PromisedPaymentView()
        case .spending: SpendingView()
        case .history: PaymentHistoryView()
        case .password: PasswordChangeView()
        case .tariff: TariffView()
        case .tariffList: TariffListView()
        case .tariffChange: TariffChangeConfirmView()
        case .notifications: NotificationSettingsView()
        case .voluntary: VoluntaryBlockView()
        case .availableInternet: AvailableInternetView()
        case .addProfile: AddProfileView()
        case .marketAlbums: MarketAlbumsView()
        case .marketProducts: MarketProductsView()
        case .marketProduct: MarketProductView()
        }
    }

    private func closeSub() {
        // Отправка или смена/добавление профиля в полёте: закрытие оставило бы
        // busy висеть, а поздний ответ изменил бы уже другой экран.
        if model.state.paymentBusy || model.state.passwordChangeBusy
            || model.state.voluntaryBusy || model.state.profileBusy
            || model.state.tariffListBusy || model.state.tariffChangeBusy
            || model.state.marketAlbumsBusy || model.state.marketProductsBusy
            || model.state.spendingBusy || model.state.availableInternetBusy { return }
        // Каталог навигируется стеком (как в Android-версии): с карточки
        // товара — к списку товаров, со списка — к подборкам, из подборок —
        // туда, откуда открыли («Тарифы и услуги» или смена тарифа).
        if model.subScreen == .marketProduct {
            model.subScreen = .marketProducts
            return
        }
        if model.subScreen == .marketProducts {
            model.subScreen = .marketAlbums
            return
        }
        if model.subScreen == .marketAlbums {
            let fromTariff = model.state.marketFromTariff
            model.closeMarketCatalog()
            loadedSubscreen = nil
            model.subScreen = fromTariff ? .tariff : nil
            return
        }
        if model.subScreen == .addProfile { model.clearProfileMessage() }
        model.subScreen = nil
        loadedSubscreen = nil
        model.closePayment()
        model.closeVoluntary()
        model.closeSpending()
        model.closeAvailableInternet()
    }

    /// Заголовок подэкрана; у каталога он зависит от того, что открыто.
    private func subScreenTitle(_ sub: HomeSubScreen) -> String {
        switch sub {
        case .marketProducts:
            return model.state.marketAlbumTitle?.nilIfBlank ?? "Тарифы"
        case .marketProduct:
            return model.state.marketProduct?.title.nilIfBlank ?? "Тариф"
        default:
            return sub.title
        }
    }

    private func profileBalance(_ profile: Profile) -> String {
        guard let balance = profile.balance?.nilIfBlank else { return "Баланс не загружен" }
        return [balance, profile.currency?.nilIfBlank].compactMap { $0 }.joined(separator: " ")
    }
}

/// Карусель абонентов на вкладке «Баланс»: свайп, стрелки и синхронизация
/// с фактически активным профилем.
struct BalanceCarousel: View {
    @EnvironmentObject private var model: VidikonModel
    @State private var pageIndex = 0

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Button {
                    guard pageIndex > 0 else { return }
                    withAnimation { pageIndex -= 1 }
                } label: {
                    Image(systemName: "chevron.left").font(.title3)
                }
                .disabled(!movable || pageIndex <= 0)
                .accessibilityLabel("Предыдущий абонент")
                Spacer()
                Text("\(pageIndex + 1) из \(model.state.savedProfiles.count)").font(.caption)
                Spacer()
                Button {
                    guard pageIndex < model.state.savedProfiles.count - 1 else { return }
                    withAnimation { pageIndex += 1 }
                } label: {
                    Image(systemName: "chevron.right").font(.title3)
                }
                .disabled(!movable || pageIndex >= model.state.savedProfiles.count - 1)
                .accessibilityLabel("Следующий абонент")
            }
            TabView(selection: $pageIndex) {
                ForEach(Array(model.state.savedProfiles.enumerated()), id: \.element.id) { index, profile in
                    page(for: profile)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            // Занятая сессия блокирует и свайп, и стрелки: смена абонента
            // посреди оплаты или отправки оставила бы операцию чужому профилю.
            .allowsHitTesting(!model.state.sessionBusy)
            .onAppear { alignWithActive() }
            .onChange(of: pageIndex) { index in handlePageSelected(index) }
            .onChange(of: model.state.activeProfileId) { _ in alignWithActive() }
            .onChange(of: model.state.sessionBusy) { _ in alignWithActive() }
            // Удаление профиля уменьшает число страниц: индекс мог выйти за границу.
            .onChange(of: model.state.savedProfiles.count) { _ in alignWithActive() }
        }
    }

    private var movable: Bool { !model.state.sessionBusy }

    @ViewBuilder private func page(for profile: Profile) -> some View {
        if profile.id == model.state.activeProfileId {
            BalancePage(
                fio: model.state.profile?.fio?.nilIfBlank ?? profile.fio,
                contract: profile.contract?.nilIfBlank ?? profile.login,
                phone: model.state.profile?.phone?.nilIfBlank ?? profile.phone,
                address: model.state.accounts.compactMap { $0.address?.nilIfBlank }.first ?? profile.address,
                balance: model.state.balance,
                accounts: model.state.accounts,
                snapshot: false,
                updatedAt: profile.updatedAt,
                onAvailableInternet: { model.subScreen = .availableInternet }
            ) { model.showPayment(suggested: $0) }
        } else {
            BalancePage(
                fio: profile.fio,
                contract: profile.contract?.nilIfBlank ?? profile.login,
                phone: profile.phone,
                address: profile.address,
                balance: BalanceResponse(balance: profile.balance, currency: profile.currency),
                accounts: [],
                snapshot: true,
                updatedAt: profile.updatedAt,
                onTopUp: nil
            )
        }
    }

    /// Профиль меняем только после того, как пользователь сам перелистнул
    /// карусель (стрелка или свайп). Смена activeId извне не должна
    /// приниматься за жест. Если переключение не началось (занято, профиль
    /// исчез) — возвращаем карусель на фактически активную страницу.
    private func handlePageSelected(_ index: Int) {
        guard model.state.savedProfiles.indices.contains(index) else { return }
        let id = model.state.savedProfiles[index].id
        guard id != model.state.activeProfileId else { return }
        if !model.switchProfile(id: id) { alignWithActive() }
    }

    /// Активный профиль мог смениться из списка, уведомления или из-за ошибки
    /// переключения — возвращаем карусель на фактически активную страницу.
    private func alignWithActive() {
        let profiles = model.state.savedProfiles
        guard !profiles.isEmpty else { return }
        // Индекс мог остаться от удалённой страницы: клампим до любых проверок.
        if pageIndex >= profiles.count {
            pageIndex = profiles.count - 1
        }
        guard !model.state.sessionBusy else { return }
        let index = profiles.firstIndex { $0.id == model.state.activeProfileId }
            ?? min(pageIndex, profiles.count - 1)
        if index != pageIndex {
            withAnimation { pageIndex = index }
        }
    }
}

struct BalancePage: View {
    var fio: String?
    var contract: String?
    var phone: String?
    var address: String?
    var balance: BalanceResponse?
    var accounts: [ServiceAccount]
    var snapshot: Bool
    var updatedAt: Int64
    var onAvailableInternet: (() -> Void)? = nil
    var onTopUp: ((String?) -> Void)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let fio { Text(fio).lineLimit(1) }
                if let contract, !contract.isEmpty { Text("Договор: \(contract)").font(.caption).lineLimit(1) }
                if let phone { Text(phone).font(.caption).lineLimit(1) }
                if let address { Text(address).font(.caption).lineLimit(2) }
                if snapshot {
                    VStack(alignment: .leading) {
                        Text(balance?.balance?.nilIfBlank ?? "—").font(.largeTitle)
                        Text(balance?.currency ?? "")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .background(VidikonPalette.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    Text(snapshotCaption).font(.caption)
                } else {
                    liveBalance
                }
            }
        }
    }

    private var liveBalance: some View {
        let value = parseMoney(balance?.balance)
        let rent = accounts.compactMap { parseMoney($0.rent) }.filter { $0 > 0 }.reduce(0, +)
        let show = value != nil && rent > 0
        let current = value ?? 0
        let blocked = accountsBalanceBlocked(accounts)
        let adminDisabled = adminBlockHomeVisible(accounts: accounts, snapshot: snapshot)
        let blockAmount = blocked
            ? resolvedBalanceBlockAmount(line: nil, balance: balance?.balance, accounts: accounts)
            : nil
        // «Пополнить»: не хватает до списания — разница; хватает — месячная
        // абонплата целиком. Сумма остаётся редактируемой в форме.
        let suggested = show ? (current + 0.005 < rent ? amountInput(rent - current) : amountInput(rent)) : nil
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading) {
                Text(balance?.balance ?? "—").font(.largeTitle)
                Text(balance?.currency ?? "")
            }
            .foregroundStyle(blocked ? Color.white : (adminDisabled ? Color.red : Color.primary))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(blocked ? Color.red : VidikonPalette.card)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            if blocked, let blockAmount {
                Text(balanceBlockHomeNotice(amount: blockAmount))
            }
            Button("Пополнить") { onTopUp?(suggested) }.buttonStyle(.borderedProminent)
            if availableInternetButtonVisible(accounts: accounts, snapshot: snapshot) {
                Button {
                    onAvailableInternet?()
                } label: {
                    Text(availableInternetButtonLabel).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
            }
            if adminDisabled {
                Text(adminBlockHomeNotice)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                HStack(spacing: 6) {
                    Text(adminBlockResumeHint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Button { VidikonLinks.open(adminBlockPhoneURL) } label: {
                        ZStack {
                            Text(adminBlockPhoneNumber)
                                .hidden()
                                .accessibilityHidden(true)
                            Text(adminBlockPhoneButtonLabel)
                                .multilineTextAlignment(.center)
                        }
                    }
                        .buttonStyle(.bordered)
                        .lineLimit(1)
                }
            }
            if homeChargeForecastVisible(
                balanceBlocked: blocked,
                adminDisabled: adminDisabled,
                showForecast: show
            ) {
                Text("Следующее списание через \(daysUntilNextCharge()) \(pluralDays(daysUntilNextCharge())) на сумму \(formatRubles(rent))")
                Text(current + 0.005 >= rent ? "Денег достаточно" : "Пополните счет на \(formatRubles(rent - current))")
            }
        }
    }

    private var snapshotCaption: String {
        if updatedAt > 0 {
            // Формат как в Android-версии: dd.MM.yyyy HH:mm (HH — 24-часовой).
            // POSIX-локаль исключает AM/PM у пользователей с 12-часовым форматом.
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = moscowTimeZone()
            formatter.dateFormat = "dd.MM.yyyy HH:mm"
            let formatted = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(updatedAt) / 1000))
            return "Сохранённые данные от \(formatted). Баланс обновится после переключения."
        }
        return "Сохранённые данные. Баланс обновится после переключения."
    }
}

struct ServicesView: View {
    @EnvironmentObject private var model: VidikonModel
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                // Кнопки во всю ширину экрана, как в Android-версии.
                VStack(spacing: 12) {
                    Button { model.subScreen = .password } label: {
                        Text("Изменение пароля").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    Button { model.subScreen = .tariff } label: {
                        Text("Смена тарифного плана").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    Button { model.subScreen = .voluntary } label: {
                        Text("Добровольная блокировка").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                }
                if model.state.accounts.isEmpty {
                    Text("Услуг не найдено").frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(Array(model.state.accounts.enumerated()), id: \.offset) { _, account in
                    VStack(alignment: .leading, spacing: 4) {
                        if let login = account.login?.nilIfBlank { Text(login).font(.headline) }
                        if let tariff = account.tariff?.nilIfBlank { Text(tariff) }
                        if let rent = account.rent?.nilIfBlank { Text("Абонплата: \(rent)").font(.caption) }
                        if let status = account.status?.nilIfBlank { Text(status).font(.caption) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(VidikonPalette.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                // Кнопка каталога сразу под карточкой учётки, с тем же
                // отступом. Каталог VK не зависит от учётных записей:
                // кнопка доступна всегда.
                Button { model.openMarketCatalog() } label: {
                    Text("Другие доступные тарифы").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}

struct NewsView: View {
    @EnvironmentObject private var model: VidikonModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Button { model.subScreen = .notifications } label: {
                    Text("Настройка рассылок").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                Text("Новости").font(.headline)
                if model.state.vkPosts.isEmpty {
                    if let message = model.state.vkMessage, !message.isEmpty {
                        Text(message).font(.caption).foregroundStyle(VidikonPalette.error)
                    } else {
                        Text(model.state.vkLoaded ? "Новостей пока нет" : "Последние посты загружаются…").font(.caption)
                    }
                }
                ForEach(Array(model.state.vkPosts.enumerated()), id: \.offset) { _, post in
                    VStack(alignment: .leading, spacing: 8) {
                        if !post.date.isEmpty { Text(post.date).font(.caption) }
                        postText(post)
                        ForEach(Array(post.images.prefix(2).enumerated()), id: \.offset) { _, url in
                            RemoteImageView(urlString: url)
                        }
                    }
                    .padding(12)
                    .background(VidikonPalette.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    private func postText(_ post: VkPost) -> some View {
        var attributed = AttributedString(post.text)
        let ns = post.text as NSString
        for link in post.links where link.start >= 0 && link.end <= ns.length && link.start < link.end {
            let range = NSRange(location: link.start, length: link.end - link.start)
            guard let swift = Range(range, in: post.text),
                  let url = URL(string: link.url),
                  let lower = AttributedString.Index(swift.lowerBound, within: attributed),
                  let upper = AttributedString.Index(swift.upperBound, within: attributed)
            else { continue }
            attributed[lower..<upper].link = url
            attributed[lower..<upper].underlineStyle = .single
            attributed[lower..<upper].foregroundColor = VidikonPalette.primary
        }
        return Text(attributed)
    }
}

struct SupportView: View {
    @EnvironmentObject private var model: VidikonModel
    @ObservedObject var host: SupportWebViewHost
    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 8) {
                // Как в Android-версии: все три кнопки — равные половины,
                // «Чат в Telegram» стоит ровно под заголовком.
                HStack(spacing: 8) {
                    Text("Нужна помощь?").font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { model.openExternal("tel:+74912709709") } label: {
                        Text("Позвоните нам")
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                }
                HStack(spacing: 8) {
                    Button { model.openExternal("https://t.me/vidikonbot_bot") } label: {
                        Text("Чат в Telegram")
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    Button { model.openExternal("https://max.ru/id6231037545_bot") } label: {
                        Text("Чат в Max")
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(12)
            .background(VidikonPalette.card)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            // Системного «назад» внутри вкладки нет: даём кнопку по истории WebView.
            if host.canGoBack {
                HStack {
                    Button { host.goBack() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.left")
                                .font(.subheadline.weight(.semibold))
                            Text("Назад")
                        }
                    }
                    .buttonStyle(ChipButtonStyle(foreground: VidikonPalette.primary))
                    Spacer()
                }
            }
            SupportWebView(host: host, profileKey: model.state.activeProfileId)
                .id(model.state.activeProfileId)
        }
    }
}

/// Владелец WebView формы поддержки. Экземпляр переживает смену вкладок:
/// SwiftUI отцепляет его из иерархии, но при возврате на «Помощь» форма
/// возвращается без перезагрузки. Уничтожение с очисткой данных — при выходе
/// из кабинета (см. destroy), смена абонента — с очисткой и перезагрузкой.
@MainActor
final class SupportWebViewHost: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published private(set) var canGoBack = false
    private var view: WKWebView?
    private var loadedProfileKey: String?
    /// Поколение очистки/загрузки: запоздалый completion не грузит форму
    /// уже сменённого абонента.
    private var loadGeneration = 0
    private let form = URL(string: "https://vidikon.tv/pismo/")!
    /// Отдельный store на жизнь кабинета: не делим default с окном оплаты.
    private let dataStore = WKWebsiteDataStore.nonPersistent()

    func ensure(profileKey: String?) -> WKWebView {
        if let existing = view {
            if loadedProfileKey != profileKey {
                // Новый WKWebView с тем же nonPersistent store сбрасывает
                // backForwardList: история прежнего абонента не должна
                // остаться у кнопки «Назад».
                return replaceView(profileKey: profileKey, previous: existing)
            }
            // onPageFinished при возврате на вкладку не будет: пересчитываем
            // историю назад при каждом показе.
            refreshCanGoBack(existing)
            return existing
        }
        let created = makeWebView()
        view = created
        loadedProfileKey = profileKey
        canGoBack = false
        load(created, profileKey: profileKey)
        refreshCanGoBack(created)
        return created
    }

    private func replaceView(profileKey: String?, previous: WKWebView) -> WKWebView {
        loadGeneration += 1
        let generation = loadGeneration
        previous.stopLoading()
        previous.navigationDelegate = nil
        previous.uiDelegate = nil
        previous.removeFromSuperview()
        let created = makeWebView()
        view = created
        loadedProfileKey = profileKey
        canGoBack = false
        clear(previous) { [weak self] in
            guard let self, self.loadGeneration == generation else { return }
            self.load(created, profileKey: profileKey)
        }
        return created
    }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // Своё хранилище, не default(): clear() асинхронный и иначе пересекался
        // бы с cookies оплаты и других WebView того же процесса.
        configuration.websiteDataStore = dataStore
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        // window.open() и target=_blank должны работать, как в Android-версии:
        // там окна отключены и запрос грузится в тот же WebView (а фильтр
        // навигации решает — форма или наружу). Без этого чат-виджет поддержки
        // на мобильной вёрстке просто ничего не делает при тапе.
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        // Медиа внутри формы/чата (видео, голосовые сообщения) не требуют
        // отдельного тапа и не открывают полноэкранный плеер.
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let created = WKWebView(frame: .zero, configuration: configuration)
        created.navigationDelegate = self
        created.uiDelegate = self
        // WKWebView по умолчанию не помечает строку User-Agent словом
        // «Safari»: часть сайтов (в том числе чат-виджет поддержки) по этому
        // признаку выбирает другой режим работы и зависает на загрузке.
        // Дополняем UA до вида настоящего Safari.
        if let base = created.value(forKey: "userAgent") as? String, !base.contains("Safari/") {
            created.customUserAgent = base + " Safari/604.1"
        }
        created.allowsBackForwardNavigationGestures = true
        return created
    }

    func goBack() {
        guard let view, view.canGoBack else { return }
        view.goBack()
    }

    /// Выход из кабинета: не оставляем персональные данные формы в cookies,
    /// истории и DOM-хранилищах.
    func destroy() {
        loadGeneration += 1
        guard let view else { return }
        view.stopLoading()
        clear(view, completion: nil)
        view.removeFromSuperview()
        view.navigationDelegate = nil
        self.view = nil
        loadedProfileKey = nil
        canGoBack = false
    }

    private func load(_ view: WKWebView, profileKey: String?) {
        loadedProfileKey = profileKey
        guard isSupportForm(form) else { return }
        view.load(URLRequest(url: form))
    }

    func loadGenerationForTest() -> Int { loadGeneration }

    func loadedProfileKeyForTest() -> String? { loadedProfileKey }

    private func refreshCanGoBack(_ view: WKWebView) {
        // @Published шлёт событие на любую запись: без проверки равенства
        // updateUIView зациклился бы на каждом рендере.
        let current = view.canGoBack
        if canGoBack != current { canGoBack = current }
    }

    private func clear(_ view: WKWebView, completion: (() -> Void)?) {
        view.stopLoading()
        view.evaluateJavaScript("document.body.innerHTML=''", completionHandler: nil)
        dataStore.removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: .distantPast
        ) {
            completion?()
        }
    }

    private func isSupportForm(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https"
            && url.host?.caseInsensitiveCompare("vidikon.tv") == .orderedSame
            && url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).caseInsensitiveCompare("pismo") == .orderedSame
    }

    // MARK: WKNavigationDelegate

    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame != false, let url = action.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "http" || scheme == "https" {
            if isSupportForm(url) { decisionHandler(.allow) }
            else {
                VidikonLinks.open(url.absoluteString)
                decisionHandler(.cancel)
            }
        } else if scheme == "tel" || scheme == "mailto" {
            VidikonLinks.open(url.absoluteString)
            decisionHandler(.cancel)
        } else {
            // Неизвестные схемы (intent:, file:, javascript: и т. п.) не отдаём
            // WebView и не запускаем как внешний переход.
            decisionHandler(.cancel)
        }
    }

    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
        refreshCanGoBack(view)
    }

    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        refreshCanGoBack(view)
    }

    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        refreshCanGoBack(view)
    }

    // MARK: WKUIDelegate

    /// WKWebView, в отличие от Android WebView с WebChromeClient, сам не
    /// показывает alert/confirm/prompt: без этих методов window.confirm() в
    /// форме поддержки молча возвращал false, и отправка «зависала».
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let done = JavaScriptAlertCompletion(completionHandler)
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "ОК", style: .default) { _ in done.fire() })
        JavaScriptAlertGate.shared.present(alert, completion: done, from: webView, nestedUnderAlert: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let done = JavaScriptAlertCompletion { completionHandler(false) }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "ОК", style: .default) { _ in done.resolve { completionHandler(true) } })
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel) { _ in done.fire() })
        JavaScriptAlertGate.shared.present(alert, completion: done, from: webView, nestedUnderAlert: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let done = JavaScriptAlertCompletion { completionHandler(nil) }
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { $0.text = defaultText }
        alert.addAction(UIAlertAction(title: "ОК", style: .default) { _ in
            done.resolve { completionHandler(alert.textFields?.first?.text) }
        })
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel) { _ in done.fire() })
        JavaScriptAlertGate.shared.present(alert, completion: done, from: webView, nestedUnderAlert: true)
    }

    /// window.open() и target="_blank" (например, чат-виджет поддержки и
    /// ссылки в шапке сайта). Отдельных окон, как и в Android-версии, не
    /// создаём: запрос грузится в тот же WebView и проходит через общий
    /// фильтр decidePolicyFor — форма останется внутри, остальное уйдёт наружу.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let url = navigationAction.request.url else { return nil }
        webView.load(URLRequest(url: url))
        return nil
    }

    /// Камера и микрофон (голосовые сообщения, вложения в чате поддержки):
    /// системный запрос разрешения должен завершаться, иначе виджет может
    /// «зависнуть» на загрузке. Разрешаем только доверенному источнику.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(origin.host.lowercased() == "vidikon.tv" ? .grant : .deny)
    }

}

struct SupportWebView: UIViewRepresentable {
    @ObservedObject var host: SupportWebViewHost
    var profileKey: String?

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        attach(host.ensure(profileKey: profileKey), to: container)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        let web = host.ensure(profileKey: profileKey)
        if container.subviews.first !== web {
            container.subviews.forEach { $0.removeFromSuperview() }
            attach(web, to: container)
        }
    }

    private func attach(_ web: WKWebView, to container: UIView) {
        web.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(web)
        NSLayoutConstraint.activate([
            web.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            web.topAnchor.constraint(equalTo: container.topAnchor),
            web.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }
    // dismantleUIView не переопределяем: экземпляр остаётся в host и вернётся
    // при повторном открытии вкладки. Уничтожение — при выходе из кабинета.
}

enum VidikonLinks {
    static func open(_ url: String) {
        guard let parsed = URL(string: url), let scheme = parsed.scheme?.lowercased(),
              ["http", "https", "tel", "mailto"].contains(scheme) else { return }
        UIApplication.shared.open(parsed)
    }
}
