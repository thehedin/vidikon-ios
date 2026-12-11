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
}
