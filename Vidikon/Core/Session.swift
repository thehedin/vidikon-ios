import Foundation

actor SessionGate {
    private var lastReauthAt = Date.distantPast

    func reauthenticate(
        enteredAt: Date = Date(),
        login: String?,
        password: String?,
        perform: () async throws -> LoginResult
    ) async throws {
        let trimmed = login?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty || (password ?? "").isEmpty {
            throw SessionExpiredError()
        }
        if lastReauthAt > enteredAt { return }
        // Сетевой сбой повторного входа пробрасывается вызывающему как обычная
        // ошибка: «выкидывать» пользователя на экран входа из-за плохой связи
        // нельзя. Сессию закрывает только отказ кабинета по паре (.failure).
        switch try await perform() {
        case .success:
            lastReauthAt = Date()
        case .passwordChangeRequired(let token, let form):
            lastReauthAt = .distantPast
            throw PasswordChangeRequiredError(pendingToken: token, form: form)
        case .failure:
            lastReauthAt = .distantPast
            throw SessionExpiredError()
        }
    }
}
