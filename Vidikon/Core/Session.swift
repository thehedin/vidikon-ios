import Foundation

/**
 * Асинхронный мьютекс: actor реентерабелен, поэтому очередь ожидающих держим
 * явно. Нужен, чтобы два входа не перемешали cookie одного клиента.
 */
actor AsyncMutex {
    private var locked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func lock() async {
        if !locked {
            locked = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func unlock() {
        if waiters.isEmpty {
            locked = false
        } else {
            // Владение сразу переходит следующему ожидающему: locked остаётся true.
            waiters.removeFirst().resume()
        }
    }
}

/**
 * Повторный вход привязан к клиенту и поколению сессии.
 *
 * Словарь inFlight выбран вместо сброса gate при смене клиента: старый запрос
 * может ещё ждать свой вход, пока новый профиль уже логинится. Сброс оборвал бы
 * single-flight старого клиента или заставил бы новый ждать чужой результат.
 * Очередь ожидающих с проверкой ключа дала бы то же разделение, но отмена
 * через CheckedContinuation легко пропускает ожидающего в критическую секцию
 * после unlock. Здесь ожидающие только присоединяются к Task своего ключа.
 */
actor SessionGate {
    /// Ключ полёта: один и тот же объект клиента может вернуться после
    /// skipPasswordChange, поэтому одного ObjectIdentifier недостаточно.
    private struct FlightKey: Hashable {
        var client: ObjectIdentifier
        var generation: Int
    }

    private struct Flight {
        /// У Task нет ссылочной идентичности: чистим запись только по своему id.
        var id: UUID
        var task: Task<Void, Error>
    }

    private var flights: [FlightKey: Flight] = [:]
    /// Успешный повторный вход этой волны: запоздавший SessionExpired
    /// запроса, начатого до входа, не должен логиниться второй раз и
    /// стирать уже восстановленную сессию через clearSession.
    private var lastSuccessAt: [FlightKey: Date] = [:]
    /// Текущие клиент и поколение модели. Пока bind не вызывали, gate
    /// ведёт себя как раньше: тесты без модели не инвалидируют чужие полёты.
    private var boundClient: ObjectIdentifier?
    private var boundGeneration: Int?

    /// Единственный повторный вход на пару (клиент, поколение).
    /// Параллельные читатели того же ключа ждут тот же Task, а не логинятся
    /// поверх друг друга. Чужой клиент или другое поколение запускают свой вход.
    /// `enteredAt` сохраняем для совместимости сигнатуры, но не используем:
    /// старое сравнение `lastReauthAt > enteredAt` почти всегда ложно и позволяло
    /// параллельные входы.
    func reauthenticate(
        enteredAt: Date = Date(),
        client: AnyObject,
        generation: Int,
        login: String?,
        password: String?,
        // Замыкание пишет @MainActor-состояние: исполнять его нужно на главном
        // акторе, а не в изоляции gate.
        perform: @escaping @MainActor () async throws -> LoginResult
    ) async throws {
        let trimmed = login?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty || (password ?? "").isEmpty {
            throw SessionExpiredError()
        }
        let key = FlightKey(client: ObjectIdentifier(client), generation: generation)
        if isStale(key) {
            throw CabinetFailure(message: "Сессия восстановлена. Повторите действие.")
        }
        if let existing = flights[key] {
            try await join(existing.task)
            return
        }
        // Тот же клиент уже логинится другим поколением.
        if let other = flights.first(where: { $0.key.client == key.client }) {
            if isBound && isStale(other.key) {
                // Старое поколение дожимаем, затем логинимся уже текущей парой.
                await joinAllowingCancel(other.value.task)
                if isStale(key) {
                    throw CabinetFailure(message: "Сессия восстановлена. Повторите действие.")
                }
                if let existing = flights[key] {
                    try await join(existing.task)
                    return
                }
            } else {
                // Без bind второй вход не стартуем: иначе cookie одного клиента смешаются.
                try await join(other.value.task)
                return
            }
        }
        // Запрос начался до уже завершённого успешного входа той же волны:
        // сессия восстановлена, второй login с clearSession не нужен.
        if let successAt = lastSuccessAt[key], successAt >= enteredAt {
            return
        }
        let id = UUID()
        // Task наследует актор gate, но perform помечен @MainActor и на время
        // входа отпускает gate: иначе запись UI-состояния встала бы в дедлок.
        // Словарь заполняем до первого await, поэтому второй читатель того же
        // ключа увидит уже готовый полёт.
        let task = Task<Void, Error> {
            do {
                try Task.checkCancellation()
                // Сетевой сбой повторного входа пробрасывается вызывающему как обычная
                // ошибка: «выкидывать» пользователя на экран входа из-за плохой связи
                // нельзя. Сессию закрывает только отказ кабинета по паре (.failure).
                switch try await perform() {
                case .success:
                    break
                case .passwordChangeRequired(let token, let form):
                    throw PasswordChangeRequiredError(pendingToken: token, form: form)
                case .failure:
                    throw SessionExpiredError()
                }
                try Task.checkCancellation()
                await self.markSuccess(key: key)
                await self.finish(key: key, id: id)
            } catch {
                // Запись снимаем и при ошибке, и при отмене владельца: иначе
                // словарь копил бы завершённые полёты, а следующий вход
                // присоединялся бы к уже проваленному Task.
                await self.finish(key: key, id: id)
                throw error
            }
        }
        flights[key] = Flight(id: id, task: task)
        do {
            try await join(task)
        } catch is CancellationError {
            if isStale(key) {
                throw CabinetFailure(message: "Сессия восстановлена. Повторите действие.")
            }
            throw CancellationError()
        }
    }

    /// Модель сменила клиента или поколение: чужие полёты больше не должны
    /// публиковать вход и не должны заставлять новый ключ ждать старый результат.
    func bind(client: AnyObject, generation: Int) {
        boundClient = ObjectIdentifier(client)
        boundGeneration = generation
        lastSuccessAt = lastSuccessAt.filter { item in
            item.key.client == boundClient && item.key.generation == boundGeneration
        }
        for (key, flight) in flights where isStale(key) {
            flight.task.cancel()
        }
    }

    /// Ожидание общего Task. Отмена ожидающего не отменяет вход и не даёт
    /// продолжить работу так, будто повторный вход для него состоялся.
    private func join(_ task: Task<Void, Error>) async throws {
        try Task.checkCancellation()
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            // Общий повторный вход не отменяем: его ещё ждут другие читатели
            // того же клиента. Сам ожидающий после пробуждения проверит отмену.
        }
        try Task.checkCancellation()
    }

    /// Ожидание устаревшего полёта после bind: его отмена не должна оборвать
    /// уже актуальный повторный вход нового поколения.
    private func joinAllowingCancel(_ task: Task<Void, Error>) async {
        _ = await task.result
    }

    private var isBound: Bool {
        boundClient != nil && boundGeneration != nil
    }

    private func isStale(_ key: FlightKey) -> Bool {
        guard let boundClient, let boundGeneration else { return false }
        return key.client != boundClient || key.generation != boundGeneration
    }

    private func finish(key: FlightKey, id: UUID) {
        if flights[key]?.id == id {
            flights[key] = nil
        }
    }

    private func markSuccess(key: FlightKey) {
        lastSuccessAt[key] = Date()
        lastSuccessAt = lastSuccessAt.filter { item in
            item.key.client != key.client || item.key.generation == key.generation
        }
    }
}

/// После повторного открытия формы входа кабинет должен показать именно её.
/// Иначе POST логина мог бы принять уже открытый чужой кабинет за успешный вход.
func reloginShowsLoginForm(_ page: CabinetPage) -> Bool {
    looksLikeLogin(page)
}
