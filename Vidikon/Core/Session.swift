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

actor SessionGate {
    private var inFlight: Task<Void, Error>?

    /// Единственный повторный вход на текущую сессию.
    /// Параллельные читатели ждут тот же Task, а не логинятся поверх друг друга.
    /// `enteredAt` сохраняем для совместимости сигнатуры, но не используем:
    /// старое сравнение `lastReauthAt > enteredAt` почти всегда ложно и позволяло
    /// параллельные входы.
    func reauthenticate(
        enteredAt: Date = Date(),
        login: String?,
        password: String?,
        // Замыкание пишет @MainActor-состояние: исполнять его нужно на главном
        // акторе, а не в изоляции gate.
        perform: @escaping @MainActor () async throws -> LoginResult
    ) async throws {
        _ = enteredAt
        let trimmed = login?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty || (password ?? "").isEmpty {
            throw SessionExpiredError()
        }
        if let inFlight {
            try await inFlight.value
            return
        }
        let task = Task<Void, Error> {
            // Сетевой сбой повторного входа пробрасывается вызывающему как обычная
            // ошибка: «выкидывать» пользователя на экран входа из-за плохой связи
            // нельзя. Сессию закрывает только отказ кабинета по паре (.failure).
            switch try await perform() {
            case .success:
                return
            case .passwordChangeRequired(let token, let form):
                throw PasswordChangeRequiredError(pendingToken: token, form: form)
            case .failure:
                throw SessionExpiredError()
            }
        }
        inFlight = task
        // Новый Task может назначить только этот вызов (ожидающие видят уже
        // готовый inFlight и не перезаписывают его), поэтому очистка без
        // сравнения личности: у Task нет ссылочной идентичности.
        defer { inFlight = nil }
        try await task.value
    }
}
