import XCTest
@testable import Vidikon

final class Step1SessionGateTests: XCTestCase {
    func testReauthUsesCapturedCredentialsAfterLivePairChanges() {
        let captured = reauthCredentialPair(capturedLogin: "old-user", capturedPassword: "old-secret")
        let live = reauthCredentialPair(capturedLogin: "new-user", capturedPassword: "new-secret")
        XCTAssertEqual(captured.login, "old-user")
        XCTAssertEqual(captured.password, "old-secret")
        XCTAssertNotEqual(captured.login, live.login)
        XCTAssertNotEqual(captured.password, live.password)
    }

    func testBindInvalidatesStaleGenerationAndLetsCurrentLoginProceed() async {
        let gate = SessionGate()
        let client = CabinetClient()
        await gate.bind(client: client, generation: 1)
        let calls = Step1CallCounter()
        let hold = Step1Hold()
        let started = expectation(description: "вход первого поколения начался")

        let first = Task {
            try await gate.reauthenticate(client: client, generation: 1, login: "user", password: "secret") {
                await calls.increment()
                started.fulfill()
                await hold.wait()
                return .success(token: "t1", balance: nil, accounts: [])
            }
        }
        await fulfillment(of: [started], timeout: 2)

        await gate.bind(client: client, generation: 2)
        let second = Task {
            try await gate.reauthenticate(client: client, generation: 2, login: "user", password: "secret") {
                await calls.increment()
                return .success(token: "t2", balance: nil, accounts: [])
            }
        }
        await hold.open()

        do {
            try await first.value
            XCTFail("stale generation must not finish as a restored session")
        } catch is CabinetFailure {
            // Ожидаемо: поколение сменилось, старый вход инвалидирован.
        } catch is CancellationError {
            // Тоже допустимо: bind отменил чужой полёт.
        } catch {
            XCTFail("unexpected \(error)")
        }
        do {
            try await second.value
        } catch {
            XCTFail("current generation must log in after bind, got \(error)")
        }
        let performed = await calls.value
        XCTAssertEqual(performed, 2)
    }

    func testBindInvalidatesFlightsOfReplacedClient() async {
        let gate = SessionGate()
        let oldClient = CabinetClient()
        let newClient = CabinetClient()
        await gate.bind(client: oldClient, generation: 1)
        let hold = Step1Hold()
        let started = expectation(description: "вход старого клиента начался")

        let stale = Task {
            try await gate.reauthenticate(client: oldClient, generation: 1, login: "old", password: "secret") {
                started.fulfill()
                await hold.wait()
                return .success(token: "old", balance: nil, accounts: [])
            }
        }
        await fulfillment(of: [started], timeout: 2)
        await gate.bind(client: newClient, generation: 2)

        do {
            try await gate.reauthenticate(client: oldClient, generation: 1, login: "old", password: "secret") {
                return .success(token: "should-not-run", balance: nil, accounts: [])
            }
            XCTFail("replaced client must not start a new reauth")
        } catch is CabinetFailure {
            // Ожидаемо.
        } catch {
            XCTFail("unexpected \(error)")
        }

        await hold.open()
        do {
            try await stale.value
            XCTFail("in-flight reauth of the replaced client must be invalidated")
        } catch is CabinetFailure {
            // Ожидаемо.
        } catch is CancellationError {
            // Ожидаемо после bind.
        } catch {
            XCTFail("unexpected \(error)")
        }

        do {
            try await gate.reauthenticate(client: newClient, generation: 2, login: "new", password: "secret") {
                return .success(token: "new", balance: nil, accounts: [])
            }
        } catch {
            XCTFail("new client must reauthenticate after bind, got \(error)")
        }
    }
}

private actor Step1CallCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}

private actor Step1Hold {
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
