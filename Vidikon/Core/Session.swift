import Foundation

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
        perform: @escaping () async throws -> LoginResult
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
        defer {
            if inFlight === task {
                inFlight = nil
            }
        }
        try await task.value
    }
}
