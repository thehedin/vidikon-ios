import SwiftUI
import WebKit

private let paymentCabinetHost = "cabinet.vidikon.tv"

func paymentReturnClosesWindow(mainFrame: Bool, host: String?) -> Bool {
    mainFrame && host?.lowercased() == paymentCabinetHost
}

func paymentNavigationMarksProgress(
    mainFrame: Bool,
    targetHost: String?,
    startHost: String?,
    navigationTypeIsOther: Bool
) -> Bool {
    guard mainFrame else { return false }
    let target = targetHost?.lowercased()
    let start = startHost?.lowercased()
    if let target, target != start, target != paymentCabinetHost {
        return true
    }
    return !navigationTypeIsOther
}

func paymentProgressResetsOnURLChange(previous: String?, next: String) -> Bool {
    previous != next
}

/**
 * Нативное окно оплаты: шлюз открывается внутри приложения, поэтому
 * «вернуться в магазин» не выбрасывает пользователя в браузер. Ввод карты
 * остаётся на HTTPS-странице шлюза — приложение ввод не читает.
 *
 * Навигация: https загружаем в окне (страницы 3-D Secure банков тоже нужны),
 * возврат шлюза на домен кабинета закрывает окно и запускает проверку
 * зачисления, прочие схемы (http, intent, javascript) не открываем.
 */
struct PaymentGatewayScreen: View {
    let url: String
    let onClose: (Bool) -> Void

    @State private var progressed = false
    @State private var loading = true
    @State private var holder = PaymentWebViewHolder()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Закрыть") { onClose(progressed) }
                    .foregroundColor(.white)
                Text("Оплата")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                Color.clear.frame(width: 64, height: 1)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
            .background(VidikonPalette.headerBlue)
            if loading {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .padding(.vertical, 6)
            }
            PaymentWebView(
                urlString: url,
                holder: holder,
                progressed: $progressed,
                onProgressed: { progressed = true },
                onReturnToCabinet: {
                    // Возврат шлюза на кабинет: платёжная сессия завершена.
                    progressed = true
                    onClose(progressed)
                },
                loading: $loading
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Button {
                onClose(progressed)
            } label: {
                Text("Закрыть")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .background(Capsule().fill(VidikonPalette.primary))
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(VidikonPalette.canvas)
    }
}

/// Хранилище созданного WKWebView: окно перезагружает страницу только раз.
final class PaymentWebViewHolder {
    var webView: WKWebView?
}

private struct PaymentWebView: UIViewRepresentable {
    let urlString: String
    let holder: PaymentWebViewHolder
    @Binding var progressed: Bool
    let onProgressed: () -> Void
    let onReturnToCabinet: () -> Void
    @Binding var loading: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = paymentGatewayUsesPersistentStore() ? .default() : .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        holder.webView = view
        // Обычная (не-async) загрузка: iOS 27 подменяет load(URL) на новый
        // async-оверлоад, который недоступен на целевой версии.
        view.load(URLRequest(url: URL(string: urlString) ?? URL(string: "about:blank")!))
        context.coordinator.loadedURL = urlString
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.parent = self
        // Пока окно открыто, URL шлюза мог смениться: пустой update оставлял
        // старую страницу.
        guard context.coordinator.loadedURL != urlString,
              let url = URL(string: urlString)
        else { return }
        // Новый адрес шлюза — прежний прогресс оплаты к нему не относится.
        progressed = false
        context.coordinator.loadedURL = urlString
        view.load(URLRequest(url: url))
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: PaymentWebView
        var loadedURL: String?

        init(_ parent: PaymentWebView) {
            self.parent = parent
        }

        /// target=_blank и окна 3-D Secure: грузим https в том же WebView.
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            guard let url = navigationAction.request.url,
                  url.scheme?.lowercased() == "https"
            else { return nil }
            parent.onProgressed()
            webView.load(URLRequest(url: url))
            return nil
        }

        private func handleNavigation(
            _ target: URL?,
            _ mainFrame: Bool,
            _ navigationType: WKNavigationType
        ) -> WKNavigationActionPolicy {
            guard let target else { return .cancel }
            let startHost = URL(string: parent.urlString)?.host?.lowercased()
            let targetHost = target.host?.lowercased()
            // Первый уход главного фрейма на другой хост считаем прогрессом
            // даже для редиректа (.other): иначе 3-D Secure не отмечался бы.
            if paymentNavigationMarksProgress(
                mainFrame: mainFrame,
                targetHost: targetHost,
                startHost: startHost,
                navigationTypeIsOther: navigationType == .other
            ) {
                parent.onProgressed()
            }
            if paymentReturnClosesWindow(mainFrame: mainFrame, host: targetHost) {
                // Возврат шлюза на кабинет только в главном фрейме закрывает окно.
                parent.onReturnToCabinet()
                return .cancel
            }
            if mainFrame, target.scheme?.lowercased() != "https" {
                // http и прочие схемы не открываем ни в окне, ни снаружи.
                return .cancel
            }
            return .allow
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            let mainFrame = navigationAction.targetFrame?.isMainFrame == true
            decisionHandler(
                handleNavigation(
                    navigationAction.request.url,
                    mainFrame,
                    navigationAction.navigationType
                )
            )
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.loading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.loading = false
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            parent.loading = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            parent.loading = false
        }

        // MARK: Диалоги JavaScript (WKWebView без делегата их молча глотает)

        func webView(
            _ webView: WKWebView,
            runJavaScriptAlertPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping () -> Void
        ) {
            let done = JavaScriptAlertCompletion(completionHandler)
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "ОК", style: .default) { _ in done.fire() })
            JavaScriptAlertGate.shared.present(alert, completion: done, from: webView, nestedUnderAlert: false)
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptConfirmPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (Bool) -> Void
        ) {
            let done = JavaScriptAlertCompletion { completionHandler(false) }
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "ОК", style: .default) { _ in done.resolve { completionHandler(true) } })
            alert.addAction(UIAlertAction(title: "Отмена", style: .cancel) { _ in done.fire() })
            JavaScriptAlertGate.shared.present(alert, completion: done, from: webView, nestedUnderAlert: false)
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptTextInputPanelWithPrompt prompt: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (String?) -> Void
        ) {
            let done = JavaScriptAlertCompletion { completionHandler(nil) }
            let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
            alert.addTextField { field in field.placeholder = prompt }
            alert.addAction(UIAlertAction(title: "ОК", style: .default) { _ in
                done.resolve { completionHandler(alert.textFields?.first?.text) }
            })
            alert.addAction(UIAlertAction(title: "Отмена", style: .cancel) { _ in done.fire() })
            JavaScriptAlertGate.shared.present(alert, completion: done, from: webView, nestedUnderAlert: false)
        }
    }
}

/**
 * Итог оплаты: крупный статус, свежий баланс при зачислении и кнопка
 * возврата на вкладку «Баланс» (вкладка уже выбрана при закрытии окна).
 */
struct PaymentResultScreen: View {
    let result: PaymentResult
    let onClose: () -> Void

    var body: some View {
        VStack {
            Spacer().frame(height: 56)
            Text(result.credited ? "Выполнен" : "Ожидание зачисления…")
                .font(.system(size: 26, weight: .bold))
                .foregroundColor(result.credited ? VidikonPalette.primary : VidikonPalette.ink)
                .multilineTextAlignment(.center)
            if let amount = result.amount, !amount.isEmpty {
                Spacer().frame(height: 14)
                Text(amount)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundColor(VidikonPalette.ink)
            }
            Spacer().frame(height: 10)
            if result.credited {
                Text("Платёж на сумму \(result.amount ?? "") зачислен на баланс")
                    .font(.system(size: 16))
                    .foregroundColor(VidikonPalette.ink)
                    .multilineTextAlignment(.center)
                Spacer().frame(height: 6)
                Text("Баланс: \(result.balance ?? "")")
                    .font(.system(size: 20))
                    .foregroundColor(VidikonPalette.ink)
                    .multilineTextAlignment(.center)
            } else {
                Text("Проверяем автоматически, пока открыто это окно")
                    .font(.system(size: 16))
                    .foregroundColor(VidikonPalette.onSurfaceVariant)
                    .multilineTextAlignment(.center)
            }
            Spacer()
            Button {
                onClose()
            } label: {
                Text("К балансу")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .background(Capsule().fill(VidikonPalette.primary))
            .padding(.bottom, 24)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VidikonPalette.canvas.ignoresSafeArea())
    }
}
