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
            image = await RemoteImageCache.load(urlString)
        }
    }
}

struct HomeView: View {
    @EnvironmentObject private var model: VidikonModel
    @StateObject private var supportHost = SupportWebViewHost()
    @State private var panelOpen = false
    @State private var confirmLogout = false
    @State private var pendingRemoval: Profile?
    @State private var loadedSubscreen: HomeSubScreen?

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                header
                if let sub = model.subScreen {
                    subHeader(sub)
                    subContent(sub)
                } else {
                    messages
                    if model.tab == .balance, model.state.savedProfiles.count < 2 { identity }
                    Text(model.tab.title).font(.title2).frame(maxWidth: .infinity, alignment: .leading)
                    tabContent
                    tabBar
                }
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
        .padding(.horizontal, 16)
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
        .onAppear { model.loadAll() }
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
        }
        .onChange(of: model.subScreen) { screen in
            guard let screen, loadedSubscreen != screen else { return }
            switch screen {
            case .pay where model.state.paymentForm == nil && !model.state.paymentBusy:
                loadedSubscreen = screen
                model.openPayment(suggested: model.state.paymentSuggestedSum)
            case .promised where model.state.promisedInfo == nil && !model.state.paymentBusy:
                loadedSubscreen = screen
                model.openPromised()
            case .password where model.state.passwordChangeForm == nil && !model.state.passwordChangeBusy:
                loadedSubscreen = screen
                model.openPasswordChange()
            case .voluntary where model.state.voluntaryForm == nil && !model.state.voluntaryBusy:
                loadedSubscreen = screen
                model.openVoluntary()
            default:
                loadedSubscreen = screen
            }
        }
        .onChange(of: model.state.successMessage) { message in
            guard message != nil else { return }
            Task {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                model.clearSuccess()
            }
        }
    }

    private var removalPresented: Binding<Bool> {
        Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } })
    }

    private var header: some View {
        HStack {
            if model.subScreen == nil, model.tab == .balance {
                Button("+") {
                    panelOpen = false
                    model.clearProfileMessage()
                    model.subScreen = .addProfile
                }
                .font(.title2)
                .disabled(model.state.sessionBusy || model.state.savedProfiles.count >= ProfileRules.maxProfiles)
                .accessibilityLabel(model.state.savedProfiles.count >= ProfileRules.maxProfiles ? "Достигнут лимит договоров" : "Добавить договор")
                Spacer()
                if model.state.savedProfiles.count >= 2 {
                    Button { panelOpen.toggle() } label: {
                        Image(systemName: "chevron.down").rotationEffect(.degrees(panelOpen ? 180 : 0))
                    }
                    .disabled(model.state.sessionBusy)
                    .accessibilityLabel(panelOpen ? "Скрыть список абонентов" : "Список абонентов")
                }
                Spacer()
            } else {
                Spacer()
            }
            Button("Выйти") { confirmLogout = true }.disabled(model.state.sessionBusy)
        }
        .overlay(alignment: .top) {
            if panelOpen, model.subScreen == nil { profilePanel }
        }
    }

    private var profilePanel: some View {
        VStack(spacing: 0) {
            Capsule().fill(Color.gray.opacity(0.4)).frame(width: 36, height: 4).padding(.vertical, 8)
                .gesture(DragGesture().onEnded { if $0.translation.height < -40 { panelOpen = false } })
            ForEach(model.state.savedProfiles, id: \.id) { profile in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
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
            }
        }
        .padding(8)
        .background(.white)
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
                    Text(error)
                    Spacer()
                    Button("Скрыть") { model.clearMessage() }
                }
                .padding(8)
                .background(VidikonPalette.errorFill)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var identity: some View {
        let profile = model.state.activeProfile
        let address = model.state.accounts.compactMap { $0.address?.nilIfBlank }.first
        return VStack(alignment: .leading, spacing: 2) {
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
                    updatedAt: 0
                ) { model.showPayment(suggested: $0) }
            }
        case .payments:
            VStack(spacing: 8) {
                Button("Оплатить") { model.showPayment(suggested: nil) }.buttonStyle(.borderedProminent)
                Button("Обещанный платеж") { model.subScreen = .promised }.buttonStyle(.bordered)
                Button("История платежей") { model.subScreen = .history }.buttonStyle(.bordered)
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
        HStack {
            ForEach(HomeTab.allCases) { tab in
                Button(tab.tabLabel) { model.tab = tab; panelOpen = false }
                    .font(.system(size: 11.5))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(model.tab == tab ? VidikonPalette.primary : VidikonPalette.ink)
            }
        }
        .padding(.vertical, 8)
    }

    private func subHeader(_ sub: HomeSubScreen) -> some View {
        HStack {
            Button("Назад") { closeSub() }.font(.title3)
            Text(sub.title).font(.title3)
            Spacer()
        }
    }

    @ViewBuilder private func subContent(_ sub: HomeSubScreen) -> some View {
        switch sub {
        case .pay: PaymentFormView()
        case .promised: PromisedPaymentView()
        case .history: PaymentHistoryView()
        case .password: PasswordChangeView()
        case .tariff: TariffView()
        case .notifications: NotificationSettingsView()
        case .voluntary: VoluntaryBlockView()
        case .addProfile: AddProfileView()
        }
    }

    private func closeSub() {
        // Отправка или смена/добавление профиля в полёте: закрытие оставило бы
        // busy висеть, а поздний ответ изменил бы уже другой экран.
        if model.state.paymentBusy || model.state.passwordChangeBusy
            || model.state.voluntaryBusy || model.state.profileBusy { return }
        if model.subScreen == .addProfile { model.clearProfileMessage() }
        model.subScreen = nil
        loadedSubscreen = nil
        model.closePayment()
        model.closeVoluntary()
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
                updatedAt: profile.updatedAt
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
        guard !model.state.sessionBusy else { return }
        let profiles = model.state.savedProfiles
        guard !profiles.isEmpty else { return }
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
        let suggested = (show && current + 0.005 < rent) ? amountInput(rent - current) : nil
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading) {
                Text(balance?.balance ?? "—").font(.largeTitle)
                Text(balance?.currency ?? "")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(VidikonPalette.card)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            Button("Пополнить") { onTopUp?(suggested) }.buttonStyle(.bordered)
            if show {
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
            VStack(spacing: 8) {
                Button("Изменение пароля") { model.subScreen = .password }.buttonStyle(.borderedProminent)
                Button("Смена тарифного плана") { model.subScreen = .tariff }.buttonStyle(.bordered)
                Button("Добровольная блокировка") { model.subScreen = .voluntary }.buttonStyle(.bordered)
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
            }
        }
    }
}

struct NewsView: View {
    @EnvironmentObject private var model: VidikonModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Button("Настройка рассылок") { model.subScreen = .notifications }.buttonStyle(.borderedProminent)
                Text("Новости").font(.headline)
                if model.state.vkPosts.isEmpty {
                    Text(model.state.vkLoaded ? "Новостей пока нет" : "Последние посты загружаются…").font(.caption)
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
                HStack {
                    Text("Нужна помощь?").font(.headline)
                    Button("Позвоните нам") { model.openExternal("tel:+74912709709") }.buttonStyle(.bordered)
                }
                HStack {
                    Button("Чат в Telegram") { model.openExternal("https://t.me/vidikonbot_bot") }.buttonStyle(.bordered)
                    Button("Чат в Max") { model.openExternal("https://max.ru/id6231037545_bot") }.buttonStyle(.bordered)
                }
            }
            .padding(12)
            .background(VidikonPalette.card)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            // Системного «назад» внутри вкладки нет: даём кнопку по истории WebView.
            if host.canGoBack {
                HStack {
                    Button("Назад") { host.goBack() }
                    Spacer()
                }
            }
            SupportWebView(host: host, profileKey: model.state.activeProfileId)
        }
    }
}

/// Владелец WebView формы поддержки. Экземпляр переживает смену вкладок:
/// SwiftUI отцепляет его из иерархии, но при возврате на «Помощь» форма
/// возвращается без перезагрузки. Уничтожение с очисткой данных — при выходе
/// из кабинета (см. destroy), смена абонента — с очисткой и перезагрузкой.
@MainActor
final class SupportWebViewHost: NSObject, ObservableObject, WKNavigationDelegate {
    @Published private(set) var canGoBack = false
    private var view: WKWebView?
    private var loadedProfileKey: String?
    private let form = URL(string: "https://vidikon.tv/pismo/")!

    func ensure(profileKey: String?) -> WKWebView {
        if let existing = view {
            if loadedProfileKey != profileKey {
                // Черновик, история и cookies прежнего абонента не должны
                // достаться новому: чистим и загружаем форму заново.
                clear(existing)
                load(existing, profileKey: profileKey)
            }
            // onPageFinished при возврате на вкладку не будет: пересчитываем
            // историю назад при каждом показе.
            refreshCanGoBack(existing)
            return existing
        }
        let configuration = WKWebViewConfiguration()
        // Данные формы — только в памяти: на диске следа не остаётся.
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        let created = WKWebView(frame: .zero, configuration: configuration)
        created.navigationDelegate = self
        created.allowsBackForwardNavigationGestures = true
        view = created
        load(created, profileKey: profileKey)
        refreshCanGoBack(created)
        return created
    }

    func goBack() {
        guard let view, view.canGoBack else { return }
        view.goBack()
    }

    /// Выход из кабинета: не оставляем персональные данные формы в cookies,
    /// истории и DOM-хранилищах.
    func destroy() {
        guard let view else { return }
        view.stopLoading()
        clear(view)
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

    private func refreshCanGoBack(_ view: WKWebView) {
        // @Published шлёт событие на любую запись: без проверки равенства
        // updateUIView зациклился бы на каждом рендере.
        let current = view.canGoBack
        if canGoBack != current { canGoBack = current }
    }

    private func clear(_ view: WKWebView) {
        view.stopLoading()
        view.configuration.websiteDataStore.removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: .distantPast
        ) {}
        view.evaluateJavaScript("document.body.innerHTML=''", completionHandler: nil)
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
}

struct SupportWebView: UIViewRepresentable {
    @ObservedObject var host: SupportWebViewHost
    var profileKey: String?

    func makeUIView(context: Context) -> WKWebView {
        host.ensure(profileKey: profileKey)
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        host.ensure(profileKey: profileKey)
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
