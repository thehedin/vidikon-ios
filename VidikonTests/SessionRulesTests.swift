import XCTest
@testable import Vidikon

final class SessionRulesTests: XCTestCase {
    func testFailureWithoutPasswordChangeRestoresToken() {
        XCTAssertTrue(shouldRestorePendingChange(.failure(
            message: "Не удалось подтвердить смену пароля: нет связи с кабинетом",
            passwordChanged: false
        )))
    }

    func testFailureWithPasswordChangeDoesNotRestoreToken() {
        XCTAssertFalse(shouldRestorePendingChange(.failure(
            message: "Пароль изменён, но кабинет требует сменить его ещё раз.",
            passwordChanged: true
        )))
    }

    func testSuccessDoesNotRestoreToken() {
        XCTAssertFalse(shouldRestorePendingChange(.success(token: "t", balance: nil, accounts: [])))
    }

    func testPasswordChangeRequiredDoesNotRestoreToken() {
        XCTAssertFalse(shouldRestorePendingChange(.passwordChangeRequired(pendingToken: "next", form: nil)))
    }

    func testReauthenticateDoesNotTreatPasswordChangeAsExpiry() async {
        let gate = SessionGate()
        let client = CabinetClient()
        do {
            try await gate.reauthenticate(client: client, generation: 1, login: "user", password: "secret") {
                .passwordChangeRequired(pendingToken: "next", form: nil)
            }
            XCTFail("expected password change")
        } catch let error as PasswordChangeRequiredError {
            XCTAssertEqual(error.pendingToken, "next")
        } catch is SessionExpiredError {
            XCTFail("password change is not an expired session")
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    private struct NetworkFailure: Error {}

    /// Сетевой сбой повторного входа доходит до UI как обычная ошибка:
    /// экран входа из-за плохой связи не открывается.
    func testReauthenticatePropagatesNetworkError() async {
        let gate = SessionGate()
        let client = CabinetClient()
        do {
            try await gate.reauthenticate(client: client, generation: 1, login: "user", password: "secret") {
                throw NetworkFailure()
            }
            XCTFail("network error must propagate")
        } catch is SessionExpiredError {
            XCTFail("network error must not end the session")
        } catch is NetworkFailure {
            // Ожидаемо: ошибка проброшена вызывающему.
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    /// Отказ кабинета по сохранённой паре по-прежнему закрывает сессию.
    func testReauthenticateTreatsCredentialsFailureAsExpiry() async {
        let gate = SessionGate()
        let client = CabinetClient()
        do {
            try await gate.reauthenticate(client: client, generation: 1, login: "user", password: "secret") {
                .failure(message: "нет связи с кабинетом", passwordChanged: false)
            }
            XCTFail("credentials failure must end the session")
        } catch is SessionExpiredError {
            // Ожидаемо.
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testWipeOrderAndMarkerMessages() {
        var events: [String] = []
        let actions = WipeActions(
            cancelBackground: { events.append("cancel") },
            markPending: { events.append("mark"); return true },
            restoreAfterMarkFailed: { events.append("restore") },
            clearLegacy: { events.append("legacy"); return true },
            clearProfiles: { events.append("profiles"); return true },
            clearNotifications: { events.append("notifications"); return true },
            cancelDelivered: { events.append("delivered") },
            clearPin: { events.append("pin"); return true },
            clearMarker: { events.append("clear-marker"); return true },
            lock: { body in
                events.append("lock")
                body()
                events.append("unlock")
            }
        )
        XCTAssertEqual(performWipe(actions), .completed)
        XCTAssertEqual(
            events,
            ["mark", "cancel", "legacy", "profiles", "lock", "notifications", "delivered", "unlock", "pin", "clear-marker"]
        )
        XCTAssertEqual(wipeUserMessage(.markFailed), WipeMessage.markFailed)
        XCTAssertEqual(wipeUserMessage(.incomplete), WipeMessage.incomplete)
        var failedEvents: [String] = []
        var failed = actions
        failed.markPending = { failedEvents.append("mark"); return false }
        failed.cancelBackground = { failedEvents.append("cancel") }
        failed.restoreAfterMarkFailed = { failedEvents.append("restore") }
        XCTAssertEqual(performWipe(failed), .markFailed)
        XCTAssertEqual(failedEvents, ["mark", "restore"])
        var pinLast = actions
        pinLast.clearProfiles = { false }
        var pinCalled = false
        pinLast.clearPin = { pinCalled = true; return true }
        XCTAssertEqual(performWipe(pinLast), .incomplete)
        XCTAssertFalse(pinCalled)
    }

    func testProfileCacheIsDiscardedAfterWipeEpoch() {
        XCTAssertTrue(profileLastKnownCacheIsValid(capturedEpoch: 3, currentEpoch: 3, wipePending: false))
        XCTAssertFalse(profileLastKnownCacheIsValid(capturedEpoch: 3, currentEpoch: 3, wipePending: true))
        XCTAssertFalse(profileLastKnownCacheIsValid(capturedEpoch: 3, currentEpoch: 4, wipePending: false))
    }

    /// Замок живёт до выхода: холодный старт ставит замок, разблокировка
    /// снимает, а сам замок никаких сцен-фаз не хранит (повторной блокировки нет).
    func testColdStartDoesNotRelock() {
        let lock = AppLock(pinEnabled: true)
        XCTAssertTrue(lock.isLocked)
        lock.unlock()
        XCTAssertFalse(lock.isLocked)
        lock.unlock()
        XCTAssertFalse(lock.isLocked)
    }

    /// Уход в фон при включённом PIN ставит замок сразу; при выключенном PIN
    /// или повреждённой защите повторной блокировки нет.
    func testBackgroundSceneRelocksOnlyWithHealthyPin() {
        XCTAssertTrue(pinLockShouldEngageOnSceneChange(
            sceneActive: false, pinEnabled: true, corrupted: false
        ))
        XCTAssertFalse(pinLockShouldEngageOnSceneChange(
            sceneActive: true, pinEnabled: true, corrupted: false
        ))
        XCTAssertFalse(pinLockShouldEngageOnSceneChange(
            sceneActive: false, pinEnabled: false, corrupted: false
        ))
        XCTAssertFalse(pinLockShouldEngageOnSceneChange(
            sceneActive: false, pinEnabled: true, corrupted: true
        ))

        let lock = AppLock(pinEnabled: true)
        lock.unlock()
        XCTAssertFalse(lock.isLocked)
        if pinLockShouldEngageOnSceneChange(sceneActive: false, pinEnabled: true, corrupted: false) {
            lock.lock()
        }
        XCTAssertTrue(lock.isLocked)
    }

    /// Два клиента входят одновременно: отказ одного не должен закрыть сессию другого.
    func testTwoClientsReauthenticateIndependently() async {
        let gate = SessionGate()
        let failing = CabinetClient()
        let signingIn = CabinetClient()
        let holdFailure = ReauthHold()
        let failureStarted = expectation(description: "первый клиент начал вход")
        let secondFinished = expectation(description: "второй клиент вошёл, не дожидаясь первого")

        let first = Task {
            try await gate.reauthenticate(client: failing, generation: 1, login: "old", password: "bad") {
                failureStarted.fulfill()
                await holdFailure.wait()
                return .failure(message: "Неверный логин или пароль", passwordChanged: false)
            }
        }
        await fulfillment(of: [failureStarted], timeout: 2)

        let second = Task {
            try await gate.reauthenticate(client: signingIn, generation: 2, login: "new", password: "secret") {
                return .success(token: "t", balance: nil, accounts: [])
            }
            secondFinished.fulfill()
        }
        await fulfillment(of: [secondFinished], timeout: 2)

        await holdFailure.open()
        do {
            try await first.value
            XCTFail("wrong password must expire the first session")
        } catch is SessionExpiredError {
            // Ожидаемо: отказ только у первого клиента.
        } catch {
            XCTFail("unexpected \(error)")
        }
        do {
            try await second.value
        } catch {
            XCTFail("second client must sign in, got \(error)")
        }
    }

    /// Ожидающий нового профиля не получает SessionExpired от чужого неверного пароля.
    func testWrongPasswordDoesNotExpireWaiterOnAnotherClient() async {
        let gate = SessionGate()
        let oldClient = CabinetClient()
        let newClient = CabinetClient()
        let holdFailure = ReauthHold()
        let failureStarted = expectation(description: "старый клиент начал вход")

        let oldLogin = Task {
            try await gate.reauthenticate(client: oldClient, generation: 1, login: "old", password: "bad") {
                failureStarted.fulfill()
                await holdFailure.wait()
                return .failure(message: "Неверный логин или пароль", passwordChanged: false)
            }
        }
        await fulfillment(of: [failureStarted], timeout: 2)

        let newFinished = expectation(description: "новый клиент не ждёт чужой отказ")
        let newWaiter = Task {
            try await gate.reauthenticate(client: newClient, generation: 2, login: "new", password: "secret") {
                return .success(token: "t", balance: nil, accounts: [])
            }
        }
        Task {
            _ = await newWaiter.result
            newFinished.fulfill()
        }
        // Новый клиент не должен ждать чужой отказ: открываем старый вход только после своего.
        await fulfillment(of: [newFinished], timeout: 2)
        do {
            try await newWaiter.value
        } catch is SessionExpiredError {
            XCTFail("wrong password of another profile must not expire the new session")
        } catch {
            XCTFail("unexpected \(error)")
        }

        await holdFailure.open()
        do {
            try await oldLogin.value
            XCTFail("old client must still expire")
        } catch is SessionExpiredError {
            // Ожидаемо.
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    /// Смена пароля доходит до ожидающего того же клиента вместе с токеном и формой.
    func testPasswordChangePropagatesToWaiterWithTokenAndForm() async {
        let gate = SessionGate()
        let client = CabinetClient()
        let form = PasswordChangeForm(action: "/password", csrf: "csrf", requirements: "нужна смена")
        let hold = ReauthHold()
        let started = expectation(description: "вход дошёл до смены пароля")
        let calls = CallCounter()

        let owner = Task {
            try await gate.reauthenticate(client: client, generation: 3, login: "user", password: "secret") {
                await calls.increment()
                started.fulfill()
                await hold.wait()
                return .passwordChangeRequired(pendingToken: "pending-token", form: form)
            }
        }
        await fulfillment(of: [started], timeout: 2)

        let waiter = Task {
            try await gate.reauthenticate(client: client, generation: 3, login: "user", password: "secret") {
                await calls.increment()
                return .success(token: "should-not-run", balance: nil, accounts: [])
            }
        }
        // Даём ожидающему встать в тот же полёт, пока владелец ещё держит вход.
        try? await Task.sleep(nanoseconds: 50_000_000)
        await hold.open()

        await assertPasswordChange(owner, token: "pending-token", form: form)
        await assertPasswordChange(waiter, token: "pending-token", form: form)
        let performed = await calls.value
        XCTAssertEqual(performed, 1)
    }

    /// Отменённый ожидающий не продолжает работу после завершения чужого входа.
    func testCancelledWaiterDoesNotProceedAfterReauth() async {
        let gate = SessionGate()
        let client = CabinetClient()
        let hold = ReauthHold()
        let started = expectation(description: "вход начался")
        let calls = CallCounter()

        let owner = Task {
            try await gate.reauthenticate(client: client, generation: 4, login: "user", password: "secret") {
                await calls.increment()
                started.fulfill()
                await hold.wait()
                return .success(token: "t", balance: nil, accounts: [])
            }
        }
        await fulfillment(of: [started], timeout: 2)

        let waiter = Task {
            try await gate.reauthenticate(client: client, generation: 4, login: "user", password: "secret") {
                await calls.increment()
                return .success(token: "should-not-run", balance: nil, accounts: [])
            }
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        waiter.cancel()
        await hold.open()

        do {
            try await owner.value
        } catch {
            XCTFail("owner must finish reauth, got \(error)")
        }
        do {
            try await waiter.value
            XCTFail("cancelled waiter must not treat reauth as success")
        } catch is CancellationError {
            // Ожидаемо: после unlock отменённый ожидающий не идёт дальше.
        } catch {
            XCTFail("unexpected \(error)")
        }
        let performed = await calls.value
        XCTAssertEqual(performed, 1)
    }

    /// Внутри одного клиента повторный вход остаётся single-flight.
    func testSameClientKeepsSingleFlight() async {
        let gate = SessionGate()
        let client = CabinetClient()
        let hold = ReauthHold()
        let started = expectation(description: "единственный вход начался")
        let calls = CallCounter()

        let first = Task {
            try await gate.reauthenticate(client: client, generation: 5, login: "user", password: "secret") {
                await calls.increment()
                started.fulfill()
                await hold.wait()
                return .success(token: "t", balance: nil, accounts: [])
            }
        }
        await fulfillment(of: [started], timeout: 2)
        let second = Task {
            try await gate.reauthenticate(client: client, generation: 5, login: "user", password: "secret") {
                await calls.increment()
                return .success(token: "should-not-run", balance: nil, accounts: [])
            }
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        await hold.open()
        do {
            try await first.value
            try await second.value
        } catch {
            XCTFail("same client waiters must share one successful reauth, got \(error)")
        }
        let performed = await calls.value
        XCTAssertEqual(performed, 1)
    }

    /// После завершения полёта запись снимается: следующий вход того же ключа логинится снова.
    func testFinishedFlightIsRemoved() async {
        let gate = SessionGate()
        let client = CabinetClient()
        let calls = CallCounter()
        do {
            try await gate.reauthenticate(client: client, generation: 6, login: "user", password: "secret") {
                await calls.increment()
                return .success(token: "t", balance: nil, accounts: [])
            }
            try await gate.reauthenticate(client: client, generation: 6, login: "user", password: "secret") {
                await calls.increment()
                return .success(token: "t2", balance: nil, accounts: [])
            }
        } catch {
            XCTFail("unexpected \(error)")
        }
        let performed = await calls.value
        XCTAssertEqual(performed, 2)
    }

    /// perform пишет состояние главного актора: вход не должен зайти в дедлок с gate.
    func testReauthenticateDoesNotDeadlockWithMainActorPerform() async {
        let gate = SessionGate()
        let client = CabinetClient()
        let finished = expectation(description: "повторный вход завершился на главном акторе")
        Task { @MainActor in
            do {
                try await gate.reauthenticate(client: client, generation: 7, login: "user", password: "secret") {
                    // Имитация записи UI-состояния из read().
                    _ = client
                    return .success(token: "t", balance: nil, accounts: [])
                }
                finished.fulfill()
            } catch {
                XCTFail("unexpected \(error)")
                finished.fulfill()
            }
        }
        await fulfillment(of: [finished], timeout: 2)
    }

    private func assertPasswordChange(
        _ task: Task<Void, Error>,
        token: String,
        form: PasswordChangeForm
    ) async {
        do {
            try await task.value
            XCTFail("expected password change")
        } catch let error as PasswordChangeRequiredError {
            XCTAssertEqual(error.pendingToken, token)
            XCTAssertEqual(error.form, form)
        } catch is SessionExpiredError {
            XCTFail("password change is not an expired session")
        } catch {
            XCTFail("unexpected \(error)")
        }
    }
}

/// Удержание perform, пока тест не проверит параллельный вход другого клиента.
private actor ReauthHold {
    private var continuation: CheckedContinuation<Void, Never>?
    private var opened = false

    func wait() async {
        if opened { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func open() {
        opened = true
        continuation?.resume()
        continuation = nil
    }
}

private actor CallCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}
