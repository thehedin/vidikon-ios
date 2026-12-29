import Foundation

enum DemoMode {
#if DEBUG
    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-UITestDemo")
    }
#else
    static let isEnabled: Bool = false
#endif

    static func httpResponse(url: URL, method: String, body: Data?) -> LimitedHTTP.Response? {
#if DEBUG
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
#else
        _ = (url, method, body)
        return nil
#endif
    }

    static func connectBody(url: URL, body: Data?) -> String? {
#if DEBUG
        guard isEnabled else { return nil }
        return DemoFixtures.connectBody(url: url, body: body)
#else
        _ = (url, body)
        return nil
#endif
    }
}
