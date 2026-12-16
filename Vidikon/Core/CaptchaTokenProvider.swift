import WebKit

/**
 * Минтер токенов reCAPTCHA v3 для форм подключения на сайте провайдера.
 *
 * Сервер сайта проверяет токен (проверено: пустой токен форма отвергает),
 * а получить его в нативном коде нельзя — только в браузерном окружении.
 * Поэтому используется скрытый WKWebView: он раз открывает страницу сайта,
 * где Elementor уже загрузил grecaptcha и отрисовал виджет, и выполняет
 * grecaptcha.execute. Токен одноразовый и живёт около двух минут, поэтому
 * выпускается непосредственно перед отправкой каждой формы.
 */
@MainActor
final class CaptchaTokenProvider {
    static let shared = CaptchaTokenProvider()

    private static let pageURL = URL(string: "https://vidikon.tv/internet/")!
    private static let mintTimeout: TimeInterval = 45
    private static let readyTimeout: TimeInterval = 40
    private static let pollInterval: UInt64 = 350_000_000

    private var webView: WKWebView?
    private var pageReady = false

    private init() {}

    /** Токен (action «Form»); nil — страница или капча недоступны. */
    func token() async -> String? {
        guard let view = ensureWebView() else { return nil }
        return await withTaskGroup(of: String?.self) { group in
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(Self.mintTimeout * 1_000_000_000))
                return nil
            }
            group.addTask {
                await self.mintTokenFlow(view: view)
            }
            let result = await group.next() ?? nil
            group.cancelAll()
            return result
        }
    }

    private func ensureWebView() -> WKWebView? {
        if let webView { return webView }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1080, height: 2400), configuration: configuration)
        // WebView не в иерархии видов — JS и загрузка страниц работают и так.
        webView = view
        return view
    }

    private func mintTokenFlow(view: WKWebView) async -> String? {
        guard await ensurePageReady(view: view) else { return nil }
        let script = """
        (function(){
          return new Promise(function(resolve){
            try {
              var ids = Object.keys(window.___grecaptcha_cfg.clients || {});
              if (!ids.length) { resolve(JSON.stringify({ok:false,error:'no-widget'})); return; }
              grecaptcha.execute(Number(ids[0])).then(
                function(token){ resolve(JSON.stringify({ok:true,token:token})); },
                function(error){ resolve(JSON.stringify({ok:false,error:String(error)})); }
              );
            } catch (error) {
              resolve(JSON.stringify({ok:false,error:String(error)}));
            }
          });
        })()
        """
        guard let raw = try? await view.evaluateJavaScript(script) else { return nil }
        return Self.parseMintResult(raw)
    }

    private func ensurePageReady(view: WKWebView) async -> Bool {
        if pageReady {
            if await isRecaptchaReady(view: view) { return true }
        }
        pageReady = false
        loadPage(view)
        let deadline = Date().addingTimeInterval(Self.readyTimeout)
        while Date() < deadline {
            if await isRecaptchaReady(view: view) {
                pageReady = true
                return true
            }
            try? await Task.sleep(nanoseconds: Self.pollInterval)
        }
        return false
    }

    /**
     * Загрузка страницы: обычная (не async) функция — иначе Swift в async
     * контексте выбрал бы новый async-оверлоад load(_:), доступный только
     * с iOS 27.
     */
    private func loadPage(_ view: WKWebView) {
        view.load(URLRequest(url: Self.pageURL))
    }

    private func isRecaptchaReady(view: WKWebView) async -> Bool {
        let script = "typeof grecaptcha !== 'undefined' && window.___grecaptcha_cfg !== undefined && Object.keys(window.___grecaptcha_cfg.clients).length > 0"
        guard let result = try? await view.evaluateJavaScript(script) else { return false }
        return (result as? Bool) ?? false
    }

    /** Ответ evaluateJavaScript — строка JSON внутри строки. */
    nonisolated static func parseMintResult(_ raw: Any) -> String? {
        var payload = raw
        // Swift может вернуть строку JSON как String — распаковываем второй слой.
        if let text = raw as? String,
           let data = text.data(using: .utf8),
           let inner = try? JSONSerialization.jsonObject(with: data) {
            payload = inner
        }
        guard let dict = payload as? [String: Any],
              (dict["ok"] as? Bool) == true,
              let token = dict["token"] as? String
        else { return nil }
        return token
    }
}
