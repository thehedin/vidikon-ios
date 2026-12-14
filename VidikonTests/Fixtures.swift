import Foundation
import XCTest

@testable import Vidikon

enum Fixtures {
    static func html(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        try text(name, ext: "html", file: file, line: line)
    }

    static func json(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        try text(name, ext: "json", file: file, line: line)
    }

    private static func text(
        _ name: String,
        ext: String,
        file: StaticString,
        line: UInt
    ) throws -> String {
        let bundle = Bundle(for: MoneyTests.self)
        let url = bundle.url(forResource: name, withExtension: ext)
            ?? bundle.url(forResource: name, withExtension: ext, subdirectory: "Fixtures")
        guard let url else {
            XCTFail("Нет фикстуры: \(name).\(ext)", file: file, line: line)
            throw CabinetFailure(message: "Нет фикстуры: \(name)")
        }
        return try String(contentsOf: url, encoding: .utf8)
    }
}
