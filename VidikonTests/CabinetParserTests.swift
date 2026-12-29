import XCTest
@testable import Vidikon

final class CabinetParserTests: XCTestCase {
    func testParsesCabinetPasswordForm() throws {
        let html = try Fixtures.html("section_password")
        let parsed = try XCTUnwrap(parsePasswordForm(html, login: "test-login", fallbackCsrf: "fallback-csrf"))
        XCTAssertEqual(parsed.0.action, "/api.php?r=password/settings")
        XCTAssertEqual(parsed.0.r, "password/settings")
        XCTAssertEqual(parsed.0.submitName, "yt0")
        XCTAssertEqual(parsed.0.submitValue, "Сменить")
        XCTAssertFalse(parsed.0.csrf.isEmpty)
        XCTAssertTrue(parsed.0.fields.contains("pass"))
        XCTAssertTrue(parsed.0.fields.contains("newpass"))
        XCTAssertTrue(parsed.0.fields.contains("newpassconfirm"))
        XCTAssertEqual(parsed.0.csrf, parsed.1.csrf)
        XCTAssertEqual(parsed.1.login, "test-login")
    }

    func testEmptyEmailRejected() {
        XCTAssertThrowsError(try receiptEmailOrThrow("")) { error in
            XCTAssertEqual((error as? CabinetFailure)?.message, "Укажите email для чека")
        }
    }

    func testWhitespaceOnlyEmailRejected() {
        XCTAssertThrowsError(try receiptEmailOrThrow("   \t\n"))
    }

    func testEmailIsTrimmed() throws {
        XCTAssertEqual(try receiptEmailOrThrow("  user@example.com  "), "user@example.com")
    }

    func testParsesPaymentForm() throws {
        let form = try XCTUnwrap(parsePaymentForm(try Fixtures.html("payment_pay_live")))
        XCTAssertEqual(form.agreement, "000000")
        XCTAssertEqual(form.agrmid, "90001")
        XCTAssertEqual(form.minAmount!, 10, accuracy: 0.001)
        XCTAssertNotNil(form.csrf)
    }

    func testParsesPromisedPaymentInfo() throws {
        let info = try XCTUnwrap(parsePromisedInfo(try Fixtures.html("payment_promised_step1")))
        XCTAssertEqual(info.agreement, "000000")
        XCTAssertEqual(info.agrmid, "90001")
        XCTAssertEqual(info.validUntil, "25 ноября 2026")
        XCTAssertEqual(info.minAmount, "1,00")
        XCTAssertEqual(info.maxAmount, "150,00")
        XCTAssertEqual(info.fee!, 0, accuracy: 0.001)
        XCTAssertNotNil(info.csrf)
    }

    func testParsesPromisedHistoryDetails() throws {
        let items = try parsePayments(Fixtures.html("section_payment_promisedhistory_live"))
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].validUntil, "25 ноября 2026 22:24")
        XCTAssertTrue(items[0].fee?.contains("0,00") == true)
        XCTAssertEqual(items[0].operatorName, "Оператор Тестовый")
        XCTAssertEqual(items[0].status, "Действует")
    }

    func testParsesFilteredHistory() throws {
        let items = try parsePayments(Fixtures.html("payment_history_filtered"))
        XCTAssertEqual(items.count, 4)
        XCTAssertTrue(items.allSatisfy { $0.contract == "000000" })
    }

    func testHistoryPageWithoutTableIsAFailure() {
        var plainMessage: String?
        do {
            _ = try parsePayments("<html><body>Платежей не найдено</body></html>")
        } catch let failure as CabinetFailure {
            plainMessage = failure.message
        } catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertEqual(plainMessage, "Не удалось загрузить историю платежей")

        var alertMessage: String?
        do {
            _ = try parsePayments("<html><body><div class=\"alert-error\">Сбой кабинета</div></body></html>")
        } catch let failure as CabinetFailure {
            alertMessage = failure.message
        } catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertEqual(alertMessage, "Сбой кабинета")
    }

    func testUsesSiteMessageWhenPromisedAlreadyMade() throws {
        XCTAssertEqual(
            promisedErrorMessage(try Fixtures.html("section_payment_promised_already_done")),
            "Обещанный платеж был совершен ранее"
        )
    }

    func testUsesSiteMessageWhenPromisedUnavailable() throws {
        XCTAssertEqual(
            promisedErrorMessage(try Fixtures.html("section_payment_promised")),
            "Обещанный платеж недоступен. Обратитесь к менеджеру"
        )
    }

    func testDetectsPaymentValidationErrorInsteadOfSuccess() {
        let renderedForm = """
        <html><body>
        <div class="alert alert-error">Минимальная сумма платежа — 10 руб.</div>
        <form action="/api.php?r=payment/paymaster">
          <input id="params_2_sum" name="params[2][sum]" value="5">
          <input id="params_2_agrmid" name="params[2][agrmid]" value="90001">
        </form>
        </body></html>
        """
        XCTAssertEqual(paymentRejection(renderedForm), "Минимальная сумма платежа — 10 руб.")
        let formWithoutError = """
        <html><body>
        <form action="/api.php?r=payment/paymaster">
          <input id="params_2_sum" name="params[2][sum]" value="150">
        </form>
        </body></html>
        """
        XCTAssertEqual(paymentRejection(formWithoutError), "Кабинет не принял параметры оплаты")
    }

    func testAllowsPaymentGatewayPage() {
        let gateway = """
        <html><body>
        <p>Переходим на страницу оплаты…</p>
        <form action="https://paymaster.ru/payment/start"></form>
        </body></html>
        """
        XCTAssertNil(paymentRejection(gateway))
    }

    func testPromisedPaymentSuccessAndRejection() throws {
        let promisedURL = "https://cabinet.vidikon.tv/api.php?r=payment/promised"
        XCTAssertTrue(promisedPaymentSucceeded(
            "<html><body><div class=\"alert alert-block alert-success\">Обещанный платёж успешно проведён</div></body></html>",
            url: promisedURL
        ))
        XCTAssertTrue(promisedPaymentSucceeded(
            "<html><body>История обещанных платежей</body></html>",
            url: "https://cabinet.vidikon.tv/api.php?r=payment/promisedhistory"
        ))
        XCTAssertTrue(promisedPaymentSucceeded(
            "<html><body><div class=\"alert alert-success\">Платёж проведён</div></body></html>",
            url: promisedURL
        ))
        XCTAssertFalse(promisedPaymentSucceeded(
            "<html><body><div class=\"alert alert-success\">Платёж не проведён, попробуйте ещё раз</div></body></html>",
            url: promisedURL
        ))
        XCTAssertFalse(promisedPaymentSucceeded(
            "<html><body><div class=\"alert alert-success\">Обещанный платёж будет проведён после пополнения</div></body></html>",
            url: promisedURL
        ))
        XCTAssertFalse(promisedPaymentSucceeded(try Fixtures.html("section_payment_promised_already_done"), url: promisedURL))
        XCTAssertTrue(promisedPaymentRejected(try Fixtures.html("section_payment_promised_already_done")))
        XCTAssertFalse(promisedPaymentSucceeded(
            "<html><body><div class=\"alert alert-error\">Обещанный платёж не проведён</div></body></html>",
            url: "https://cabinet.vidikon.tv/api.php?r=payment/promisedhistory"
        ))
        XCTAssertFalse(promisedPaymentSucceeded(try Fixtures.html("payment_promised_step1"), url: promisedURL))
        XCTAssertFalse(promisedPaymentSucceeded(
            "<html><body><div class=\"help-text\">Обещанный платёж успешно проведён</div></body></html>",
            url: promisedURL
        ))
    }

    func testParsesVoluntaryBlockForm() throws {
        let form = try XCTUnwrap(parseVoluntaryBlockForm(try Fixtures.html("voluntary_block_step1")))
        XCTAssertEqual(form.agreement, "000001")
        XCTAssertEqual(form.agrmid, "90003")
        XCTAssertEqual(form.account, "demo-account-1")
        XCTAssertEqual(form.vgid, "92001")
        XCTAssertEqual(form.available, "2")
        XCTAssertTrue(form.period?.contains("7") == true)
        XCTAssertEqual(form.startDate, "25.11.2026")
        XCTAssertNotNil(form.csrf)
        XCTAssertTrue(form.scheduled.isEmpty)
    }

    func testParsesVoluntaryBlockPreview() throws {
        let preview = try XCTUnwrap(parseVoluntaryBlockPreview(try Fixtures.html("voluntary_post_invalid_date")))
        XCTAssertEqual(preview.agreement, "000001")
        XCTAssertEqual(preview.account, "demo-account-1")
        XCTAssertEqual(preview.from, "01.01.2020")
        XCTAssertEqual(preview.to, "08.01.2020")
        XCTAssertEqual(preview.duration, "7")
        XCTAssertEqual(preview.done, "2")
        XCTAssertEqual(preview.vgid, "92001")
        XCTAssertEqual(preview.agrmid, "90003")
        XCTAssertNotNil(preview.csrf)
    }

    func testFindsVoluntaryBlockSuccessMessage() throws {
        XCTAssertEqual(
            voluntaryBlockSuccessMessage("<html><body><div class=\"alert alert-success\">Блокировка создана</div></body></html>"),
            "Блокировка создана"
        )
        XCTAssertEqual(
            voluntaryBlockSuccessMessage("<html><body><p>Блокировка с 25.11.2026 по 02.12.2026 назначена</p></body></html>"),
            "Блокировка с 25.11.2026 по 02.12.2026 назначена"
        )
        XCTAssertEqual(
            voluntaryBlockSuccessMessage("<html><body><p>Успешно запланирована блокировка</p></body></html>"),
            "Успешно запланирована блокировка"
        )
        XCTAssertNil(voluntaryBlockSuccessMessage(try Fixtures.html("voluntary_post_invalid_date")))
    }

    func testDoesNotTreatRejectionOrFutureAsSuccess() {
        XCTAssertNil(voluntaryBlockSuccessMessage("<html><body><p>Блокировка не создана</p></body></html>"))
        XCTAssertNil(voluntaryBlockSuccessMessage("<html><body><p>Не удалось назначить блокировку</p></body></html>"))
        XCTAssertNil(voluntaryBlockSuccessMessage("<html><body><p>Блокировка не может быть создана</p></body></html>"))
        XCTAssertNil(voluntaryBlockSuccessMessage("<html><body><p>Не создана блокировка</p></body></html>"))
        XCTAssertNil(voluntaryBlockSuccessMessage("<html><body><p>Блокировка будет создана после подтверждения</p></body></html>"))
        XCTAssertNil(voluntaryBlockSuccessMessage("<html><body><p>Блокировка может быть назначена на выбранный период</p></body></html>"))
        XCTAssertNil(voluntaryBlockSuccessMessage("<html><body><p>Планируется назначена блокировка</p></body></html>"))
        XCTAssertEqual(
            voluntaryBlockSuccessMessage("<html><body><p>Блокировку можно назначить позже! Блокировка создана</p></body></html>"),
            "Блокировка создана"
        )
    }

    func testPromisedAmountBounds() throws {
        let info = PromisedPaymentInfo(minAmount: "1,00", maxAmount: "150,00")
        XCTAssertEqual(try validatePromisedAmount("10", info: info), "10")
        XCTAssertThrowsError(try validatePromisedAmount("0,50", info: info))
        XCTAssertThrowsError(try validatePromisedAmount("200", info: info))
        XCTAssertThrowsError(try validatePromisedAmount("0", info: info))
    }

    func testSessionExpiredIsDistinctFromPasswordChange() {
        let expired = SessionExpiredError()
        let required = PasswordChangeRequiredError(pendingToken: "t", form: nil)
        XCTAssertFalse(expired is PasswordChangeRequiredError)
        XCTAssertFalse(required is SessionExpiredError)
    }

    func testParsesTariffChangeAccounts() throws {
        let accounts = parseTariffChangeAccounts(try Fixtures.html("tariff_step1"))
        XCTAssertEqual(accounts.count, 1)
        XCTAssertEqual(accounts.first?.vgid, "91001")
        XCTAssertEqual(accounts.first?.account, "demo-account-2")
        XCTAssertEqual(accounts.first?.currentTariff, "Интернет-100")
        XCTAssertEqual(accounts.first?.fee, "500,00 руб.")
    }

    func testParsesTariffOptions() throws {
        let options = parseTariffOptions(try Fixtures.html("tariff_step2"))
        XCTAssertEqual(options.count, 2)
        XCTAssertEqual(options.first?.tarid, "720")
        XCTAssertEqual(options.first?.name, "Интернет-400")
        XCTAssertTrue(options.first?.description.contains("Интернет 400 Мбит") == true)
        XCTAssertEqual(options.first?.fee, "670,00 руб.")
        XCTAssertEqual(options.last?.tarid, "722")
        XCTAssertEqual(options.last?.name, "Интернет-700")
    }

    func testParsesTariffChangeInfo() throws {
        let parsed = try XCTUnwrap(parseTariffChangeInfo(try Fixtures.html("tariff_step3")))
        XCTAssertEqual(parsed.vgid, "91001")
        XCTAssertEqual(parsed.tarid, "722")
        XCTAssertEqual(parsed.account, "demo-account-2")
        XCTAssertEqual(parsed.tariff, "Интернет-700")
        XCTAssertEqual(parsed.defaultDate, "2027-01-01")
    }
}
