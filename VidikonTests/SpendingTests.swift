import XCTest
@testable import Vidikon

final class SpendingTests: XCTestCase {
    func testParsesCurrentMonthPaymentAndSpendLines() {
        let html = """
        <html><body>
        <div class="panel-form-table">
          <div class="panel-form-item-label"><p>Поступившие платежи в текущем месяце:    <br/></p></div>
          <div class="panel-form-item-value"><strong>0,00&nbsp; руб.</strong></div>
        </div>
        <div class="panel-form-table">
          <div class="panel-form-item-label"><p><a href="/api.php?r=invoice/charges">Расход в текущем месяце</a>:    <br/></p></div>
          <div class="panel-form-item-value"><strong>299,00&nbsp; руб.</strong></div>
        </div>
        </body></html>
        """
        let totals = parseInvoiceMonthTotals(html)
        XCTAssertEqual(totals.received, "0,00 руб.")
        XCTAssertEqual(totals.spent, "299,00 руб.")
        XCTAssertEqual(
            invoiceMonthLineText(label: invoiceReceivedPaymentsLabel, value: totals.received),
            "Поступившие платежи в текущем месяце: 0,00 руб."
        )
        XCTAssertEqual(
            invoiceMonthLineText(label: invoiceCurrentSpendLabel, value: totals.spent),
            "Расход в текущем месяце: 299,00 руб."
        )
    }

    func testEmptyMonthLinesStayEmpty() {
        let html = """
        <html><body>
        <div class="panel-form-table">
          <div class="panel-form-item-label"><p>Поступившие платежи в текущем месяце:</p></div>
          <div class="panel-form-item-value"><strong>   </strong></div>
        </div>
        <div class="panel-form-table">
          <div class="panel-form-item-label"><p>Расход в текущем месяце:</p></div>
          <div class="panel-form-item-value"><strong></strong></div>
        </div>
        </body></html>
        """
        let totals = parseInvoiceMonthTotals(html)
        XCTAssertNil(totals.received)
        XCTAssertNil(totals.spent)
        XCTAssertEqual(invoiceMonthLineText(label: invoiceReceivedPaymentsLabel, value: totals.received), invoiceReceivedPaymentsLabel)
        XCTAssertEqual(invoiceMonthLineText(label: invoiceCurrentSpendLabel, value: totals.spent), invoiceCurrentSpendLabel)
    }

    func testMissingMonthLinesStayMissing() {
        let totals = parseInvoiceMonthTotals("<html><body><p>Состояние счёта</p></body></html>")
        XCTAssertNil(totals.received)
        XCTAssertNil(totals.spent)
    }

    func testContractAndAccountDisplay() {
        let html = """
        <html><body>
        <select id="params_1_agrmid" name="params[1][agrmid]">
          <option value="0">Все договоры</option>
          <option value="37972" selected="selected">175743</option>
        </select>
        <select id="params_1_vgid" name="params[1][vgid]">
          <option value="0" selected="selected">Все учетные записи</option>
          <option value="62187">demo-account</option>
        </select>
        <script type="text/javascript">new MonthField({"id":"params_1_period","name":"params[1][period]","value":"2027-01-01"});</script>
        </body></html>
        """
        let form = parseInvoiceChargesForm(html)
        XCTAssertEqual(form.agrmid, "37972")
        XCTAssertEqual(form.vgid, "62187")
        XCTAssertEqual(spendingContractDisplay(form), "175743")
        XCTAssertEqual(spendingAccountDisplay(form), "demo-account")
        XCTAssertEqual(form.period, SpendMonth(year: 2027, month: 1))
        let row = spendingIdentityFields(form)
        XCTAssertEqual(row.map(\.label), [spendingContractLabel, spendingAccountLabel])
        XCTAssertEqual(row.map(\.value), ["175743", "demo-account"])
    }

    func testContractAndAccountStayBlankWhenCabinetShowsAll() {
        let html = """
        <html><body>
        <select id="params_1_agrmid">
          <option value="0" selected="selected">Все договоры</option>
        </select>
        <select id="params_1_vgid">
          <option value="0" selected="selected">Все учетные записи</option>
        </select>
        </body></html>
        """
        let form = parseInvoiceChargesForm(html)
        XCTAssertEqual(spendingContractDisplay(form), "")
        XCTAssertEqual(spendingAccountDisplay(form), "")
    }

    func testParentOfFillsMatchingAccount() {
        let html = """
        <html><body>
        <select id="params_1_agrmid">
          <option value="0">Все договоры</option>
          <option value="37972">175743</option>
        </select>
        <select id="params_1_vgid">
          <option value="0">Все учетные записи</option>
        </select>
        <script type="text/javascript">$(document).ready(function(){new ParentOf({"parent":"params_1_agrmid","child":"params_1_vgid","options":{"0":["Все учетные записи"],"37972":{"0":"Все учетные записи","62187":"demo-account"}}});});</script>
        <script type="text/javascript">new MonthField({"id":"params_1_period","name":"params[1][period]","value":"2027-01-01"});</script>
        </body></html>
        """
        let form = parseInvoiceChargesForm(html)
        XCTAssertEqual(spendingContractDisplay(form), "175743")
        XCTAssertEqual(spendingAccountDisplay(form), "demo-account")
        XCTAssertEqual(form.vgid, "62187")
    }

    func testMonthStepBackAndForward() {
        let january = SpendMonth(year: 2027, month: 1)
        XCTAssertEqual(spendMonthShift(january, by: -1), SpendMonth(year: 2026, month: 12))
        XCTAssertEqual(spendMonthShift(january, by: 1), SpendMonth(year: 2027, month: 2))
        XCTAssertEqual(spendMonthShift(SpendMonth(year: 2026, month: 12), by: 1), SpendMonth(year: 2027, month: 1))
        XCTAssertEqual(spendMonthLabel(january), "Январь 2027")
        XCTAssertEqual(spendMonthPeriodValue(january), "2027-01-01")
        XCTAssertEqual(spendMonthPeriodValue(spendMonthShift(january, by: -1)), "2026-12-01")
    }

    func testApplyResultShowsTariffAndCharge() {
        let html = """
        <html><body>
        <table class="panel panel-grid">
          <tbody>
            <tr class="grid-group-header-row"><td class="grid-group-header" colspan="3"><h4>Расход средств</h4></td></tr>
            <tr class="grid-head">
              <th>Тариф</th>
              <th>Абонентская плата</th>
              <th>Превышение</th>
            </tr>
            <tr class="panel-grid-row-odd">
              <td data-label="Тариф" colspan="1" class="first_col">Интернет-100 + ТВ</td>
              <td data-label="Абонентская плата">299,00&nbsp; руб.</td>
              <td data-label="Превышение">0,00&nbsp; руб.</td>
            </tr>
          </tbody>
        </table>
        </body></html>
        """
        let result = parseInvoiceCharges(html)
        XCTAssertEqual(result.rows.count, 1)
        XCTAssertEqual(result.rows[0].tariff, "Интернет-100 + ТВ")
        XCTAssertEqual(result.rows[0].fee, "299,00 руб.")
        XCTAssertEqual(result.rows[0].excess, "0,00 руб.")
    }

    func testApplyResultDoesNotInventMissingCharge() {
        let html = """
        <html><body>
        <table class="panel panel-grid">
          <tbody>
            <tr class="grid-head"><th>Тариф</th><th>Абонентская плата</th><th>Превышение</th></tr>
            <tr>
              <td data-label="Тариф">Интернет-100 + ТВ</td>
              <td data-label="Абонентская плата"></td>
              <td data-label="Превышение"></td>
            </tr>
          </tbody>
        </table>
        </body></html>
        """
        let result = parseInvoiceCharges(html)
        XCTAssertEqual(result.rows.count, 1)
        XCTAssertEqual(result.rows[0].tariff, "Интернет-100 + ТВ")
        XCTAssertEqual(result.rows[0].fee, "")
        XCTAssertNil(result.rows[0].excess)
    }

    func testApplyQueryMatchesCabinetFilter() {
        let items = invoiceChargesApplyItems(agrmid: "37972", vgid: "62187", period: "2027-01-01")
        XCTAssertEqual(items.map(\.name), [
            "step",
            "params[1][agrmid]",
            "params[1][vgid]",
            "params[1][period]",
            "yt0",
        ])
        XCTAssertEqual(items.map(\.value), ["1", "37972", "62187", "2027-01-01", "Применить"])
    }

    func testUnchangedPeriodKeepsApplyResult() {
        XCTAssertFalse(spendingPeriodSelectionChanged(current: 1, next: 1))
        XCTAssertFalse(spendingPeriodSelectionChanged(current: 2027, next: 2027))
        XCTAssertTrue(spendingPeriodSelectionChanged(current: 1, next: 2))
        XCTAssertTrue(spendingPeriodSelectionChanged(current: 2027, next: 2026))
    }
}
