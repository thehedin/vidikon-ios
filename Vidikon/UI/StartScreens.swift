import SwiftUI
import UIKit

// MARK: - Навигация стартового потока

private enum StartScreen {
    case welcome, login, lead, check, marketAlbums, marketProducts, marketProduct
}

/// Поток без сессии: приветствие → логин / заявка / тарифы / проверка.
/// Переходы — слайды «вперёд/назад», как в нативной навигации.
struct StartFlowView: View {
    @EnvironmentObject private var model: VidikonModel
    @State private var screen: StartScreen = .welcome

    var body: some View {
        ZStack {
            switch screen {
            case .welcome:
                WelcomeView(
                    onLogin: { animate(.login) },
                    onBecomeClient: { animate(.lead) },
                    onTariffs: {
                        // Каталог навигируется через model.subScreen —
                        // на изменения ниже реагирует onChange.
                        model.openMarketCatalog()
                        model.openMarketAlbums()
                        animate(.marketAlbums)
                    },
                    onConnectionCheck: { animate(.check) },
                )
            case .login:
                LoginView(onBack: { animateBack(.welcome) })
            case .lead:
                LeadFormView(onBack: { animateBack(.welcome) })
            case .check:
                ConnectionCheckView(onBack: { animateBack(.welcome) })
            case .marketAlbums:
                StartMarketHost(
                    title: "Тарифы Видикон",
                    onBack: {
                        model.closeMarketCatalog()
                        animateBack(.welcome)
                    },
                ) {
                    MarketAlbumsView()
                }
            case .marketProducts:
                StartMarketHost(
                    title: model.state.marketAlbumTitle ?? "Тарифы",
                    onBack: {
                        model.subScreen = .marketAlbums
                        animateBack(.marketAlbums)
                    },
                ) {
                    MarketProductsView()
                }
            case .marketProduct:
                StartMarketHost(
                    title: model.state.marketProduct?.title ?? "",
                    onBack: {
                        model.subScreen = .marketProducts
                        animateBack(.marketProducts)
                    },
                ) {
                    MarketProductView()
                }
            }
        }
        .background(VidikonPalette.canvas.ignoresSafeArea())
        .onChange(of: model.subScreen) { sub in
            // Каталог внутри потока приветствия живёт на model.subScreen:
            // тапы по подборкам/товарам меняют его изнутри экранов.
            guard isMarket(screen) else { return }
            switch sub {
            case .marketAlbums where model.state.marketAlbums.isEmpty && model.state.marketAlbumsMessage == nil:
                model.openMarketAlbums()
                animate(.marketAlbums)
            case .marketProducts:
                animate(.marketProducts)
            case .marketProduct:
                animate(.marketProduct)
            case .marketAlbums:
                animate(.marketAlbums)
            default:
                break
            }
        }
    }

    private func isMarket(_ current: StartScreen) -> Bool {
        current == .marketAlbums || current == .marketProducts || current == .marketProduct
    }

    private func animate(_ target: StartScreen) {
        withAnimation(.easeInOut(duration: 0.28)) { screen = target }
    }

    private func animateBack(_ target: StartScreen) {
        withAnimation(.easeInOut(duration: 0.28)) { screen = target }
    }
}

/// Подэкраны каталога в потоке приветствия: синяя шапка с «Назад»-капсулой.
struct StartMarketHost<Content: View>: View {
    let title: String
    let onBack: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            StartHeader(title: title, onBack: onBack)
            ScrollView {
                content
                    .padding(16)
            }
        }
        .background(VidikonPalette.canvas.ignoresSafeArea())
    }
}

// MARK: - Шапка с капсулой «Назад»

/// Синяя шапка с белой капсулой «Назад» — как в референсе входа.
struct StartHeader: View {
    let title: String
    let onBack: () -> Void

    var body: some View {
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
            HStack(alignment: .center) {
                BackChip(action: onBack)
                Spacer(minLength: 12)
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }
}

struct BackChip: View {
    var action: () -> Void = {}

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.left")
                    .font(.system(size: 14, weight: .semibold))
                Text("Назад")
                    .font(.system(size: 14, weight: .medium))
            }
            .foregroundColor(VidikonPalette.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Capsule().fill(Color.white))
        }
        .buttonStyle(PressScaleButtonStyle())
    }
}

// MARK: - Экран приветствия

/** Первый экран без сессии: фото, логотип, «Войти» и три действия. */
struct WelcomeView: View {
    let onLogin: () -> Void
    let onBecomeClient: () -> Void
    let onTariffs: () -> Void
    let onConnectionCheck: () -> Void

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                hero
                VStack(spacing: 12) {
                    ActionCard(
                        icon: "person.crop.circle.badge.plus",
                        title: "Стать клиентом",
                        hint: "Оставить заявку на подключение",
                        action: onBecomeClient,
                    )
                    ActionCard(
                        icon: "tag",
                        title: "Тарифы Видикон",
                        hint: "Интернет и ТВ для вашего дома",
                        action: onTariffs,
                    )
                    ActionCard(
                        icon: "mappin.and.ellipse",
                        title: "Проверка адреса",
                        hint: "Введите свой адрес, и мы проверим, можно ли к вам подключить услуги Видикон",
                        action: onConnectionCheck,
                    )
                    Spacer(minLength: 24)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
        }
        .background(VidikonPalette.canvas.ignoresSafeArea())
        .ignoresSafeArea(edges: .top)
    }

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            Image("StartHero")
                .resizable()
                .scaledToFill()
                .frame(height: 340)
                .clipped()
            LinearGradient(
                colors: [.clear, Color(red: 0, green: 0.467, blue: 0.706).opacity(0.85)],
                startPoint: .center,
                endPoint: .bottom,
            )
            .frame(height: 190)
            .frame(maxHeight: .infinity, alignment: .bottom)
            VStack(alignment: .leading, spacing: 8) {
                Image("StartLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 170)
                Text("Добро пожаловать")
                    .font(.system(size: 26, weight: .heavy))
                    .foregroundColor(.white)
                Button(action: onLogin) {
                    Text("Войти")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(VidikonPalette.primary)
                        .frame(width: 190, height: 50)
                }
                .buttonStyle(PressScaleButtonStyle())
                .background(Capsule().fill(Color.white))
            }
            .padding(.leading, 20)
            .padding(.trailing, 20)
            .padding(.bottom, 18)
        }
    }
}

/// Белая карточка с синим круглым значком и шевроном — пункт меню приветствия.
struct ActionCard: View {
    let icon: String
    let title: String
    let hint: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(VidikonPalette.primary)
                        .frame(width: 48, height: 48)
                    Image(systemName: icon)
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundColor(.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(VidikonPalette.ink)
                        .multilineTextAlignment(.leading)
                    Text(hint)
                        .font(.system(size: 13))
                        .foregroundColor(VidikonPalette.onSurfaceVariant)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(VidikonPalette.onSurfaceVariant)
            }
            .padding(14)
        }
        .buttonStyle(PressScaleButtonStyle())
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.white)
                .shadow(color: .black.opacity(0.08), radius: 6, y: 2),
        )
    }
}

// MARK: - Поле с плавающей меткой

/** Поле с рамкой и меткой на границе — нативный аналог Material outlined. */
struct StartField: View {
    let label: String
    @Binding var text: String
    var isPassword = false
    var keyboardType: UIKeyboardType = .default

    @FocusState private var focused: Bool
    @State private var reveal = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 8) {
                Group {
                    if isPassword && !reveal {
                        SecureField("", text: $text)
                    } else {
                        TextField("", text: $text)
                            .keyboardType(keyboardType)
                    }
                }
                .focused($focused)
                .font(.system(size: 16))
                .foregroundColor(VidikonPalette.ink)
                .textInputAutocapitalization(.never)
                if isPassword {
                    Button {
                        reveal.toggle()
                    } label: {
                        Image(systemName: reveal ? "eye.slash" : "eye")
                            .font(.system(size: 17))
                            .foregroundColor(VidikonPalette.onSurfaceVariant)
                    }
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.white),
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(
                        focused ? VidikonPalette.primary : VidikonPalette.outline,
                        lineWidth: focused ? 1.5 : 1,
                    ),
            )
            Text(label)
                .font(.system(size: 12))
                .foregroundColor(focused ? VidikonPalette.primary : VidikonPalette.onSurfaceVariant)
                .padding(.horizontal, 4)
                .background(Color.white)
                .offset(x: 8, y: -9)
        }
    }
}

// MARK: - Кнопки

/// iOS-стиль нажатия: кнопка пружинно сжимается, пока палец на ней.
struct PressScaleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.55), value: configuration.isPressed)
    }
}

/** Капсула «Отправить»: синяя активная, светло-голубая неактивная. */
struct SubmitButton: View {
    let text: String
    let enabled: Bool
    let busy: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if busy {
                    LogoLoader()
                        .frame(width: 28, height: 28)
                } else {
                    Text(text)
                        .font(.system(size: 16, weight: .semibold))
                }
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
        }
        .buttonStyle(PressScaleButtonStyle())
        .background(
            Capsule().fill(
                enabled && !busy
                    ? VidikonPalette.primary
                    : VidikonPalette.buttonDisabled,
            ),
        )
        .disabled(!enabled || busy)
    }
}

/** Загрузчик в стиле логотипа: синий треугольник, красный круг, зелёный квадрат по орбите. */
struct LogoLoader: View {
    /** Сторона квадратного холста загрузчика. */
    var size: CGFloat = 28
    @State private var spinning = false
    @State private var breathing = false

    var body: some View {
        let unit = size / 10
        let orbit = size / 4.2
        ZStack {
            // Треугольник
            TriangleShape()
                .fill(Color(red: 0.56, green: 0.85, blue: 0.96))
                .frame(width: unit * 2, height: unit * 1.15)
                .offset(y: -orbit)
            // Красный круг
            Circle()
                .fill(Color(red: 0.878, green: 0.15, blue: 0.17))
                .frame(width: unit * 1.12, height: unit * 1.12)
                .offset(x: orbit * 0.866, y: orbit * 0.5)
            // Зелёный квадрат
            RoundedRectangle(cornerRadius: unit * 0.18)
                .fill(Color(red: 0.224, green: 0.71, blue: 0.29))
                .frame(width: unit, height: unit)
                .offset(x: -orbit * 0.866, y: orbit * 0.5)
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(spinning ? 360 : 0))
        .scaleEffect(breathing ? 1.06 : 0.94)
        .onAppear {
            withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) {
                spinning = true
            }
            withAnimation(.easeInOut(duration: 0.5).repeatForever(autoreverses: true)) {
                breathing = true
            }
        }
    }
}

/** Брендовый сплэш-загрузчик: показывается при запуске и на время
 автовхода, пока стартовый флоу и кабинет не готовы к показу. */
struct SplashView: View {
    var body: some View {
        ZStack {
            VidikonPalette.canvas.ignoresSafeArea()
            VStack(spacing: 18) {
                LogoLoader(size: 56)
                Text("Видикон")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(VidikonPalette.onSurfaceVariant)
            }
        }
    }
}

/** Равнобедренный треугольник — элемент логотипа Видикон. */
private struct TriangleShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Экран «Стать клиентом»

/** Заявка на подключение (Имя + Телефон), отправляется на сайт. */
struct LeadFormView: View {
    @EnvironmentObject private var model: VidikonModel
    let onBack: () -> Void
    @State private var name = ""
    @State private var phone = ""
    // Согласие на обработку ПД должно быть осознанным действием,
    // а не заранее отмеченной галочкой (152-ФЗ).
    @State private var agreed = false

    var body: some View {
        VStack(spacing: 0) {
            StartHeader(title: "Стать клиентом", onBack: onBack)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    if model.state.leadDone {
                        ConnectSuccessView(
                            title: "Заявка отправлена!",
                            text: "Мы свяжемся с вами в ближайшее время и договоримся о подключении.",
                            onDone: onBack,
                        )
                    } else {
                        StartField(label: "Имя", text: $name)
                        StartField(
                            label: "Телефон",
                            text: $phone,
                            keyboardType: .phonePad,
                        )
                        .onChange(of: phone) { newValue in
                            let formatted = ConnectClient.formatPhone(newValue)
                            if formatted != newValue { phone = formatted }
                        }
                        AcceptanceRow(agreed: $agreed)
                        if let message = model.state.leadMessage {
                            ConnectErrorCard(text: message)
                        }
                        SubmitButton(
                            text: "Отправить",
                            enabled: !name.trimmingCharacters(in: .whitespaces).isEmpty
                                && ConnectClient.isPhoneComplete(phone)
                                && agreed,
                            busy: model.state.leadBusy,
                        ) {
                            model.submitLead(name: name, phone: phone)
                        }
                    }
                }
                .padding(16)
                .padding(.top, 14)
            }
            .onAppear { model.openLeadForm() }
        }
        .background(VidikonPalette.canvas.ignoresSafeArea())
    }
}

// MARK: - Экран «Проверка возможности подключения»

/** Проверка адреса: улица → здание → квартира + контакты, заявка на сайт. */
struct ConnectionCheckView: View {
    @EnvironmentObject private var model: VidikonModel
    let onBack: () -> Void
    @State private var street = ""
    @State private var building = ""
    @State private var flat = ""
    @State private var name = ""
    @State private var phone = ""
    // Согласие на обработку ПД должно быть осознанным действием,
    // а не заранее отмеченной галочкой (152-ФЗ).
    @State private var agreed = false
    @State private var streetPickerShown = false
    @State private var buildingPickerShown = false

    var body: some View {
        VStack(spacing: 0) {
            StartHeader(title: "Проверка адреса", onBack: {
                model.closeConnectScreens()
                onBack()
            })
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    if model.state.checkDone {
                        ConnectSuccessView(
                            title: "Проверка отправлена",
                            text: "Спасибо! Мы свяжемся с вами и сообщим, можно ли к вам подключить услуги Видикон.",
                            onDone: {
                                model.closeConnectScreens()
                                onBack()
                            },
                        )
                    } else {
                        if model.state.checkStreetsBusy && model.state.checkStreets.isEmpty {
                            HStack(spacing: 12) {
                                ProgressView()
                                    .frame(width: 22, height: 22)
                                Text("Загружаем адреса…")
                                    .font(.system(size: 14))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if let message = model.state.checkStreetsMessage {
                            ConnectErrorCard(text: message)
                            Button {
                                model.retryConnectionCheckData()
                            } label: {
                                Text("Повторить")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                            }
                            .buttonStyle(PressScaleButtonStyle())
                            .background(Capsule().fill(VidikonPalette.primary))
                        }
                        PickerRow(label: "Улица", value: street, enabled: !model.state.checkStreets.isEmpty) {
                            streetPickerShown = true
                        }
                        PickerRow(label: "Дом", value: building, enabled: !street.isEmpty) {
                            buildingPickerShown = true
                        }
                        StartField(label: "Квартира", text: $flat)
                        StartField(label: "Имя", text: $name)
                        StartField(
                            label: "Телефон",
                            text: $phone,
                            keyboardType: .phonePad,
                        )
                        .onChange(of: phone) { newValue in
                            let formatted = ConnectClient.formatPhone(newValue)
                            if formatted != newValue { phone = formatted }
                        }
                        AcceptanceRow(agreed: $agreed)
                        if let message = model.state.checkMessage {
                            ConnectErrorCard(text: message)
                        }
                        SubmitButton(
                            text: "Отправить",
                            enabled: !street.isEmpty && !building.isEmpty
                                && ConnectClient.isPhoneComplete(phone) && agreed,
                            busy: model.state.checkBusy,
                        ) {
                            model.submitConnectionCheck(
                                street: street,
                                building: building,
                                flat: flat,
                                name: name,
                                phone: phone,
                            )
                        }
                        VStack(spacing: 2) {
                            Text("Не нашли свой адрес? Позвоните нам:")
                                .font(.system(size: 12))
                                .foregroundColor(VidikonPalette.onSurfaceVariant)
                            Link("+7 (4912) 709-709", destination: URL(string: "tel:+74912709709")!)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(VidikonPalette.primary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(16)
                .padding(.top, 14)
            }
            .onAppear { model.openConnectionCheck() }
        }
        .background(VidikonPalette.canvas.ignoresSafeArea())
        .sheet(isPresented: $streetPickerShown) {
            StreetPickerSheet(
                streets: model.state.checkStreets,
                onSelect: { selected in
                    street = selected
                    building = ""
                },
            )
        }
        .sheet(isPresented: $buildingPickerShown) {
            BuildingPickerSheet(
                houses: model.state.checkAddressDb?.houses(forStreet: street) ?? [],
                onSelect: { building = $0 },
            )
        }
        .dismissWhenLocked {
            streetPickerShown = false
            buildingPickerShown = false
        }
    }
}

/// Поле-кнопка выбора значения из списка (улица/здание).
struct PickerRow: View {
    let label: String
    let value: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(value.isEmpty ? " " : value)
                    .font(.system(size: 16))
                    .foregroundColor(VidikonPalette.ink)
                    .opacity(enabled ? 1 : 0.55)
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(VidikonPalette.onSurfaceVariant)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(
                        VidikonPalette.outline.opacity(enabled ? 1 : 0.6),
                        lineWidth: 1,
                    ),
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .overlay(
            Text(label)
                .font(.system(size: 12))
                .foregroundColor(VidikonPalette.onSurfaceVariant)
                .padding(.horizontal, 4)
                .background(Color.white)
                .offset(x: 8, y: -9),
            alignment: .topLeading,
        )
    }
}

/// Чекбокс согласия на обработку персональных данных.
struct AcceptanceRow: View {
    @Binding var agreed: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 2) {
            Toggle("", isOn: $agreed)
                .labelsHidden()
                .tint(VidikonPalette.primary)
                .fixedSize()
            Text("Согласен на обработку персональных данных")
                .font(.system(size: 13))
                .foregroundColor(VidikonPalette.onSurfaceVariant)
                .padding(.top, 7)
                .onTapGesture { agreed.toggle() }
        }
    }
}

/// Карточка ошибки отправки/загрузки.
struct ConnectErrorCard: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundColor(Color(red: 0.702, green: 0.149, blue: 0.118))
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(red: 0.992, green: 0.925, blue: 0.918)))
    }
}

/// Экран успеха заявки/проверки.
struct ConnectSuccessView: View {
    let title: String
    let text: String
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(VidikonPalette.primary)
                    .frame(width: 76, height: 76)
                Text("✓")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundColor(.white)
            }
            .padding(.top, 40)
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(VidikonPalette.ink)
            Text(text)
                .font(.system(size: 14))
                .foregroundColor(VidikonPalette.onSurfaceVariant)
                .multilineTextAlignment(.center)
            Button(action: onDone) {
                Text("Готово")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(VidikonPalette.primary)
                    .frame(width: 180, height: 50)
            }
            .buttonStyle(PressScaleButtonStyle())
            .background(Capsule().fill(Color.white))
        }
        .frame(maxWidth: .infinity)
    }
}

/// Выбор улицы: поиск + список, снизу как лист.
struct StreetPickerSheet: View {
    let streets: [String]
    let onSelect: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Выберите улицу")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(VidikonPalette.ink)
            StartField(label: "Поиск", text: $query)
            List(streets.filter { $0.localizedCaseInsensitiveContains(query.trimmingCharacters(in: .whitespaces)) }, id: \.self) { option in
                Button {
                    onSelect(option)
                    dismiss()
                } label: {
                    Text(option)
                        .font(.system(size: 15))
                        .foregroundColor(VidikonPalette.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 20)
        .presentationDetents([.medium, .large])
    }
}

/// Выбор здания: дома выбранной улицы из базы адресов.
struct BuildingPickerSheet: View {
    let houses: [String]
    let onSelect: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Выберите дом")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(VidikonPalette.ink)
            if houses.isEmpty {
                Text("Для выбранной улицы нет подключённых домов. Позвоните нам — проверим: +7 (4912) 709-709")
                    .font(.system(size: 14))
                    .foregroundColor(VidikonPalette.onSurfaceVariant)
            } else {
                List(houses, id: \.self) { house in
                    Button {
                        onSelect(house)
                        dismiss()
                    } label: {
                        Text(house)
                            .font(.system(size: 15))
                            .foregroundColor(VidikonPalette.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 20)
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Приветствие после входа

// Internal: тип используется в публичном GreetingScene.
enum DayPart {
    case morning, day, evening

    static func current() -> DayPart {
        let hour = moscowCabinetCalendar().component(.hour, from: Date())
        switch hour {
        case 5...11: return .morning
        case 12...16: return .day
        default: return .evening
        }
    }

    var line: String {
        switch self {
        case .morning: return "Доброе утро,"
        case .day: return "Добрый день,"
        case .evening: return "Добрый вечер,"
        }
    }
}

/** Из «Фамилия Имя Отчество» договора берём имя (второе слово). */
func greetingName(_ fio: String?) -> String? {
    let tokens = (fio ?? "").trimmingCharacters(in: .whitespaces)
        .split(whereSeparator: { $0.isWhitespace })
        .map(String.init)
    if tokens.count >= 2 { return tokens[1] }
    return tokens.first
}

/**
 * Экран-приветствие после входа: круг, растущий из точки кнопки «Войти»,
 * открывает сцену по времени суток; имя появляется по буквам, затем экран
 * уходит в кабинет. Тапом пропускается.
 */
struct GreetingView: View {
    let name: String?
    let onFinished: () -> Void

    @State private var reveal: CGFloat = 0
    @State private var lineOpacity: Double = 0
    @State private var lineOffset: CGFloat = 36
    @State private var lettersShown = 0
    @State private var logoOpacity: Double = 0
    @State private var exitOpacity: Double = 1
    @State private var exitOffset: CGFloat = 0
    @State private var letters = ""

    private let dayPart = DayPart.current()

    var body: some View {
        GeometryReader { geo in
            let origin = CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.44)
            let maxRadius = max(
                hypot(origin.x, origin.y),
                hypot(geo.size.width - origin.x, origin.y),
                hypot(origin.x, geo.size.height - origin.y),
                hypot(geo.size.width - origin.x, geo.size.height - origin.y),
            ) + 8
            let diameter = reveal * maxRadius * 2

            ZStack {
                GreetingScene(dayPart: dayPart)
                    .mask(
                        Circle()
                            .frame(width: max(diameter, 1), height: max(diameter, 1))
                            .position(origin),
                    )
                    .ignoresSafeArea()
                VStack(spacing: 10) {
                    Image("StartLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 140)
                        .opacity(logoOpacity)
                    Text(dayPart.line)
                        .font(.system(size: 25, weight: .medium))
                        .foregroundColor(.white)
                        .shadow(color: .black.opacity(0.25), radius: 7, y: 2)
                        .opacity(lineOpacity)
                        .offset(y: lineOffset)
                    if !letters.isEmpty {
                        HStack(spacing: 0) {
                            ForEach(Array(letters.enumerated()), id: \.offset) { index, letter in
                                Text(String(letter))
                                    .font(.system(size: 48, weight: .heavy))
                                    .foregroundColor(.white)
                                    .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
                                    .opacity(index < lettersShown ? 1 : 0)
                                    .offset(y: index < lettersShown ? 0 : 44)
                            }
                        }
                        .animation(.easeOut(duration: 0.35), value: lettersShown)
                    }
                }
                .padding(24)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .onTapGesture { onFinished() }
            .opacity(exitOpacity)
            .offset(y: exitOffset)
        }
        .ignoresSafeArea()
        .task { await play() }
    }

    private func play() async {
        if let name {
            // Имя из договора показываем с «!», как в референсе.
            letters = "\(name)!"
        }
        try? await Task.sleep(nanoseconds: 100_000_000)
        withAnimation(.easeInOut(duration: 0.7)) { reveal = 1 }
        try? await Task.sleep(nanoseconds: 700_000_000)
        withAnimation(.easeOut(duration: 0.5)) { logoOpacity = 1 }
        withAnimation(.easeInOut(duration: 0.5)) {
            lineOpacity = 1
            lineOffset = 0
        }
        let count = letters.count
        if count > 0 {
            for index in 0...count {
                lettersShown = index
                try? await Task.sleep(nanoseconds: 70_000_000)
            }
            try? await Task.sleep(nanoseconds: 480_000_000)
        }
        try? await Task.sleep(nanoseconds: 1_300_000_000)
        withAnimation(.easeIn(duration: 0.6)) {
            exitOpacity = 0
            exitOffset = -140
        }
        try? await Task.sleep(nanoseconds: 620_000_000)
        onFinished()
    }
}

/** Сцена-фон приветствия: рассвет с дюнами, день с облаками или звёздная ночь. */
struct GreetingScene: View {
    let dayPart: DayPart

    var body: some View {
        ZStack {
            backgroundGradient
            switch dayPart {
            case .morning: MorningOverlay()
            case .day: DayOverlay()
            case .evening: EveningOverlay()
            }
        }
        .ignoresSafeArea()
    }

    private var backgroundGradient: some View {
        LinearGradient(
            colors: gradientColors,
            startPoint: .top,
            endPoint: .bottom,
        )
        .ignoresSafeArea()
    }

    private var gradientColors: [Color] {
        switch dayPart {
        case .morning:
            return [
                Color(red: 0, green: 0.627, blue: 0.878),
                Color(red: 0.302, green: 0.722, blue: 0.902),
                Color(red: 0.725, green: 0.812, blue: 0.878),
                Color(red: 0.941, green: 0.902, blue: 0.871),
            ]
        case .day:
            return [
                Color(red: 0, green: 0.565, blue: 0.8),
                Color(red: 0, green: 0.627, blue: 0.878),
                Color(red: 0.435, green: 0.796, blue: 0.941),
            ]
        case .evening:
            return [
                Color(red: 0.043, green: 0.145, blue: 0.271),
                Color(red: 0.071, green: 0.243, blue: 0.42),
                Color(red: 0.118, green: 0.435, blue: 0.659),
            ]
        }
    }
}

/// Утро: солнце над дюнами.
private struct MorningOverlay: View {
    var body: some View {
        ZStack {
            GeometryReader { geo in
                let sun = CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.74)
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color(red: 1, green: 0.945, blue: 0.839).opacity(0.95),
                                Color(red: 1, green: 0.851, blue: 0.659).opacity(0.5),
                                .clear,
                            ],
                            center: .init(x: 0.5, y: 0.5),
                            startRadius: 0,
                            endRadius: geo.size.height * 0.26,
                        ),
                    )
                    .frame(width: geo.size.height * 0.52, height: geo.size.height * 0.52)
                    .position(sun)
                Circle()
                    .fill(Color(red: 1, green: 0.992, blue: 0.961))
                    .frame(width: geo.size.height * 0.17, height: geo.size.height * 0.17)
                    .position(sun)
                // Дюны
                DunesShape()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.969, green: 0.788, blue: 0.65).opacity(0.9),
                                Color(red: 0.949, green: 0.71, blue: 0.561),
                            ],
                            startPoint: .top,
                            endPoint: .bottom,
                        ),
                    )
                    .frame(height: geo.size.height * 0.28)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                DunesShape(flip: true)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.914, green: 0.663, blue: 0.522),
                                Color(red: 0.851, green: 0.584, blue: 0.435),
                            ],
                            startPoint: .top,
                            endPoint: .bottom,
                        ),
                    )
                    .frame(height: geo.size.height * 0.16)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .ignoresSafeArea()
    }
}

private struct DunesShape: Shape {
    var flip = false

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let h = rect.height
        if flip {
            path.move(to: CGPoint(x: 0, y: h * 0.55))
            path.addCurve(
                to: CGPoint(x: rect.width, y: h * 0.25),
                control1: CGPoint(x: rect.width * 0.3, y: h * 0.05),
                control2: CGPoint(x: rect.width * 0.6, y: h * 0.6),
            )
        } else {
            path.move(to: CGPoint(x: 0, y: h * 0.45))
            path.addCurve(
                to: CGPoint(x: rect.width, y: h * 0.15),
                control1: CGPoint(x: rect.width * 0.25, y: -h * 0.2),
                control2: CGPoint(x: rect.width * 0.55, y: h * 0.55),
            )
        }
        path.addLine(to: CGPoint(x: rect.width, y: h))
        path.addLine(to: CGPoint(x: 0, y: h))
        path.closeSubpath()
        return path
    }
}

/// День: светило вверху справа и облака.
private struct DayOverlay: View {
    var body: some View {
        GeometryReader { geo in
            let glow = CGPoint(x: geo.size.width * 0.78, y: geo.size.height * 0.2)
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color(red: 1, green: 0.969, blue: 0.839).opacity(0.65),
                                .clear,
                            ],
                            center: .init(x: 0.5, y: 0.5),
                            startRadius: 0,
                            endRadius: geo.size.height * 0.18,
                        ),
                    )
                    .frame(width: geo.size.height * 0.36, height: geo.size.height * 0.36)
                    .position(glow)
                Circle()
                    .fill(Color(red: 1, green: 0.965, blue: 0.816))
                    .frame(width: geo.size.height * 0.1, height: geo.size.height * 0.1)
                    .position(glow)
                Cloud()
                    .frame(width: 120, height: 46)
                    .position(x: geo.size.width * 0.2, y: geo.size.height * 0.3)
                    .opacity(0.85)
                Cloud()
                    .frame(width: 150, height: 56)
                    .position(x: geo.size.width * 0.75, y: geo.size.height * 0.55)
                    .opacity(0.7)
                Cloud()
                    .frame(width: 100, height: 38)
                    .position(x: geo.size.width * 0.45, y: geo.size.height * 0.78)
                    .opacity(0.55)
            }
        }
        .ignoresSafeArea()
    }
}

private struct Cloud: View {
    var body: some View {
        ZStack {
            Ellipse().frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: -10) {
                Circle().frame(width: 34, height: 34)
                Circle().frame(width: 46, height: 46)
                Circle().frame(width: 38, height: 38)
            }
        }
        .foregroundColor(.white)
    }
}

/// Вечер: звёзды и полумесяц.
private struct EveningOverlay: View {
    var body: some View {
        GeometryReader { geo in
            let moon = CGPoint(x: geo.size.width * 0.75, y: geo.size.height * 0.22)
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color(red: 1, green: 0.957, blue: 0.816).opacity(0.4),
                                .clear,
                            ],
                            center: .init(x: 0.5, y: 0.5),
                            startRadius: 0,
                            endRadius: geo.size.height * 0.16,
                        ),
                    )
                    .frame(width: geo.size.height * 0.32, height: geo.size.height * 0.32)
                    .position(moon)
                // Полумесяц: рисуем круг луны, затем «вытираем» смещённый
                // круг (clear-блендом) — сквозь вырез виден градиент неба.
                Canvas { context, size in
                    let radius = size.height * 0.05
                    context.fill(
                        Path(ellipseIn: CGRect(
                            x: moon.x - radius,
                            y: moon.y - radius,
                            width: radius * 2,
                            height: radius * 2,
                        )),
                        with: .color(Color(red: 1, green: 0.953, blue: 0.812)),
                    )
                    let cut = Path(
                        ellipseIn: CGRect(
                            x: moon.x + radius * 0.62 - radius * 0.92,
                            y: moon.y - radius * 0.36 - radius * 0.92,
                            width: radius * 1.84,
                            height: radius * 1.84,
                        ),
                    )
                    context.blendMode = .clear
                    context.fill(cut, with: .color(.black))
                }
                .frame(width: geo.size.width, height: geo.size.height)
                ForEach(0..<24, id: \.self) { index in
                    let seed = Double((index * 137) % 100) / 100
                    let seed2 = Double((index * 61) % 100) / 100
                    Circle()
                        .fill(Color.white.opacity(0.45 + 0.55 * seed2))
                        .frame(width: 2.2 + seed * 1.6, height: 2.2 + seed * 1.6)
                        .position(
                            x: geo.size.width * (0.05 + seed * 0.9),
                            y: geo.size.height * (0.05 + seed2 * 0.85),
                        )
                }
            }
        }
        .ignoresSafeArea()
    }
}
