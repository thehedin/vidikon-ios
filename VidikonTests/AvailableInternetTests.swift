import XCTest
@testable import Vidikon

final class AvailableInternetTests: XCTestCase {
    private let blocked = ServiceAccount(rent: "720,00", status: "Заблокирована из-за баланса")
    private let active = ServiceAccount(rent: "720,00", status: "Активна")
    private let administrative = ServiceAccount(rent: "720,00", status: "Административная блокировка")
    private let disabled = ServiceAccount(rent: "720,00", status: "Отключена")
    private let voluntary = ServiceAccount(rent: "720,00", status: "Добровольная блокировка")

    private let liveHTML = """
    <html><body>
    <div id="popbox-auto-1" class="popbox popbox-modal">
      <div class="popbox-wrap-content">
        <div class="popbox-content-popbox-auto-1">
          <div style="padding: 3px;color: black">
            Услуга «Доступный интернет» позволяет посещать социально значимые ресурсы, даже если учётная запись заблокирована. При этом не будет списываться оплата и расходоваться трафик. Список доступных ресурсов размещён на сайте «<a href='https://freeinternet.gosuslugi.ru/'>Госуслуги</a>».
          </div>
          <div style="padding: 3px;">
            Во время действия услуги «Доступный интернет» посетить другие ресурсы будет нельзя. Услуга действует 1 день, после чего автоматически отключается.
          </div>
          <div style="padding: 3px;">
            <button class="btn btn-default social_service_btn_popup_close">Отмена</button>
          </div>
          <div style="padding: 3px;">
            <button class="btn btn-default social_service_btn_popup_ok">Подключить услугу</button>
          </div>
        </div>
      </div>
    </div>
    <script type="text/javascript">
    jQuery(function($) {
      $(".social_service_btn_popup_close").click(function() {
        window.location.href = "/api.php?r=account/index";
      });
      $(".social_service_btn_popup_ok").click(function() {
        jQuery.ajax({
          url: "api.php?r=internet/addSocialService",
          dataType: "json",
          type: "get",
          complete: function(result) {
            window.location.href = "/api.php?r=account/index";
          }
        });
      });
    });
    </script>
    </body></html>
    """

    func testButtonVisibleOnlyForBalanceBlock() {
        XCTAssertTrue(availableInternetButtonVisible(accounts: [blocked]))
        XCTAssertFalse(availableInternetButtonVisible(accounts: [active]))
        XCTAssertFalse(availableInternetButtonVisible(accounts: [administrative]))
        XCTAssertFalse(availableInternetButtonVisible(accounts: [disabled]))
        XCTAssertFalse(availableInternetButtonVisible(accounts: [voluntary]))
        XCTAssertFalse(availableInternetButtonVisible(accounts: [blocked], snapshot: true))
        XCTAssertFalse(availableInternetButtonVisible(accounts: []))
    }

    func testAdministrativeAndVoluntaryStayHiddenEvenIfWordingMentionsBlock() {
        XCTAssertFalse(isBalanceBlockedLine(administrative.status))
        XCTAssertFalse(isBalanceBlockedLine(disabled.status))
        XCTAssertFalse(isBalanceBlockedLine(voluntary.status))
        XCTAssertFalse(availableInternetButtonVisible(accounts: [administrative]))
        XCTAssertFalse(availableInternetButtonVisible(accounts: [disabled]))
        XCTAssertFalse(availableInternetButtonVisible(accounts: [voluntary]))
        XCTAssertTrue(availableInternetButtonVisible(accounts: [blocked]))
    }

    func testParsesLiveDescriptionAndButtons() throws {
        let page = try XCTUnwrap(parseAvailableInternetPage(liveHTML))
        XCTAssertEqual(page.descriptionParagraphs, availableInternetDescriptionParagraphs)
        XCTAssertEqual(page.cancelLabel, "Отмена")
        XCTAssertEqual(page.connectLabel, "Подключить услугу")
        XCTAssertEqual(page.buttonLabels, ["Отмена", "Подключить услугу"])
        XCTAssertEqual(page.gosuslugiUrl, availableInternetGosuslugiURL)
        XCTAssertEqual(availableInternetFallbackPage().gosuslugiUrl, availableInternetGosuslugiURL)
        XCTAssertTrue(page.descriptionParagraphs[0].contains("социально значимые ресурсы"))
        XCTAssertTrue(page.descriptionParagraphs[1].contains("1 день"))
    }

    func testCancelDoesNotCallNetwork() throws {
        let page = try XCTUnwrap(parseAvailableInternetPage(liveHTML))
        let session = AvailableInternetSession(page: page)
        XCTAssertNil(availableInternetCancelRequest())
        session.cancel()
        XCTAssertTrue(session.closed)
        XCTAssertTrue(session.returnedToBalance)
        XCTAssertTrue(session.sentRequests.isEmpty)
    }

    func testConnectRequestIsFormedAndNotSent() throws {
        let page = try XCTUnwrap(parseAvailableInternetPage(liveHTML))
        let session = AvailableInternetSession(page: page)
        let formed = session.connect(send: false)
        XCTAssertEqual(formed.0.method, "GET")
        XCTAssertEqual(formed.0.path, "/api.php?r=internet/addSocialService")
        XCTAssertEqual(formed.1.method, "GET")
        XCTAssertEqual(formed.1.path, "/api.php?r=account/index")
        XCTAssertEqual(parseAvailableInternetConnectRequest(liveHTML), formed.0)
        XCTAssertEqual(parseAvailableInternetConnectFollowUp(liveHTML), formed.1)
        XCTAssertTrue(session.sentRequests.isEmpty)
        XCTAssertFalse(session.closed)
        XCTAssertFalse(session.returnedToBalance)
    }
}
