import LocalAuthentication
import SwiftUI

enum VidikonPalette {
    // Палитра повторяет базовую светлую схему Material 3, как в
    // Android-версии (там MaterialTheme используется без переопределений).
    static let canvas = Color(red: 1.0, green: 0.984, blue: 0.996)        // surface #FFFBFE
    static let ink = Color(red: 0.110, green: 0.106, blue: 0.122)         // onSurface #1C1B1F
    static let primary = Color(red: 0.404, green: 0.314, blue: 0.643)     // primary #6750A4
    static let primaryContainer = Color(red: 0.918, green: 0.867, blue: 1.0)      // #EADDFF
    static let onPrimaryContainer = Color(red: 0.129, green: 0.0, blue: 0.365)    // #21005D
    static let secondaryContainer = Color(red: 0.910, green: 0.871, blue: 0.973)  // #E8DEF8
    static let onSecondaryContainer = Color(red: 0.114, green: 0.098, blue: 0.169) // #1D192B
    static let onSurfaceVariant = Color(red: 0.286, green: 0.271, blue: 0.310)    // #49454F
    static let outline = Color(red: 0.475, green: 0.455, blue: 0.494)             // outline #79747E
    static let error = Color(red: 0.702, green: 0.149, blue: 0.118)       // error #B3261E
    static let onErrorContainer = Color(red: 0.255, green: 0.055, blue: 0.043)    // #410E0B
    static let errorFill = Color(red: 0.976, green: 0.871, blue: 0.863)   // errorContainer #F9DEDC
    static let successFill = primaryContainer
    static let card = Color(red: 0.902, green: 0.878, blue: 0.914)        // surfaceContainerHighest #E6E0E9
}

struct VidikonRoot: View {
    @EnvironmentObject private var model: VidikonModel
    @EnvironmentObject private var lock: AppLock

    var body: some View {
        ZStack {
            VidikonPalette.canvas.ignoresSafeArea()
            if !model.state.profilesLoaded {
                ProgressView("Видикон")
            } else if model.state.token == nil && model.state.pendingToken != nil {
                ForcePasswordView()
            } else if model.state.token == nil {
                LoginView()
            } else {
                HomeView()
            }
            if model.security.corrupted {
                CorruptedProtectionView()
            } else if lock.isLocked {
                LockScreen()
            }
        }
        .foregroundStyle(VidikonPalette.ink)
        .tint(VidikonPalette.primary)
        .onAppear { model.initialize() }
        .task(id: model.pendingNotification?.id) {
            guard let request = model.pendingNotification else { return }
            // Тап по уведомлению: ждём снятия замка, завершения навязанной
            // смены пароля, чтения профилей и окончания текущих операций.
            while !Task.isCancelled {
                let ready = !lock.isLocked
                    && model.state.pendingToken == nil
                    && model.state.profilesLoaded
                    && !model.state.loading
                    && !model.state.profileBusy
                if ready { break }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            guard !Task.isCancelled else { return }
            if let profileId = request.profileId {
                // Неизвестный профиль — запрос просто игнорируется.
                if model.state.savedProfiles.contains(where: { $0.id == profileId }) {
                    model.switchProfile(id: profileId)
                }
            }
            model.applyNotificationTab(request.tab)
            model.consumeNotification()
        }
        .onChange(of: model.security.enabled) { enabled in
            if !enabled && !model.security.corrupted { lock.unlock() }
        }
        .onChange(of: model.state.wipeRecovered) { recovered in
            if recovered { model.refreshSecurity() }
        }
    }
}

struct LockScreen: View {
    @EnvironmentObject private var model: VidikonModel
    @EnvironmentObject private var lock: AppLock
    @State private var pin = ""
    @State private var message: String?
    @State private var busy = false
    @State private var confirmWipe = false
    @State private var prompted = false
    @State private var biometricReady = false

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
        .task(id: model.security) {
            // Замок виден и до загрузки настроек безопасности: ждём их в
            // task(id:) — он перезапускается, когда настройки доезжают.
            // Проверяем биометрию в рантайме, как Android (canAuthenticate):
            // настройка могла остаться включённой, а сканер — исчезнуть
            // (биометрия снята в настройках устройства, сбой службы).
            guard model.security.enabled || model.security.corrupted else { return }
            let context = LAContext()
            biometricReady = model.security.biometricEnabled
                && context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
            // Биометрия — вход по умолчанию: запрос показываем сразу при
            // появлении замка, один раз за показ экрана.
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
            busy = false
            pin = ""
            if ok { lock.unlock() } else { message = "Неверный PIN-код" }
        }
    }

    private func tryBiometric() async {
        if await BiometricAuth.evaluate() { lock.unlock() }
    }
}

struct CorruptedProtectionView: View {
    @EnvironmentObject private var model: VidikonModel
    @State private var confirm = false

    var body: some View {
        // При крупном шрифте текст не помещается — экран прокручивается.
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: "lock.fill").font(.system(size: 44)).foregroundStyle(VidikonPalette.error)
                Text("Не удалось прочитать защиту PIN-кодом").font(.title3).multilineTextAlignment(.center)
                Text("Данные на устройстве недоступны без сброса. Сохранённые абоненты и пароли будут удалены.")
                    .multilineTextAlignment(.center)
                Button("Сбросить данные") { confirm = true }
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

struct LoginView: View {
    @EnvironmentObject private var model: VidikonModel
    @State private var login = ""
    @State private var password = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if model.state.savedProfiles.isEmpty {
                    Text("Видикон").font(.largeTitle).frame(maxWidth: .infinity)
                }
                Text("Вход в личный кабинет").font(.title2)
                TextField("Логин", text: $login).textFieldStyle(.roundedBorder).textInputAutocapitalization(.never)
                SecureField("Пароль", text: $password).textFieldStyle(.roundedBorder)
                Button {
                    model.login(login, password: password)
                } label: {
                    Text("Войти").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.state.loading || model.state.wipePending || login.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
                if model.state.loading { ProgressView() }
                if let success = model.state.successMessage { MessageCard(text: success, error: false) }
                if let message = model.state.message { MessageCard(text: message, error: true) }
                if !model.state.savedProfiles.isEmpty {
                    Text("Сохранённые абоненты").font(.headline)
                    ForEach(model.state.savedProfiles, id: \.id) { profile in
                        Button {
                            login = profile.login
                            password = profile.password
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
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
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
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

/// Компактная «чип»-кнопка для шапки и подэкранов («Выйти», «Назад»):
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
