#if DEBUG
import Foundation

enum DemoFixtures {
    struct Payload {
        var body: String
        var contentType: String
    }

    static func responseURL(for url: URL, method: String) -> URL {
        let path = url.path + (url.query.map { "?\($0)" } ?? "")
        if path.contains("site/login") && method == "POST" {
            return URL(string: "https://cabinet.vidikon.tv/api.php?r=account/index") ?? url
        }
        return url
    }

    static func payload(url: URL, method: String, body: Data?) -> Payload? {
        let host = url.host?.lowercased() ?? ""
        let path = url.path + (url.query.map { "?\($0)" } ?? "")
        if host.contains("cabinet.vidikon.tv") {
            return cabinet(path: path, method: method)
        }
        if host.contains("vk.ru") || host.contains("vk.com") {
            return vk(url: url, path: path)
        }
        return Payload(body: "<html></html>", contentType: "text/html; charset=utf-8")
    }

    static func connectBody(url: URL, body: Data?) -> String? {
        let host = url.host?.lowercased() ?? ""
        guard host.contains("vidikon.tv") else { return nil }
        if url.path.contains("admin-ajax.php") {
            let text = body.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            if text.contains("action=city") || text.contains("action%3Dcity") {
                return #"[{"id":"ул Примерная","text":"ул Примерная"}]"#
            }
            return #"{"success":true,"data":{"message":"Заявка принята"}}"#
        }
        return """
        <!DOCTYPE html><html><body>
        <script>const AddressDB = {"Примерная":["д. 1"]}</script>
        </body></html>
        """
    }

    private static func cabinet(path: String, method: String) -> Payload {
        if path.contains("site/login") && method == "POST" {
            return html(accountIndex)
        }
        if path.contains("account/vgroups") {
            return Payload(body: vgroupsJSON, contentType: "application/json; charset=utf-8")
        }
        if path.contains("account/index") {
            return html(accountIndex)
        }
        if path.contains("profile/index") {
            return html(profile)
        }
        if path.contains("payment/promisedhistory") {
            return html(promisedHistory)
        }
        if path.contains("payment/history") {
            return html(paymentHistory)
        }
        if path.contains("invoice/info") {
            return html(invoiceInfo)
        }
        if path.contains("invoice/charges") {
            return html(invoiceCharges)
        }
        if path.contains("internet/availableInternet") {
            return html(availableInternetPage)
        }
        if path.contains("payment/pay") {
            return html(paymentForm)
        }
        if path == "/" || path.hasPrefix("/?") || path.contains("site/login") {
            return html(loginPage)
        }
        return html(accountIndex)
    }

    private static func vk(url: URL, path: String) -> Payload {
        if path.contains("market.getAlbums") {
            return Payload(body: marketAlbums, contentType: "application/json; charset=utf-8")
        }
        if path.contains("market.get") {
            return Payload(body: marketProducts, contentType: "application/json; charset=utf-8")
        }
        if url.absoluteString.contains("market-39755887") {
            return html(#"<html><body><script>{"access_token":"anonym.DemoToken.payload.sig"}</script></body></html>"#)
        }
        return html(vkWall)
    }

    private static func html(_ body: String) -> Payload {
        Payload(body: body, contentType: "text/html; charset=utf-8")
    }

    private static let loginPage = """
    <html><body>
    <form>
      <input type="hidden" name="YII_CSRF_TOKEN" value="demo-csrf">
      <input type="text" name="LoginForm[login]" value="">
    </form>
    </body></html>
    """

    private static let accountIndex = """
    <html><body>
    <div class="balance-home">1 500,00 руб.</div>
    <a class="show-vgroups" id="agr-000000" url="https://cabinet.vidikon.tv/api.php?r=account/vgroups" crf="demo-csrf">услуги</a>
    </body></html>
    """

    private static let vgroupsJSON = """
    {"body":[{"login":"ivanov","tarifdescr":"Интернет-700 700 Мбит/с","rent":"820,00","state":"Активна","address":"г. Рязань, ул. Примерная, д. 1, кв. 1"}]}
    """

    private static let profile = """
    <html><body>
    <div class="panel-form-table"><div class="panel-form-item-label">ФИО</div><div class="panel-form-item-value"><strong>Иванов Иван Иванович</strong></div></div>
    <div class="panel-form-table"><div class="panel-form-item-label">Мобильный телефон</div><div class="panel-form-item-value"><strong>+7 900 000-00-00</strong></div></div>
    <div class="panel-form-table"><div class="panel-form-item-label">Адрес регистрации</div><div class="panel-form-item-value"><strong>г. Рязань, ул. Примерная, д. 1, кв. 1</strong></div></div>
    </body></html>
    """

    private static let paymentHistory = """
    <html><body>
    <table class="panel-grid panel-grid-statistics">
      <thead><tr><th>Дата</th><th>Сумма</th><th>Состояние</th><th>Способ платежа</th></tr></thead>
      <tbody>
        <tr><td>4 декабря 2026</td><td>1 500,00 руб.</td><td>Принят</td><td>Касса</td></tr>
        <tr><td>4 ноября 2026</td><td>820,00 руб.</td><td>Принят</td><td>Касса</td></tr>
        <tr><td>4 октября 2026</td><td>820,00 руб.</td><td>Принят</td><td>Касса</td></tr>
      </tbody>
    </table>
    </body></html>
    """

    private static let promisedHistory = """
    <html><body>
    <table class="panel-grid panel-grid-statistics">
      <thead><tr><th>Дата</th><th>Сумма</th><th>Статус</th></tr></thead>
      <tbody></tbody>
    </table>
    </body></html>
    """

    private static let invoiceInfo = """
    <html><body>
    <div class="panel-form-table">
      <div class="panel-form-item-label"><p>Поступившие платежи в текущем месяце:</p></div>
      <div class="panel-form-item-value"><strong>0,00 руб.</strong></div>
    </div>
    <div class="panel-form-table">
      <div class="panel-form-item-label"><p>Расход в текущем месяце:</p></div>
      <div class="panel-form-item-value"><strong>299,00 руб.</strong></div>
    </div>
    </body></html>
    """

    private static let invoiceCharges = """
    <html><body>
    <select id="params_1_agrmid">
      <option value="0">Все договоры</option>
      <option value="37972" selected="selected">175743</option>
    </select>
    <select id="params_1_vgid">
      <option value="0">Все учетные записи</option>
      <option value="62187" selected="selected">demo-account</option>
    </select>
    <script type="text/javascript">new MonthField({"id":"params_1_period","name":"params[1][period]","value":"2027-01-01"});</script>
    <table class="panel panel-grid">
      <tbody>
        <tr class="grid-head"><th>Тариф</th><th>Абонентская плата</th><th>Превышение</th></tr>
        <tr><td data-label="Тариф">Интернет-100 + ТВ</td><td data-label="Абонентская плата">299,00 руб.</td><td data-label="Превышение">0,00 руб.</td></tr>
      </tbody>
    </table>
    </body></html>
    """

    private static let availableInternetPage = """
    <html><body>
    <div id="popbox-auto-1" class="popbox popbox-modal">
      <div style="padding: 3px;color: black">
        Услуга «Доступный интернет» позволяет посещать социально значимые ресурсы, даже если учётная запись заблокирована. При этом не будет списываться оплата и расходоваться трафик. Список доступных ресурсов размещён на сайте «Госуслуги».
      </div>
      <div style="padding: 3px;">
        Во время действия услуги «Доступный интернет» посетить другие ресурсы будет нельзя. Услуга действует 1 день, после чего автоматически отключается.
      </div>
      <button class="social_service_btn_popup_close">Отмена</button>
      <button class="social_service_btn_popup_ok">Подключить услугу</button>
    </div>
    <script>
    jQuery.ajax({ url: "api.php?r=internet/addSocialService", dataType: "json", type: "get" });
    </script>
    </body></html>
    """

    private static let paymentForm = """
    <html><body>
    <input type="hidden" name="YII_CSRF_TOKEN" value="demo-csrf">
    <input id="params_2_agrmid" value="000000">
    <input id="params_2_sum" value="820">
    <select id="locationsList"><option selected>000000</option></select>
    <script>minAmount = 10</script>
    </body></html>
    """

    private static let marketAlbums = """
    {"response":{"items":[{"id":1,"title":"Интернет","count":1,"photo":{"sizes":[{"width":300,"url":"https://example.invalid/cover.jpg"}]}}]}}
    """

    private static let marketProducts = """
    {"response":{"items":[{"id":700,"title":"Интернет-700 700 Мбит/с","description":"Домашний интернет 700 Мбит/с","price":{"text":"820 ₽"}}]}}
    """

    private static let vkWall = """
    <html><body><script>
    {"apiPrefetchCache":[{"method":"wall.get","response":{"items":[
      {"id":1,"date":1766275200,"text":"Плановые работы на сети 23 декабря с 02:00 до 04:00."},
      {"id":2,"date":1766188800,"text":"В праздничные дни поддержка работает с 9:00 до 21:00."}
    ]}}]}
    </script></body></html>
    """
}
#endif
