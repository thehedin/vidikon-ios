import LocalAuthentication
import SwiftUI
import UIKit

struct PaymentFormView: View {
    @EnvironmentObject private var model: VidikonModel
    @State private var sum = ""
    @State private var email = ""

    var body: some View {
        let form = model.state.paymentForm
        let minAmount = form?.minAmount ?? 10
        let parsed = parseMoney(sum)
        let emailTrimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let emailValid = isReceiptEmail(emailTrimmed)
        let canPay = form?.agrmid?.isEmpty == false && parsed != nil && (parsed ?? 0) > 0 && (parsed ?? 0) >= minAmount && emailValid
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if model.state.paymentBusy && form == nil {
                    Text("Загружаем форму оплаты…")
                    ProgressView()
                }
                if form == nil, let message = model.state.paymentMessage, !model.state.paymentBusy {
                    Text(message).foregroundStyle(VidikonPalette.error)
                    Button("Повторить") { model.openPayment(suggested: model.state.paymentSuggestedSum) }
                }
                if let form {
                    ReadOnlyRow(label: "Номер договора", value: form.agreement ?? "")
                    Text("Минимальная сумма: \(amountInput(minAmount)) руб.").font(.caption)
                    TextField("Сумма платежа", text: $sum).textFieldStyle(.roundedBorder).keyboardType(.decimalPad)
                    TextField("Email для чека (обязательно)", text: $email)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.emailAddress)
                    if !email.isEmpty && !emailValid {
                        Text("Введите корректный адрес электронной почты").font(.caption).foregroundStyle(VidikonPalette.error)
                    }
                    if let message = model.state.paymentMessage {
                        Text(message).foregroundStyle(model.state.paymentMessageSuccess ? VidikonPalette.primary : VidikonPalette.error)
                    }
                    Button {
                        // Шлюз открывается в нативном окне поверх экрана:
                        // пользователь не покидает приложение.
                        model.submitPayment(sum: sum, email: emailTrimmed)
                    } label: {
                        Text(model.state.paymentBusy ? "Отправка…" : "Оплатить")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canPay || model.state.paymentBusy)
                }
            }
        }
        .onAppear {
            if sum.isEmpty { sum = model.state.paymentSuggestedSum ?? form?.sum ?? "" }
        }
        .onChange(of: model.state.paymentForm) { form in
            // Форма приезжает позже onAppear: подставляем сумму в этот момент
            // (в Android-версии для этого перевыполняется remember).
            if sum.isEmpty, let form {
                sum = model.state.paymentSuggestedSum ?? form.sum ?? ""
            }
        }
    }
}

struct PromisedPaymentView: View {
    @EnvironmentObject private var model: VidikonModel
    @State private var sum = ""

    var body: some View {
        let info = model.state.promisedInfo
        if info == nil {
            VStack {
                if let message = model.state.paymentMessage {
                    Text(message)
                        .foregroundStyle(model.state.paymentMessageSuccess ? VidikonPalette.primary : VidikonPalette.error)
                        .multilineTextAlignment(.center)
                    if !model.state.paymentMessageSuccess && !model.state.paymentBusy {
                        Button("Повторить") { model.openPromised() }
                    }
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let info {
            let min = parseMoney(info.minAmount)
            let max = parseMoney(info.maxAmount)
            let parsed = parseMoney(sum)
            let canPay = parsed != nil && (parsed ?? 0) > 0 && (min == nil || (parsed ?? 0) >= (min ?? 0)) && (max == nil || (parsed ?? 0) <= (max ?? 0))
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ReadOnlyRow(label: "Номер договора", value: info.agreement ?? "")
                    ReadOnlyRow(label: "Срок действия платежа", value: info.validUntil ?? "")
                    ReadOnlyRow(label: "Минимальная сумма платежа", value: info.minAmount ?? "")
                    ReadOnlyRow(label: "Максимальная сумма платежа", value: info.maxAmount ?? "")
                    if let fee = info.fee, fee > 0 {
                        Text("За подключение обещанного платежа будет списана плата: \(String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), fee)) руб.")
                            .font(.caption)
                    }
                    TextField("Сумма", text: $sum).textFieldStyle(.roundedBorder).keyboardType(.decimalPad)
                    if let message = model.state.paymentMessage {
                        Text(message).foregroundStyle(model.state.paymentMessageSuccess ? VidikonPalette.primary : VidikonPalette.error)
                    }
                    Button {
                        model.submitPromised(sum: sum)
                    } label: {
                        Text(model.state.paymentBusy ? "Отправка…" : "Оплатить")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canPay || model.state.paymentBusy || model.state.paymentMessageSuccess)
                }
            }
            .onAppear { if sum.isEmpty { sum = info.recommendedAmount ?? "" } }
        }
    }
}

/// Поле даты в стиле Android-версии: рамка, подпись и иконка календаря.
/// Тап открывает лист с графическим календарём и кнопками «ОК»/«Отмена»
/// (аналог DatePickerDialog).
struct DateField: View {
    let label: String
    @Binding var date: Date
    @State private var pickerShown = false

    var body: some View {
        Button { pickerShown = true } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(label).font(.caption2).foregroundStyle(VidikonPalette.onSurfaceVariant)
                    Text(isoDayString(date))
                }
                Spacer()
                Image(systemName: "calendar")
                    .foregroundStyle(VidikonPalette.primary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(VidikonPalette.outline, lineWidth: 1)
        )
        .sheet(isPresented: $pickerShown) {
            DateSheet(initial: date) { date = $0 }
        }
        .dismissWhenLocked { pickerShown = false }
    }
}

/// Календарь в листе: черновик даты применяется только по «ОК», «Отмена»
/// закрывает без изменений — как в Android-версии.
private struct DateSheet: View {
    let initial: Date
    let onDone: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Date

    init(initial: Date, onDone: @escaping (Date) -> Void) {
        self.initial = initial
        self.onDone = onDone
        _draft = State(initialValue: initial)
    }

    var body: some View {
        VStack(spacing: 16) {
            DatePicker("", selection: $draft, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
            HStack(spacing: 12) {
                Spacer()
                Button("ОК") {
                    onDone(draft)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                Button("Отмена", role: .cancel) { dismiss() }
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
        .presentationDetents([.medium, .large])
    }
}

struct PaymentHistoryView: View {
    @EnvironmentObject private var model: VidikonModel
    @State private var from = Date()
    @State private var to = Date()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                // Карточка периода — как в Android-версии: заголовок, два поля
                // дат рядом и кнопка «Показать» на всю ширину.
                VStack(alignment: .leading, spacing: 8) {
                    Text("Период истории").font(.subheadline.weight(.semibold))
                    HStack(spacing: 8) {
                        // Оба поля заполняют свои половины: «От» прижат к
                        // левому краю карточки, «До» — к правому, как в
                        // Android-версии (OutlinedTextField с weight 1f).
                        DateField(label: "От", date: $from)
                            .frame(maxWidth: .infinity)
                        DateField(label: "До", date: $to)
                            .frame(maxWidth: .infinity)
                    }
                    Button {
                        model.setPeriod(from: CabinetUIState.isoDate(from), to: CabinetUIState.isoDate(to))
                    } label: {
                        Text("Показать").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!historyPeriodValid(from: CabinetUIState.isoDate(from), to: CabinetUIState.isoDate(to)))
                }
                .padding(12)
                .background(VidikonPalette.card)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                Text(invoiceMonthLineText(
                    label: invoiceReceivedPaymentsLabel,
                    value: model.state.invoiceMonthTotals?.received
                ))
                .font(.body)
                Text(invoiceMonthLineText(
                    label: invoiceCurrentSpendLabel,
                    value: model.state.invoiceMonthTotals?.spent
                ))
                .font(.body)
                if model.state.invoiceMonthTotalsBusy && model.state.invoiceMonthTotals == nil {
                    ProgressView()
                }
                Text("История платежей").font(.subheadline.weight(.semibold))
                if model.state.payments.isEmpty { Text("Платежей не найдено").font(.caption) }
                ForEach(Array(model.state.payments.enumerated()), id: \.offset) { _, payment in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(payment.date ?? "") — \(payment.amount ?? "")").font(.body.weight(.medium))
                        Text(payment.status ?? "").font(.caption)
                        if let method = payment.method { Text(method).font(.caption) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(VidikonPalette.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                Text("История обещанных платежей").font(.subheadline.weight(.semibold))
                if model.state.promisedPayments.isEmpty { Text("Обещанных платежей не найдено").font(.caption) }
                ForEach(Array(model.state.promisedPayments.enumerated()), id: \.offset) { _, payment in
                    VStack(alignment: .leading) {
                        Text("\(payment.date ?? "") — \(payment.amount ?? "")").font(.body.weight(.medium))
                        if let until = payment.validUntil { Text("Действует до: \(until)").font(.caption) }
                        if let fee = payment.fee { Text("Комиссия: \(fee)").font(.caption) }
                        if let who = payment.operatorName { Text("Кто оформил: \(who)").font(.caption) }
                        if let status = payment.status { Text("Статус: \(status)").font(.caption) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(VidikonPalette.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .onAppear {
            from = dateFromIsoDay(model.state.periodFrom) ?? from
            to = dateFromIsoDay(model.state.periodTo) ?? to
            if model.state.invoiceMonthTotals == nil {
                model.loadInvoiceMonthTotals()
            }
        }
    }
}

/// Ширина колонки «Договор:» / «Период:», чтобы учётка начиналась у левой стрелки.
private let spendingLeadingColumnWidth: CGFloat = 88
/// Как 12.dp у Android IconButton: левый край учётки совпадает с видимой стрелкой.
private let spendingArrowVisualInset: CGFloat = 12
private let spendingArrowHitSize: CGFloat = 44

struct SpendingView: View {
    @EnvironmentObject private var model: VidikonModel

    var body: some View {
        let form = model.state.spendingForm
        let monthIndex = model.state.spendingMonth - 1
        let monthName = cabinetMonthNames.indices.contains(monthIndex)
            ? cabinetMonthNames[monthIndex]
            : String(model.state.spendingMonth)
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if form == nil, let message = model.state.spendingMessage, !model.state.spendingBusy {
                    Text(message).foregroundStyle(VidikonPalette.error)
                    Button("Повторить") { model.openSpending() }
                        .buttonStyle(.borderedProminent)
                }
                if let form {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 8) {
                            ForEach(Array(spendingIdentityFields(form).enumerated()), id: \.offset) { index, field in
                                let isAccount = index == 1
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(field.label).font(.subheadline.weight(.semibold))
                                    Text(field.value.isEmpty ? " " : field.value)
                                        .font(.body)
                                        .lineLimit(1)
                                        .fixedSize(horizontal: isAccount, vertical: false)
                                }
                                .frame(
                                    width: isAccount ? nil : spendingLeadingColumnWidth,
                                    alignment: .leading
                                )
                                .padding(.leading, isAccount ? spendingArrowVisualInset : 0)
                            }
                            Spacer(minLength: 0)
                        }
                        HStack(alignment: .center, spacing: 8) {
                            Text(spendingPeriodLabel)
                                .font(.subheadline.weight(.semibold))
                                .frame(width: spendingLeadingColumnWidth, alignment: .leading)
                            // Стрелки стоят вокруг месяца, как на Android: правая
                            // не уезжает к краю карточки.
                            HStack(alignment: .center, spacing: 4) {
                                Button {
                                    model.shiftSpendingMonth(-1)
                                } label: {
                                    Image(systemName: "chevron.left")
                                        .frame(width: spendingArrowHitSize, height: spendingArrowHitSize)
                                }
                                .buttonStyle(.plain)
                                .disabled(model.state.spendingBusy)
                                .accessibilityLabel("Предыдущий месяц")
                                Text(monthName)
                                    .font(.body)
                                    .allowsHitTesting(false)
                                Text(String(model.state.spendingYear))
                                    .font(.body)
                                    .allowsHitTesting(false)
                                Button {
                                    model.shiftSpendingMonth(1)
                                } label: {
                                    Image(systemName: "chevron.right")
                                        .frame(width: spendingArrowHitSize, height: spendingArrowHitSize)
                                }
                                .buttonStyle(.plain)
                                .disabled(model.state.spendingBusy)
                                .accessibilityLabel("Следующий месяц")
                            }
                            Spacer(minLength: 0)
                        }
                        Button {
                            model.applySpending()
                        } label: {
                            Text(spendingApplyLabel)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.state.spendingBusy)
                    }
                    .padding(12)
                    .background(VidikonPalette.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                if model.state.spendingBusy {
                    ProgressView()
                }
                if form != nil, let message = model.state.spendingMessage {
                    Text(message).foregroundStyle(VidikonPalette.error)
                }
                if model.state.spendingApplied, let result = model.state.spendingResult {
                    ForEach(Array(result.rows.enumerated()), id: \.offset) { _, row in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(spendingTariffHeader)
                                .font(.caption)
                                .foregroundStyle(VidikonPalette.onSurfaceVariant)
                            Text(row.tariff)
                                .font(.body.weight(.semibold))
                            Text(spendingFeeHeader)
                                .font(.caption)
                                .foregroundStyle(VidikonPalette.onSurfaceVariant)
                            Text(row.fee)
                                .font(.body.weight(.semibold))
                            if let excess = row.excess, !excess.isEmpty {
                                Text(spendingExcessHeader)
                                    .font(.caption)
                                    .foregroundStyle(VidikonPalette.onSurfaceVariant)
                                Text(excess)
                                    .font(.body)
                            }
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
}

struct PasswordChangeView: View {
    @EnvironmentObject private var model: VidikonModel
    @State private var current = ""
    @State private var newPassword = ""
    @State private var confirm = ""
    @State private var currentError: String?
    @State private var newError: String?
    @State private var confirmError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if model.state.passwordChangeBusy && model.state.passwordChangeForm == nil { ProgressView() }
                SecureField("Текущий пароль", text: $current).textFieldStyle(.roundedBorder)
                if let currentError { Text(currentError).font(.caption).foregroundStyle(VidikonPalette.error) }
                SecureField("Новый пароль", text: $newPassword).textFieldStyle(.roundedBorder)
                if let newError { Text(newError).font(.caption).foregroundStyle(VidikonPalette.error) }
                SecureField("Подтверждение пароля", text: $confirm).textFieldStyle(.roundedBorder)
                if let confirmError { Text(confirmError).font(.caption).foregroundStyle(VidikonPalette.error) }
                Button {
                    currentError = nil
                    newError = nil
                    confirmError = nil
                    if newPassword.count < 6 { newError = "Пароль не должен быть меньше 6 символов" }
                    else if newPassword != confirm { confirmError = "Пароли не совпадают" }
                    else { model.changePasswordInSession(current: current, newPassword: newPassword, confirm: confirm) }
                } label: {
                    Text("Сменить").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.state.passwordChangeBusy || model.state.passwordChangeForm == nil || current.isEmpty || newPassword.isEmpty || confirm.isEmpty)
                if let message = model.state.passwordChangeMessage {
                    Text(message).foregroundStyle(VidikonPalette.error)
                }
                if model.state.passwordChangeForm == nil, !model.state.passwordChangeBusy, model.state.passwordChangeMessage != nil {
                    Button("Повторить") { model.openPasswordChange() }
                }
            }
        }
    }
}

struct TariffView: View {
    @EnvironmentObject private var model: VidikonModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Если Вы решили изменить тариф, но не знаете какой выбрать — воспользуйтесь ")
                // Каталог тарифов VK-маркета внутри приложения (как на
                // Android-версии): вместо внешнего сайта.
                Button("подбором тарифов") { model.openTariffCatalog() }.buttonStyle(.bordered)
                Text("Смена тарифного плана осуществляется только при наличии технической возможности")
                // Строка как на Android: «звоните» и «измените» в одной строке
                // через «или»; кнопка появляется, только если кабинет подтвердил
                // доступность смены тарифа (step=1 вернул учётные записи).
                HStack(spacing: 6) {
                    Text("Чтобы оставить заявку ")
                    Button("звоните") { VidikonLinks.open("tel:+74912709709") }.buttonStyle(.bordered)
                    if model.state.tariffAvailable == true {
                        Text("или")
                        Button("измените") { model.openTariffList() }.buttonStyle(.bordered)
                    }
                }
            }
        }
        .task { model.checkTariffAvailability() }
    }
}

struct TariffListView: View {
    @EnvironmentObject private var model: VidikonModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if model.state.tariffListBusy && model.state.tariffOptions.isEmpty {
                    Text("Загружаем тарифы…")
                    ProgressView()
                }
                if let message = model.state.tariffListMessage {
                    Text(message).foregroundStyle(VidikonPalette.error)
                    Button("Повторить") { model.openTariffList() }
                        .buttonStyle(.bordered)
                }
                ForEach(model.state.tariffOptions, id: \.tarid) { option in
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.name).font(.headline)
                            if !option.description.isEmpty {
                                Text(option.description).font(.caption).lineLimit(3)
                            }
                            Text(option.fee).font(.caption)
                        }
                        Spacer()
                        Button("Выбрать") { model.selectTariff(option) }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(12)
                    .background(VidikonPalette.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }
}

struct TariffChangeConfirmView: View {
    @EnvironmentObject private var model: VidikonModel
    @State private var date = Date()
    /// Дату по умолчанию ставим один раз — когда форма реально пришла,
    /// а не в onAppear до её загрузки (иначе осталась бы сегодняшняя дата).
    @State private var dateInitialized = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if model.state.tariffChangeBusy && model.state.tariffChangeInfo == nil {
                    Text("Готовим форму смены тарифа…")
                    ProgressView()
                } else if model.state.tariffChangeInfo == nil, let message = model.state.tariffChangeMessage {
                    // Ошибка загрузки: раньше сообщение было спрятано внутри
                    // `if let info` и экран оставался пустым.
                    Text(message).foregroundStyle(VidikonPalette.error)
                }
                if let info = model.state.tariffChangeInfo {
                    Text("Внимание! Смена тарифного плана разрешена не ранее 1-го числа следующего календарного месяца после последней запланированной смены тарифа!")
                        .font(.subheadline.weight(.semibold))
                    ReadOnlyRow(label: "Учётная запись", value: info.account)
                    ReadOnlyRow(label: "Выбранный тарифный план", value: info.tariff)
                    HStack {
                        Text("Дата смены тарифного плана:")
                        Spacer()
                        DatePicker("", selection: $date, in: tariffChangeDateRange(), displayedComponents: .date)
                            .labelsHidden()
                    }
                    if let message = model.state.tariffChangeMessage {
                        Text(message).foregroundStyle(model.state.tariffChangeMessageSuccess ? VidikonPalette.primary : VidikonPalette.error)
                    }
                    Button {
                        model.submitTariffChange(date: CabinetUIState.isoDate(date))
                    } label: {
                        Text("Сменить").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.state.tariffChangeBusy)
                    Button { model.subScreen = nil } label: {
                        Text("Отменить").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.state.tariffChangeBusy)
                }
            }
        }
        .onAppear { applyDefaultDate() }
        .onChange(of: model.state.tariffChangeInfo?.defaultDate) { _ in applyDefaultDate() }
    }

    private func applyDefaultDate() {
        guard !dateInitialized, let info = model.state.tariffChangeInfo else { return }
        let lower = firstOfNextMonth()
        let proposed = dateFromIsoDay(info.defaultDate) ?? lower
        date = clampDate(proposed, notBefore: lower)
        dateInitialized = true
    }

    private func firstOfNextMonth() -> Date {
        tariffChangeMinDate()
    }

}

struct AddProfileView: View {
    @EnvironmentObject private var model: VidikonModel
    @State private var login = ""
    @State private var password = ""
    @State private var submitted = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Логин", text: $login)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .onChange(of: login) { _ in model.clearProfileMessage() }
                SecureField("Пароль", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: password) { _ in model.clearProfileMessage() }
                Button {
                    submitted = true
                    model.addProfile(login: login, password: password)
                } label: {
                    Text("Добавить").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.state.profileBusy || login.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
                if model.state.profileBusy {
                    HStack {
                        ProgressView()
                        Text("Проверяем данные кабинета…").font(.caption)
                    }
                }
                if let message = model.state.profileMessage { MessageCard(text: message, error: true) }
            }
        }
        .onChange(of: model.state.profileBusy) { busy in
            guard submitted, !busy else { return }
            if model.state.profileMessage != nil { submitted = false }
            else { model.subScreen = nil }
        }
    }
}

struct NotificationSettingsView: View {
    @EnvironmentObject private var model: VidikonModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var systemEnabled = false
    @State private var backgroundRefreshAvailable = (UIApplication.shared.backgroundRefreshStatus == .available)

    var body: some View {
        let preferences = model.notificationPreferences
        let masterOn = preferences.master && systemEnabled
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Главный переключатель: контроль слева, подпись справа — как
                // в Android-версии. Подпись переносится сама и не выталкивает
                // переключатель за край экрана.
                HStack(spacing: 8) {
                    Toggle("", isOn: Binding(
                        get: { masterOn },
                        set: { checked in
                            if !checked {
                                var next = preferences
                                next.master = false
                                model.saveNotificationPreferences(next)
                            } else {
                                Task {
                                    let granted = await NotificationPoster.requestPermissionFromUser()
                                    // Отказ системы не затирает уже включённый
                                    // master: иначе повторный запрос из настроек
                                    // выглядел бы как выключенные уведомления.
                                    if granted {
                                        var next = preferences
                                        next.master = true
                                        model.saveNotificationPreferences(next)
                                    } else if notificationMasterDeniedOpensSettings(granted: granted),
                                              let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                                        await UIApplication.shared.open(url)
                                    }
                                    systemEnabled = await NotificationPoster.notificationsAllowed()
                                }
                            }
                        }
                    ))
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityLabel("Получать уведомления")
                    Text("Получать уведомления")
                    Spacer()
                }
                // Подпереключатели с отступом, как у чекбоксов в Android.
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Toggle("", isOn: binding(\.news))
                            .labelsHidden()
                            .fixedSize()
                            .disabled(!masterOn)
                            .accessibilityLabel("Новости")
                        Text("Новости")
                            .foregroundStyle(masterOn ? VidikonPalette.ink : VidikonPalette.onSurfaceVariant)
                        Spacer()
                    }
                    HStack(spacing: 8) {
                        Toggle("", isOn: binding(\.balance))
                            .labelsHidden()
                            .fixedSize()
                            .disabled(!masterOn)
                            .accessibilityLabel("Недостаточно средств на счете")
                        Text("Недостаточно средств на счете")
                            .foregroundStyle(masterOn ? VidikonPalette.ink : VidikonPalette.onSurfaceVariant)
                        Spacer()
                    }
                    HStack(spacing: 8) {
                        Toggle("", isOn: binding(\.payments))
                            .labelsHidden()
                            .fixedSize()
                            .disabled(!masterOn)
                            .accessibilityLabel("Новые платежи")
                        Text("Новые платежи")
                            .foregroundStyle(masterOn ? VidikonPalette.ink : VidikonPalette.onSurfaceVariant)
                        Spacer()
                    }
                }
                .padding(.leading, 32)
                Button {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Text("Проверить уведомления").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 4)
                Text("Если сообщения не приходят, нажмите здесь и подтвердите разрешение в системе").font(.caption)
                if !backgroundRefreshAvailable {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Text("Включите обновление контента").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
                    Text("У вас выключено обновление контента, включите его для получения уведомлений").font(.caption)
                }

            }
        }
        .task {
            systemEnabled = await NotificationPoster.notificationsAllowed()
            backgroundRefreshAvailable = UIApplication.shared.backgroundRefreshStatus == .available
        }
        .onChange(of: scenePhase) { phase in
            // Вернулись из системных настроек: перечитываем разрешение, иначе
            // после запрета экран оставался бы в тупике с выключенным мастером.
            guard phase == .active else { return }
            Task {
                systemEnabled = await NotificationPoster.notificationsAllowed()
                backgroundRefreshAvailable = UIApplication.shared.backgroundRefreshStatus == .available
            }
        }
    }

    private func binding(_ keyPath: WritableKeyPath<NotificationPreferences, Bool>) -> Binding<Bool> {
        Binding(
            get: { model.notificationPreferences[keyPath: keyPath] },
            set: { newValue in
                var next = model.notificationPreferences
                next[keyPath: keyPath] = newValue
                model.saveNotificationPreferences(next)
            }
        )
    }
}

struct VoluntaryBlockView: View {
    @EnvironmentObject private var model: VidikonModel
    @State private var start = voluntaryStartDateRange().lowerBound
    @State private var days = 7
    /// Дату начала ставим один раз — когда форма реально пришла.
    @State private var startInitialized = false

    var body: some View {
        let form = model.state.voluntaryForm
        let startText = cabinetDayString(start)
        let endText = voluntaryEndDate(startText, durationDays: days)
        let allowed = voluntaryStartDateAllowed(startText) && voluntaryDurationAllowed(days)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if model.state.voluntaryBusy && form == nil { ProgressView() }
                if let message = model.state.voluntaryMessage?.nilIfBlank {
                    Text(message).foregroundStyle(model.state.voluntaryCompleted ? VidikonPalette.primary : VidikonPalette.error)
                }
                if form == nil, !model.state.voluntaryBusy, model.state.voluntaryMessage != nil, !model.state.voluntaryCompleted {
                    Button("Повторить") { model.openVoluntary() }
                }
                if let form {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Договор: \(form.agreement ?? form.agrmid ?? "")")
                        Text("Учётная запись: \(form.account ?? form.vgid ?? "")")
                        if let available = form.available?.nilIfBlank { Text("Доступно блокировок: \(available)").font(.caption) }
                        if let period = form.period?.nilIfBlank { Text("Период установки одной блокировки: \(period)").font(.caption) }
                        if let note = form.note?.nilIfBlank { Text(note).font(.caption) }
                    }
                    .padding(12)
                    .background(VidikonPalette.card)
                    // Кабинет принимает начало с завтрашнего дня и не позже
                    // чем через 10 дней: те же границы у датапикера.
                    DatePicker("Начало действия блокировки", selection: $start, in: voluntaryStartDateRange(), displayedComponents: .date)
                    HStack {
                        Text("Период блокировки (дней):")
                        Menu("\(days)") {
                            ForEach(7...31, id: \.self) { value in
                                Button("\(value)") { days = value }
                            }
                        }
                    }
                    Text("Конец действия блокировки: \(endText)")
                    Text("Будет израсходовано: 1 блокировка").font(.caption)
                    Button {
                        model.submitVoluntary(start: startText, end: endText, days: days)
                    } label: {
                        Text("Назначить блокировку").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.state.voluntaryBusy || !allowed)
                    Text("Запланированные блокировки").font(.headline)
                    if form.scheduled.isEmpty { Text("Нет результатов.").font(.caption) }
                    ForEach(Array(form.scheduled.enumerated()), id: \.offset) { _, block in
                        VStack(alignment: .leading) {
                            Text("Учётная запись: \(block.account ?? "")").font(.caption)
                            Text("Действует с: \(block.from ?? "")").font(.caption)
                            Text("Действует по: \(block.to ?? "")").font(.caption)
                            Text("Состояние: \(block.state ?? "")").font(.caption)
                        }
                    }
                }
            }
        }
        .alert("Подтвердить активацию блокировки", isPresented: previewShown) {
            Button("Подтвердить") { model.confirmVoluntary() }.disabled(model.state.voluntaryBusy)
            Button("Отмена", role: .cancel) { model.dismissVoluntaryPreview() }
        } message: {
            if let preview = model.state.voluntaryPreview {
                Text("Договор: \(preview.agreement ?? "")\nУчётная запись: \(preview.account ?? "")\nДействует с: \(preview.from ?? "")\nДействует по: \(preview.to ?? "")")
            }
        }
        .dismissWhenLocked { model.dismissVoluntaryPreview() }
        .onAppear { applyDefaultStart() }
        .onChange(of: model.state.voluntaryForm?.startDate) { _ in applyDefaultStart() }
    }

    private func applyDefaultStart() {
        guard !startInitialized, let form = model.state.voluntaryForm else { return }
        let range = voluntaryStartDateRange()
        var proposed: Date?
        if let raw = form.startDate {
            proposed = dateFromCabinetDay(raw)
        }
        // Кабинет отдаёт свою дату начала; если она вне допустимых границ —
        // клампим, чтобы не отправить заведомо неприемлемый день.
        start = proposed.map { min(max($0, range.lowerBound), range.upperBound) } ?? range.lowerBound
        startInitialized = true
    }

    private var previewShown: Binding<Bool> {
        Binding(
            get: { model.state.voluntaryPreview != nil },
            set: { if !$0 { model.dismissVoluntaryPreview() } }
        )
    }
}

struct PinSettingsView: View {
    @EnvironmentObject private var model: VidikonModel
    @EnvironmentObject private var lock: AppLock
    @State private var dialog: PinDialog?
    @State private var first = ""
    @State private var second = ""
    @State private var current = ""
    @State private var error: String?
    @State private var busy = false
    @State private var storageError = false
    @State private var biometricAvailable = false
    @State private var entry = ""
    @State private var step = 0
    @State private var pinTask: Task<Void, Never>?

    /// Версия для быстрой проверки, какая сборка стоит на устройстве.
    private static var versionLine: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "версия \(version) (\(build))"
    }

    private enum PinDialog: Identifiable {
        case enable, disable, change, newPin, wipe
        var id: String { String(describing: self) }
    }

    var body: some View {
        let settings = model.security
        ZStack {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Тумблер слева, подпись справа: подпись переносится сама и
                // не выталкивает переключатель за край экрана.
                HStack(spacing: 8) {
                    Toggle("", isOn: Binding(
                        get: { settings.enabled },
                        set: { checked in open(checked ? .enable : .disable) }
                    ))
                    .labelsHidden()
                    .fixedSize()
                    .disabled(busy)
                    .accessibilityLabel("PIN-код")
                    Text("PIN-код")
                    Spacer()
                }
                if settings.enabled && biometricAvailable {
                    HStack(spacing: 8) {
                        Toggle("", isOn: Binding(
                            get: { settings.biometricEnabled },
                            set: { enabled in
                                save { PinStore().setBiometricEnabled(enabled) }
                            }
                        ))
                        .labelsHidden()
                        .fixedSize()
                        .disabled(busy)
                        .accessibilityLabel("Вход по Face ID")
                        Text("Вход по Face ID")
                        Spacer()
                    }
                }
                if settings.enabled {
                    Button { open(.change) } label: {
                        Text("Изменить PIN-код").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    Button { open(.wipe) } label: {
                        Text("Забыли PIN-код?").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                }
                if storageError {
                    Text("Не удалось сохранить настройку. Попробуйте ещё раз.")
                        .font(.caption).foregroundStyle(VidikonPalette.error)
                }
                Spacer(minLength: 8)
                Text("Видикон \(Self.versionLine)")
                    .font(.caption2)
                    .foregroundStyle(VidikonPalette.onSurfaceVariant)
            }
            }
            // Затемнение до краёв экрана; тап мимо карточки закрывает диалог.
            if dialog != nil {
                Rectangle()
                    .fill(Color.black.opacity(0.3))
                    .contentShape(Rectangle())
                    .padding(.horizontal, -16)
                    .ignoresSafeArea()
                    .onTapGesture { cancelPinDialog() }
                    .accessibilityLabel("Закрыть")
            }
            if let item = dialog {
                dialogCard(item)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .task(id: item) {
                        // Face ID предлагается первым: при открытии диалога
                        // подтверждения сканер вызывается сам, ввод PIN —
                        // запасной путь (как в Android-версии).
                        guard item == .disable || item == .change,
                              model.security.biometricEnabled,
                              biometricAvailable
                        else { return }
                        if await BiometricAuth.evaluate() { onAuthenticated(item) }
                    }
            }
        }
        .task {
            let context = LAContext()
            biometricAvailable = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        }
    }

    /// Небольшая карточка диалога у низа экрана, не привязанная к краям.
    @ViewBuilder private func dialogCard(_ item: PinDialog) -> some View {
        VStack(spacing: 16) {
            if item == .wipe {
                Text("Забыли PIN-код?").font(.headline)
                Text("Все сохранённые абоненты, пароли и настройки уведомлений будут удалены.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    Button { cancelPinDialog() } label: {
                        Text("Отмена").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    Button { confirm(item) } label: {
                        Text("Удалить всё").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(VidikonPalette.error)
                    .disabled(busy)
                }
            } else {
                Text(dialogTitle(item)).font(.headline)
                PinDots(filled: entry.count)
                if let error {
                    Text(error).font(.caption).foregroundStyle(VidikonPalette.error)
                }
                if (item == .disable || item == .change), model.security.biometricEnabled, biometricAvailable {
                    Button {
                        Task { if await BiometricAuth.evaluate() { onAuthenticated(item) } }
                    } label: {
                        Text("Вход по Face ID").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                }
                // Своё цифровое поле: клавиатура устройства не вызывается,
                // четыре цифры подтверждаются сами, без кнопки.
                PinPad { appendDigit($0) } onDelete: { deleteDigit() }
                // Единственная кнопка, по центру.
                Button("Отмена") { cancelPinDialog() }
                    .buttonStyle(.bordered)
            }
        }
        .padding(20)
        .frame(maxWidth: 340)
        .background(
            RoundedRectangle(cornerRadius: 24)
                .fill(VidikonPalette.canvas)
                .shadow(color: Color.black.opacity(0.25), radius: 18, y: 6)
        )
    }

    private func confirm(_ item: PinDialog) {
        switch item {
        case .enable, .newPin:
            if !PinStore.isValidPin(first) { error = "Введите четыре цифры" }
            else if first != second {
                error = "PIN-код не совпадает"
                // Иначе подтверждение остаётся заполненным и ввод новых
                // цифр блокируется до ручного удаления.
                second = ""
                entry = ""
            }
            else {
                let pin = first
                dialog = nil
                save { item == .enable ? PinStore().enable(pin: pin) : PinStore().setPin(pin) }
            }
        case .disable, .change:
            if busy { return }
            busy = true
            let code = current
            pinTask?.cancel()
            pinTask = Task {
                // PBKDF2 на 120 000 итераций не должен подвешивать UI.
                let ok = await Task.detached { PinStore().verify(pin: code) }.value
                let wait = await Task.detached { PinStore().lockoutRemaining() }.value
                guard pinDialogResultApplies(cancelled: Task.isCancelled) else { return }
                busy = false
                if ok {
                    onAuthenticated(item)
                } else {
                    // Введённые цифры после ошибки не должны оставаться в поле.
                    current = ""
                    entry = ""
                    if wait > 0 {
                        error = "Слишком много попыток. Повторите через \(Int(wait.rounded(.up))) с"
                    } else {
                        error = "Неверный PIN-код"
                    }
                }
            }
        case .wipe:
            dialog = nil
            model.wipeAll()
            lock.unlock()
        }
    }

    private func onAuthenticated(_ item: PinDialog) {
        if item == .disable {
            dialog = nil
            save { PinStore().disable() }
        } else {
            first = ""
            second = ""
            entry = ""
            step = 0
            error = nil
            dialog = .newPin
        }
    }

    private func save(_ block: @escaping () -> Bool) {
        if busy { return }
        busy = true
        // Запись настройки и PBKDF2 при установке PIN — вне главного потока.
        Task {
            let saved = await Task.detached { block() }.value
            storageError = !saved
            model.refreshSecurity()
            busy = false
        }
    }

    private func cancelPinDialog() {
        pinTask?.cancel()
        pinTask = nil
        busy = false
        dialog = nil
    }

    private func open(_ item: PinDialog) {
        pinTask?.cancel()
        dialog = item
        entry = ""
        step = 0
        error = nil
        busy = false
        first = ""
        second = ""
        current = ""
    }

    private func dialogTitle(_ item: PinDialog) -> String {
        switch item {
        case .enable: return step == 0 ? "Задайте PIN-код" : "Повторите PIN-код"
        case .newPin: return step == 0 ? "Новый PIN-код" : "Повторите PIN-код"
        case .change: return "Введите текущий PIN-код"
        case .disable: return "Отключить PIN-код"
        case .wipe: return "Забыли PIN-код?"
        }
    }

    private func appendDigit(_ digit: String) {
        guard entry.count < 4, !busy else { return }
        error = nil
        entry.append(digit)
        // Четыре цифры — подтверждение без кнопки, как на экране блокировки.
        if entry.count == 4, let item = dialog {
            switch item {
            case .enable, .newPin:
                if step == 0 {
                    first = entry
                    entry = ""
                    step = 1
                } else {
                    second = entry
                    confirm(item)
                }
            case .disable, .change:
                current = entry
                confirm(item)
            case .wipe:
                break
            }
        }
    }

    private func deleteDigit() {
        guard !entry.isEmpty else { return }
        entry.removeLast()
        error = nil
    }
}

/// Своё цифровое поле ввода PIN: точки и клавиатура как на экране
/// блокировки, системная клавиатура устройства не вызывается.
private struct PinPad: View {
    var onDigit: (String) -> Void
    var onDelete: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            ForEach([["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]], id: \.self) { row in
                HStack(spacing: 20) {
                    ForEach(row, id: \.self) { digit in
                        PinKey(title: digit, enabled: true) { onDigit(digit) }
                    }
                }
            }
            HStack(spacing: 20) {
                Color.clear.frame(width: 72, height: 72)
                PinKey(title: "0", enabled: true) { onDigit("0") }
                Button(action: onDelete) {
                    Image(systemName: "delete.left")
                        .font(.title3)
                        .frame(width: 72, height: 72)
                        .background(Circle().fill(VidikonPalette.card))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct ReadOnlyRow: View {
    var label: String
    var value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value.isEmpty ? " " : value)
        }
    }
}

func tariffChangeMinDate(now: Date = Date(), calendar input: Calendar = CabinetUIState.cabinetCalendar()) -> Date {
    let calendar = input
    let today = calendar.startOfDay(for: now)
    var components = calendar.dateComponents([.year, .month], from: today)
    components.month = (components.month ?? 1) + 1
    components.day = 1
    return calendar.date(from: components) ?? today
}

func tariffChangeDateRange(now: Date = Date(), calendar: Calendar = CabinetUIState.cabinetCalendar()) -> PartialRangeFrom<Date> {
    tariffChangeMinDate(now: now, calendar: calendar)...
}

func clampDate(_ date: Date, notBefore lower: Date) -> Date {
    date < lower ? lower : date
}

func isReceiptEmail(_ value: String) -> Bool {
    value.range(
        of: #"^[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}$"#,
        options: [.regularExpression, .caseInsensitive]
    ) != nil
}
