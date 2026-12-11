import Foundation
import XCTest

@testable import Vidikon

enum Fixtures {
    static func html(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        let bundle = Bundle(for: MoneyTests.self)
        let url = bundle.url(forResource: name, withExtension: "html")
            ?? bundle.url(forResource: name, withExtension: "html", subdirectory: "Fixtures")
        guard let url else {
            XCTFail("Нет фикстуры: \(name).html", file: file, line: line)
            throw CabinetFailure(message: "Нет фикстуры: \(name)")
        }
        return try String(contentsOf: url, encoding: .utf8)
    }
}
