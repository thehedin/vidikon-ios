import Foundation

actor SessionGate {
    private var lastReauthAt = Date.distantPast

    func reauthenticate(
        enteredAt: Date = Date(),
        login: String?,
        password: String?,
        perform: () async -> LoginResult
    ) async throws {
        let trimmed = login?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty || (password ?? "").isEmpty {
            throw SessionExpiredError()
        }
        if lastReauthAt > enteredAt { return }
        switch await perform() {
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

func readSession<T>(
    _ block: () async throws -> T,
    reauth: () async throws -> Void
) async throws -> T {
    do {
        return try await block()
    } catch is SessionExpiredError {
        try await reauth()
        return try await block()
    }
}

final class LoadGate {
    private var generation = 0

    func begin() -> Int {
        generation += 1
        return generation
    }

    func isCurrent(_ token: Int) -> Bool {
        token == generation
    }
}

/// Флаги занятости и одно поколение загрузки. Повторный вход сериализован SessionGate.
final class VidikonSession {
    private(set) var loading = false
    private(set) var paymentBusy = false
    private(set) var passwordChangeBusy = false
    private(set) var voluntaryBusy = false
    private(set) var profileBusy = false
    private(set) var wipePending = false
    let loads = LoadGate()
    let gate = SessionGate()
    var credentials: SessionCredentials?

    var isBusy: Bool {
        loading || paymentBusy || passwordChangeBusy || voluntaryBusy || profileBusy
    }

    func beginLogin() -> Bool {
        if loading || profileBusy || wipePending { return false }
        loading = true
        return true
    }

    func resetOperationFlags() {
        _ = loads.begin()
        loading = false
        paymentBusy = false
        passwordChangeBusy = false
        voluntaryBusy = false
    }

    var descriptionHidesPassword: Bool {
        credentials?.description.contains("password=<hidden>") == true
            && credentials?.description.contains(credentials?.password ?? "\u{0}") != true
    }
}
