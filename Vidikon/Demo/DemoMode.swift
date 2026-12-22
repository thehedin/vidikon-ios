#if DEBUG
import Foundation

enum DemoMode {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-UITestDemo")
    }

    static func httpResponse(url: URL, method: String, body: Data?) -> LimitedHTTP.Response? {
        guard isEnabled else { return nil }
        guard let payload = DemoFixtures.payload(url: url, method: method, body: body) else { return nil }
        let responseURL = DemoFixtures.responseURL(for: url, method: method)
        let response = HTTPURLResponse(
            url: responseURL,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": payload.contentType]
        )!
        return LimitedHTTP.Response(data: Data(payload.body.utf8), http: response, url: responseURL)
    }

    static func connectBody(url: URL, body: Data?) -> String? {
        guard isEnabled else { return nil }
        return DemoFixtures.connectBody(url: url, body: body)
    }
}
#endif
