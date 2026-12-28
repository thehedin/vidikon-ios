import Foundation
import SwiftSoup

enum Soup {
    static func parse(_ html: String) -> Document? {
        try? SwiftSoup.parse(html)
    }
}

extension Element {
    func sel(_ css: String) -> [Element] {
        guard let elements = try? select(css) else { return [] }
        return elements.array()
    }

    func first(_ css: String) -> Element? {
        guard let elements = try? select(css) else { return nil }
        return elements.first()
    }

    func attrText(_ name: String) -> String {
        (try? attr(name)) ?? ""
    }

    func textValue() -> String {
        (try? text()) ?? ""
    }

    func ownClassName() -> String {
        (try? className()) ?? ""
    }

    func tag() -> String {
        tagName()
    }

    func has(_ attribute: String) -> Bool {
        hasAttr(attribute)
    }
}
