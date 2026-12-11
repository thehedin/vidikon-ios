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

    func testReadSessionRetriesExpiredOnceAndNotPasswordChange() async {
        var calls = 0
        let value = try? await readSession({
            calls += 1
            if calls == 1 { throw SessionExpiredError() }
            return "ok"
        }, reauth: {})
        XCTAssertEqual(value, "ok")
        XCTAssertEqual(calls, 2)

        var reauthCalls = 0
        do {
            _ = try await readSession({
                throw PasswordChangeRequiredError(pendingToken: "p", form: nil)
            }, reauth: { reauthCalls += 1 })
            XCTFail("password change must propagate")
        } catch is PasswordChangeRequiredError {
            XCTAssertEqual(reauthCalls, 0)
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testReauthenticateDoesNotTreatPasswordChangeAsExpiry() async {
        let gate = SessionGate()
        do {
            try await gate.reauthenticate(login: "user", password: "secret") {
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
        do {
            try await gate.reauthenticate(login: "user", password: "secret") {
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
        do {
            try await gate.reauthenticate(login: "user", password: "secret") {
                .failure(message: "нет связи с кабинетом", passwordChanged: false)
            }
            XCTFail("credentials failure must end the session")
        } catch is SessionExpiredError {
            // Ожидаемо.
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testSingleLoadGeneration() {
        let gate = LoadGate()
        let first = gate.begin()
        let second = gate.begin()
        XCTAssertFalse(gate.isCurrent(first))
        XCTAssertTrue(gate.isCurrent(second))
    }

    func testDescriptionHidesPassword() {
        let session = VidikonSession()
        session.credentials = SessionCredentials(login: "user", password: "super-secret")
        XCTAssertTrue(session.descriptionHidesPassword)
        XCTAssertFalse(String(describing: session.credentials!).contains("super-secret"))
    }

    func testWipeOrderAndMarkerMessages() {
        var events: [String] = []
        let actions = WipeActions(
            cancelBackground: { events.append("cancel") },
            markPending: { events.append("mark"); return true },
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
            ["cancel", "mark", "legacy", "profiles", "lock", "notifications", "delivered", "unlock", "pin", "clear-marker"]
        )
        XCTAssertEqual(wipeUserMessage(.markFailed), WipeMessage.markFailed)
        XCTAssertEqual(wipeUserMessage(.incomplete), WipeMessage.incomplete)
        var failed = actions
        failed.markPending = { false }
        XCTAssertEqual(performWipe(failed), .markFailed)
        var pinLast = actions
        pinLast.clearProfiles = { false }
        var pinCalled = false
        pinLast.clearPin = { pinCalled = true; return true }
        XCTAssertEqual(performWipe(pinLast), .incomplete)
        XCTAssertFalse(pinCalled)
    }

    func testColdStartDoesNotRelock() {
        let lock = AppLock(pinEnabled: true)
        XCTAssertTrue(lock.isLocked)
        lock.unlock()
        lock.scenePhaseChanged(.background)
        lock.scenePhaseChanged(.active)
        XCTAssertFalse(lock.isLocked)
    }
}
