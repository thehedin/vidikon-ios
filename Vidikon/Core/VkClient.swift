import Foundation
import SwiftSoup

let vkWallPosts = 10

final class VkClient {
    // Страницу ВКонтакте vk.com отдаёт через редиректы (например, на vk.ru):
    // ведём их за транспортом, как в Android (OkHttp по умолчанию). Короткие
    // ссылки resolveVkLink ведёт вручную — linkHTTP остаётся без редиректов.
    private let pageHTTP = LimitedHTTP(requestTimeout: 30, resourceTimeout: 45, followsRedirects: true)
    private let linkHTTP = LimitedHTTP(requestTimeout: 5, resourceTimeout: 15)

    deinit {
        pageHTTP.shutdown()
        linkHTTP.shutdown()
    }
    private let maxBytes = 8 * 1024 * 1024
    private let pageURL = URL(string: "https://vk.com/wall-39755887?own=1")!
    private let fallbackPageURL = "https://vk.ru/wall-39755887?own=1"
    private let userAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/125.0 Safari/537.36"

    func latestPosts(limit: Int = vkWallPosts) async throws -> [VkPost] {
        do {
            let posts = try await loadWallPosts(from: pageURL, limit: limit)
            return await resolveLinks(posts)
        } catch is CancellationError {
            throw CancellationError()
        } catch let primaryError {
            guard let fallbackURL = URL(string: fallbackPageURL) else { throw primaryError }
            do {
                let fallback = try await loadWallPosts(from: fallbackURL, limit: limit)
                return await resolveLinks(fallback)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw primaryError
            }
        }
    }

    private func loadWallPosts(from url: URL, limit: Int) async throws -> [VkPost] {
        let response = try await pageHTTP.send(
            url: url,
            method: "GET",
            body: nil,
            headers: [
                "User-Agent": userAgent,
                "Accept-Language": "ru,en;q=0.8",
            ],
            maxBytes: maxBytes
        )
        let code = response.http.statusCode
        guard (200..<300).contains(code) else {
            throw CabinetFailure(message: "ВКонтакте вернул ошибку HTTP \(code)")
        }
        let html = decodeBody(response.data, response: response.http)
        let posts = parseWallPosts(html, limit: limit)
        // Наличие apiPrefetchCache ещё не значит, что в нём есть wall.get:
        // пустая лента без стены — сбой выдачи, а не «новостей нет».
        if posts.isEmpty && !vkWallGetPresent(html) {
            throw CabinetFailure(message: "Не удалось прочитать ленту новостей")
        }
        return posts
    }

    func parseWallPosts(_ html: String, limit: Int) -> [VkPost] {
        guard let wall = extractWallResponse(html) else { return [] }
        guard let items = wall["items"] as? [Any] else { return [] }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "dd.MM.yyyy"
        formatter.timeZone = moscowTimeZone()
        var posts: [VkPost] = []
        for element in items {
            guard let object = element as? [String: Any] else { continue }
            if let post = try? parsePost(object, formatter: formatter) {
                posts.append(post)
            }
        }
        return Array(posts.prefix(limit))
    }

    func resolveLinks(_ posts: [VkPost]) async -> [VkPost] {
        let targets = orderedVkResolutionTargets(posts.flatMap { $0.links.map(\.url) }, needsResolution: needsResolution)
        if targets.isEmpty { return posts }
        var resolved: [String: String] = [:]
        await withTaskGroup(of: (String, String).self) { group in
            for url in targets {
                group.addTask {
                    let target = (try? await self.resolveVkLink(url)) ?? url
                    return (url, target)
                }
            }
            for await pair in group {
                if pair.0 != pair.1 {
                    resolved[pair.0] = pair.1
                }
            }
        }
        return applyResolvedLinks(posts, resolved: resolved)
    }

    func applyResolvedLinks(_ posts: [VkPost], resolved: [String: String]) -> [VkPost] {
        posts.map { post in
            let source = post.text as NSString
            let builder = NSMutableString()
            var links: [VkLink] = []
            var cursor = 0
            for link in post.links.sorted(by: { $0.start < $1.start }) {
                if link.start < cursor { continue }
                if link.start > cursor {
                    builder.append(source.substring(with: NSRange(location: cursor, length: link.start - cursor)))
                }
                let finalURL = resolved[link.url]
                let label: String
                if let finalURL {
                    label = displayURL(finalURL)
                } else if link.start >= 0, link.end <= source.length, link.end >= link.start {
                    label = source.substring(with: NSRange(location: link.start, length: link.end - link.start))
                } else {
                    label = ""
                }
                let start = builder.length
                builder.append(label)
                links.append(VkLink(start: start, end: builder.length, url: finalURL ?? link.url))
                cursor = link.end
            }
            if cursor < source.length {
                builder.append(source.substring(from: cursor))
            }
            return VkPost(id: post.id, date: post.date, text: builder as String, links: links, images: post.images)
        }
    }

    func redirectTarget(status: Int, location: String?, requestURL: URL) -> String? {
        guard (300..<400).contains(status) else { return nil }
        return resolveRedirect(location: location, base: requestURL)?.absoluteString
    }

    func awayTarget(from url: URL) -> String? {
        guard url.path.contains("/away.php") else { return nil }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let to = components.queryItems?.first(where: { $0.name == "to" })?.value
        else { return nil }
        return isHTTPURL(to) ? to : nil
    }

    func needsResolution(_ url: String) -> Bool {
        guard let parsed = URL(string: url), let host = parsed.host?.lowercased() else { return false }
        if !isVkHost(host) { return false }
        return host == "vk.cc" || host == "away.vk.com" || host == "away.vk.ru" || parsed.path.contains("/away.php")
    }

    func extractRedirectTarget(html: String, requestURL: URL) -> String? {
        let fragment = String(html.prefix(16_000))
        if let document = Soup.parse(fragment) {
            let input = document.sel("input[id]").first { element in
                element.attrText("id").caseInsensitiveCompare("redir") == .orderedSame
            }?.attrText("value").trimmingCharacters(in: .whitespacesAndNewlines)
            if let input, !input.isEmpty, isHTTPURL(input) { return input }
            if let meta = document.sel("meta[http-equiv]").first(where: {
                $0.attrText("http-equiv").caseInsensitiveCompare("refresh") == .orderedSame
            }) {
                let content = meta.attrText("content")
                if let candidate = metaRefreshURL(content), isHTTPURL(candidate) { return candidate }
            }
        }
        if let components = URLComponents(url: requestURL, resolvingAgainstBaseURL: false),
           let to = components.queryItems?.first(where: { $0.name == "to" })?.value,
           !to.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           isHTTPURL(to) {
            return to
        }
        return nil
    }

    func fallbackResolvedTarget(html: String, requestURL: URL, original: String) -> String {
        if let extracted = extractRedirectTarget(html: html, requestURL: requestURL), !needsResolution(extracted) {
            return extracted
        }
        let current = requestURL.absoluteString
        if !needsResolution(current) { return current }
        return original
    }

    private func resolveVkLink(_ url: String) async throws -> String {
        let deadline = Date().addingTimeInterval(15)
        var current = url
        for _ in 0..<10 {
            if let parsed = URL(string: current), let away = awayTarget(from: parsed) {
                return away
            }
            if Date() >= deadline { return current }
            guard let currentURL = URL(string: current) else { return current }
            let response = try await linkHTTP.send(
                url: currentURL,
                method: "GET",
                body: nil,
                headers: ["User-Agent": userAgent],
                maxBytes: 64 * 1024
            )
            if let target = redirectTarget(
                status: response.http.statusCode,
                location: response.http.value(forHTTPHeaderField: "Location"),
                requestURL: currentURL
            ), let targetURL = URL(string: target) {
                if !isVkHost(targetURL.host ?? "") {
                    return target
                }
                current = target
                continue
            }
            let html = decodeBody(response.data, response: response.http)
            return fallbackResolvedTarget(html: html, requestURL: response.url, original: url)
        }
        return current
    }

    private func parsePost(_ post: [String: Any], formatter: DateFormatter) throws -> VkPost {
        let raw = (post["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if raw.isEmpty { throw VkParseSkip() }
        let decoded = ((try? Parser.unescapeEntities(raw, false)) ?? raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let built = buildText(tokenize(decoded))
        if built.0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw VkParseSkip() }
        let seconds = try requiredInt64(post, "date") ?? 0
        let id = try requiredInt(post, "id")
        let date = seconds > 0 ? formatter.string(from: Date(timeIntervalSince1970: TimeInterval(seconds))) : ""
        return VkPost(id: id, date: date, text: built.0, links: built.1, images: extractImages(post))
    }

    private func tokenize(_ raw: String) -> [(text: String, url: String?)] {
        let ns = raw as NSString
        let regex = try! NSRegularExpression(
            pattern: #"\[#alias\|([^\]|]+)\|([^\]]+)\]|\[(https?://[^\]|]+)\|([^\]]+)\]|\[#[a-z]+\d+\|([^\]]+)\]|(https?://[^\s\[\]|]+)|\[((?:id|club|public|user)\d+)\|([^\]]+)\]"#,
            options: [.caseInsensitive]
        )
        let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
        var tokens: [(String, String?)] = []
        var cursor = 0
        for match in matches {
            if match.range.location > cursor {
                tokens.append((ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)), nil))
            }
            func group(_ index: Int) -> String {
                let range = match.range(at: index)
                guard range.location != NSNotFound else { return "" }
                return ns.substring(with: range)
            }
            let token: (String, String?)
            if !group(1).isEmpty {
                token = (group(2), normalizeURL(group(1)))
            } else if !group(3).isEmpty {
                token = (group(4), normalizeURL(group(3)))
            } else if !group(5).isEmpty {
                token = (group(5), nil)
            } else if !group(7).isEmpty {
                token = (group(8), "https://vk.com/\(group(7))")
            } else {
                token = (group(6), normalizeURL(group(6)))
            }
            tokens.append(token)
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length {
            tokens.append((ns.substring(from: cursor), nil))
        }
        return tokens
    }

    private func buildText(_ tokens: [(text: String, url: String?)]) -> (String, [VkLink]) {
        let text = NSMutableString()
        var links: [VkLink] = []
        for token in tokens {
            let start = text.length
            text.append(token.text)
            if let url = token.url, !url.isEmpty, !token.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                links.append(VkLink(start: start, end: text.length, url: url))
            }
        }
        return (text as String, links)
    }

    private func normalizeURL(_ value: String) -> String {
        var raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = raw.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            while let last = raw.last, ". ,;:!?)]}".contains(last) {
                raw.removeLast()
            }
            return raw
        }
        if raw.contains(".") { return "https://\(raw)" }
        return "https://vk.com/\(raw)"
    }

    private func displayURL(_ url: String) -> String {
        guard let parts = URLComponents(string: url), let host = parts.host, !host.isEmpty else { return url }
        var base = host + parts.path
        while base.hasSuffix("/") { base.removeLast() }
        return base.isEmpty ? url : base
    }

    private func extractImages(_ post: [String: Any]) -> [String] {
        guard let attachments = post["attachments"] as? [Any] else { return [] }
        return attachments.compactMap { element in
            guard let item = element as? [String: Any], (item["type"] as? String) == "photo",
                  let photo = item["photo"] as? [String: Any],
                  let sizes = photo["sizes"] as? [Any]
            else { return nil }
            let candidates: [(String, Int)] = sizes.compactMap { sizeElement in
                guard let size = sizeElement as? [String: Any], let url = size["url"] as? String else { return nil }
                let width = (size["width"] as? NSNumber)?.intValue ?? 0
                let height = (size["height"] as? NSNumber)?.intValue ?? 0
                return (url, width * height)
            }
            if let best = candidates.filter({ (1...1_600_000).contains($0.1) }).max(by: { $0.1 < $1.1 }) {
                return best.0
            }
            return candidates.min(by: { $0.1 < $1.1 })?.0
        }
    }

    private func metaRefreshURL(_ content: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"(?i)url\s*=\s*(.+)$"#) else { return nil }
        let range = NSRange(content.startIndex..<content.endIndex, in: content)
        guard let match = regex.firstMatch(in: content, range: range), match.numberOfRanges > 1 else { return nil }
        let group = match.range(at: 1)
        guard group.location != NSNotFound, let swift = Range(group, in: content) else { return nil }
        var candidate = String(content[swift]).trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.hasSuffix(";") { candidate.removeLast() }
        candidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        candidate = candidate.trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
        candidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        return candidate.isEmpty ? nil : candidate
    }

    private func isHTTPURL(_ value: String) -> Bool {
        let lower = value.lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://")
    }

    private func isVkHost(_ host: String) -> Bool {
        let clean = host.lowercased()
        return clean == "vk.cc" || clean == "vk.com" || clean == "vk.ru" || clean == "vkontakte.ru"
            || clean.hasSuffix(".vk.com") || clean.hasSuffix(".vk.ru") || clean.hasSuffix(".vkontakte.ru")
    }

    private func requiredInt(_ object: [String: Any], _ key: String) throws -> Int? {
        guard let value = object[key] else { return nil }
        if value is NSNull { return nil }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
            throw CabinetFailure(message: "Битый пост")
        }
        return number.intValue
    }

    private func requiredInt64(_ object: [String: Any], _ key: String) throws -> Int64? {
        guard let value = object[key] else { return nil }
        if value is NSNull { return nil }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
            throw CabinetFailure(message: "Битый пост")
        }
        return number.int64Value
    }
}

/// Ссылки для resolve идут в порядке ленты, без случайного порядка Set.
func orderedVkResolutionTargets(
    _ urls: [String],
    needsResolution: (String) -> Bool,
    limit: Int = 20
) -> [String] {
    var seen = Set<String>()
    let ordered = urls.filter { needsResolution($0) && seen.insert($0).inserted }
    return Array(ordered.prefix(limit))
}

/// Gson в lenient-режиме принимает целые с ведущими нулями (`000`). JSONSerialization — нет.
func normalizeLenientJSONNumbers(_ json: String) -> String {
    var output = ""
    output.reserveCapacity(json.count)
    var inString = false
    var escaped = false
    var index = json.startIndex
    while index < json.endIndex {
        let character = json[index]
        if inString {
            output.append(character)
            if escaped {
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "\"" {
                inString = false
            }
            index = json.index(after: index)
            continue
        }
        if character == "\"" {
            inString = true
            output.append(character)
            index = json.index(after: index)
            continue
        }
        if character == "-" || character.isNumber {
            var end = json.index(after: index)
            while end < json.endIndex {
                let next = json[end]
                if next.isNumber || next == "." || next == "e" || next == "E" || next == "+" || next == "-" {
                    end = json.index(after: end)
                    continue
                }
                break
            }
            let token = String(json[index..<end])
            output.append(stripLeadingZeroes(token))
            index = end
            continue
        }
        output.append(character)
        index = json.index(after: index)
    }
    return output
}

private func stripLeadingZeroes(_ token: String) -> String {
    let negative = token.hasPrefix("-")
    let body = negative ? String(token.dropFirst()) : token
    guard body.count > 1, body.hasPrefix("0"), body.dropFirst().first?.isNumber == true,
          !body.contains("."), !body.contains("e"), !body.contains("E")
    else { return token }
    let stripped = body.drop { $0 == "0" }
    let digits = stripped.isEmpty ? "0" : String(stripped)
    return (negative ? "-" : "") + digits
}

/// В кэше есть именно wall.get с массивом items, а не любой apiPrefetchCache.
func vkWallGetPresent(_ html: String) -> Bool {
    extractWallResponse(html) != nil
}

func extractWallResponse(_ html: String) -> [String: Any]? {
    for cache in extractPrefetchCacheArrays(html) {
        if let wall = cache.compactMap({ element -> [String: Any]? in
            guard let object = element as? [String: Any] else { return nil }
            guard (object["method"] as? String) == "wall.get" else { return nil }
            return object["response"] as? [String: Any]
        }).first, wall["items"] is [Any] {
            return wall
        }
    }
    return nil
}

func extractPrefetchCacheArrays(_ html: String) -> [[Any]] {
    var result: [[Any]] = []
    var from = html.startIndex
    let marker = "apiPrefetchCache"
    while from < html.endIndex, let markerRange = html.range(of: marker, range: from..<html.endIndex) {
        if let arrayStart = indexOfArrayStart(html, after: markerRange.upperBound),
           let array = parseJSONArray(at: arrayStart, in: html) {
            result.append(array)
        }
        from = markerRange.upperBound
    }
    return result
}

private func indexOfArrayStart(_ html: String, after markerEnd: String.Index) -> String.Index? {
    var i = markerEnd
    while i < html.endIndex, html[i].isWhitespace { i = html.index(after: i) }
    guard i < html.endIndex else { return nil }
    if html[i] == "\"" {
        i = html.index(after: i)
        while i < html.endIndex, html[i].isWhitespace { i = html.index(after: i) }
        guard i < html.endIndex else { return nil }
    }
    let sep = html[i]
    guard sep == ":" || sep == "=" else { return nil }
    i = html.index(after: i)
    while i < html.endIndex, html[i].isWhitespace { i = html.index(after: i) }
    guard i < html.endIndex, html[i] == "[" else { return nil }
    return i
}

private func parseJSONArray(at start: String.Index, in html: String) -> [Any]? {
    guard let json = extractBalancedJSON(from: start, in: html, open: "[", close: "]") else { return nil }
    let normalized = normalizeLenientJSONNumbers(json)
    guard let data = normalized.data(using: .utf8),
          let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
          let array = value as? [Any]
    else { return nil }
    return array
}

private func extractBalancedJSON(from start: String.Index, in html: String, open: Character, close: Character) -> String? {
    guard start < html.endIndex, html[start] == open else { return nil }
    let slice = html[start...]
    var depth = 0
    var inString = false
    var escaped = false
    var end: String.Index?
    var index = slice.startIndex
    while index < slice.endIndex {
        let character = slice[index]
        if inString {
            if escaped {
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "\"" {
                inString = false
            }
        } else if character == "\"" {
            inString = true
        } else if character == open {
            depth += 1
        } else if character == close {
            depth -= 1
            if depth == 0 {
                end = slice.index(after: index)
                break
            }
        }
        index = slice.index(after: index)
    }
    guard let end else { return nil }
    return String(slice[..<end])
}

private struct VkParseSkip: Error {}
