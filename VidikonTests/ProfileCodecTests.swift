import XCTest
@testable import Vidikon

final class ProfileCodecTests: XCTestCase {
    private func profile(
        id: String,
        login: String,
        password: String = "secret",
        contract: String? = nil,
        address: String? = nil,
        phone: String? = nil,
        fio: String? = nil,
        balance: String? = nil,
        currency: String? = nil,
        updatedAt: Int64 = 0
    ) -> Profile {
        Profile(
            id: id,
            login: login,
            password: password,
            contract: contract,
            address: address,
            phone: phone,
            fio: fio,
            balance: balance,
            currency: currency,
            updatedAt: updatedAt
        )
    }

    func testRoundTripKeepsAllFields() {
        let source = profile(
            id: "id-1",
            login: " user ",
            contract: "Договор 42",
            address: "ул. Ленина, д. 1, кв. 2",
            fio: "Иванов Иван",
            balance: "123.45",
            currency: "₽",
            updatedAt: 1_700_000_000_000
        )
        let restored = ProfileCodec.decode(ProfileCodec.encode(ProfileState(profiles: [source], activeId: source.id)))
        XCTAssertEqual(restored.profiles, [source.replacing(login: "user")])
        XCTAssertEqual(restored.activeId, source.id)
    }

    func testBlankOrMissingDataGivesEmptyState() {
        XCTAssertEqual(ProfileCodec.decode(nil), ProfileState())
        XCTAssertEqual(ProfileCodec.decode(""), ProfileState())
        XCTAssertEqual(ProfileCodec.decode("   "), ProfileState())
        XCTAssertFalse(ProfileCodec.inspect(nil).damaged)
        XCTAssertTrue(ProfileCodec.inspect("").damaged)
        XCTAssertTrue(ProfileCodec.inspect("   ").damaged)
    }

    func testCorruptedJsonDoesNotThrow() {
        XCTAssertEqual(ProfileCodec.decode("{not json"), ProfileState())
        XCTAssertEqual(ProfileCodec.decode("null"), ProfileState())
        XCTAssertEqual(ProfileCodec.decode("[]"), ProfileState())
    }

    func testStrictDecodeDistinguishesMissingDataFromCorruption() {
        XCTAssertEqual(ProfileCodec.decodeOrNull(nil), ProfileState())
        XCTAssertNil(ProfileCodec.decodeOrNull(""))
        XCTAssertEqual(ProfileCodec.decodeOrNull(ProfileCodec.encode(ProfileState())), ProfileState())
        XCTAssertNil(ProfileCodec.decodeOrNull("{not json"))
        XCTAssertNil(ProfileCodec.decodeOrNull("null"))
        XCTAssertNil(ProfileCodec.decodeOrNull("[]"))
    }

    func testNewerFormatVersionIsRejected() {
        XCTAssertNil(ProfileCodec.decodeOrNull(#"{"version":3,"profiles":[]}"#))
        XCTAssertNil(ProfileCodec.decodeOrNull(
            #"{"version":3,"profiles":[{"id":"1","login":"a","password":"p"}]}"#
        ))
        let inspected = ProfileCodec.inspect(#"{"version":3,"profiles":[{"id":"1","login":"a","password":"p"}]}"#)
        XCTAssertTrue(inspected.damaged)
        XCTAssertTrue(inspected.unknownVersion)
        XCTAssertTrue(inspected.state.profiles.isEmpty)
    }

    func testLegacyVersionOneStillDecodes() {
        let inspected = ProfileCodec.inspect(
            #"{"version":1,"activeId":"1","profiles":[{"id":"1","login":"a","password":"p"}]}"#
        )
        XCTAssertFalse(inspected.damaged)
        XCTAssertEqual(inspected.state.profiles.map(\.id), ["1"])
        XCTAssertEqual(inspected.state.activeId, "1")
    }

    func testPartialDamageKeepsSurvivorsAndSetsFlag() {
        let raw = """
        {"version":1,"activeId":"ok","profiles":[
          {"id":"broken","login":"x"},
          {"id":"ok","login":"good","password":"p"}
        ]}
        """
        let inspected = ProfileCodec.inspect(raw)
        XCTAssertTrue(inspected.damaged)
        XCTAssertEqual(inspected.state.profiles.map(\.id), ["ok"])
        XCTAssertEqual(inspected.state.activeId, "ok")
    }

    func testInvalidIdsDoNotDropTheRest() {
        let raw = """
        {"version":2,"profiles":[
          {"id":"","login":"no-id","password":"p"},
          {"id":"ok","login":"good","password":"p"}
        ]}
        """
        let inspected = ProfileCodec.inspect(raw)
        XCTAssertTrue(inspected.damaged)
        XCTAssertEqual(inspected.state.profiles.map(\.id), ["ok"])
    }

    func testEntriesExistButNoneRecognizedIsCorruption() {
        XCTAssertNil(ProfileCodec.decodeOrNull(#"{"version":1,"profiles":[{"bad":1}]}"#))
        XCTAssertNil(ProfileCodec.decodeOrNull(#"{"version":1,"profiles":[{"id":"1"}]}"#))
    }

    func testProfileDescriptionDoesNotExposePassword() {
        let text = String(describing: profile(id: "1", login: "user", password: "super-secret"))
        XCTAssertTrue(text.contains("user"))
        XCTAssertFalse(text.contains("super-secret"))
    }

    func testEntriesWithoutRequiredFieldsAreDropped() {
        let raw = """
        {"version":1,"activeId":"ok","profiles":[
          {"id":"no-login","password":"p"},
          {"id":"no-password","login":"login"},
          {"login":"no-id","password":"p"},
          {"id":"ok","login":"good","password":"p"}
        ]}
        """
        let state = ProfileCodec.decode(raw)
        XCTAssertEqual(state.profiles.map(\.id), ["ok"])
        XCTAssertEqual(state.activeId, "ok")
        XCTAssertEqual(state.profiles.first?.updatedAt, 0)
        XCTAssertTrue(ProfileCodec.inspect(raw).damaged)
    }

    func testOneBrokenEntryDoesNotDropTheRest() {
        let raw = """
        {"version":1,"activeId":"ok","profiles":[
          "not-a-profile",
          {"id":"ok","login":"good","password":"p"}
        ]}
        """
        let state = ProfileCodec.decode(raw)
        XCTAssertEqual(state.profiles.map(\.id), ["ok"])
        XCTAssertEqual(state.activeId, "ok")
        XCTAssertTrue(ProfileCodec.inspect(raw).damaged)
    }

    func testDuplicateLoginsAreKeptOnceIgnoringCaseAndSpaces() {
        let raw = """
        {"version":1,"profiles":[
          {"id":"1","login":" User ","password":"p"},
          {"id":"2","login":"user","password":"p"},
          {"id":"3","login":"user2","password":"p"}
        ]}
        """
        let state = ProfileCodec.decode(raw)
        XCTAssertEqual(state.profiles.map(\.id), ["1", "3"])
        XCTAssertEqual(state.activeId, "1")
    }

    func testDuplicateIdsAreKeptOnce() {
        let raw = """
        {"version":1,"profiles":[
          {"id":"1","login":"a","password":"p"},
          {"id":"1","login":"b","password":"p"}
        ]}
        """
        let state = ProfileCodec.decode(raw)
        XCTAssertEqual(state.profiles.count, 1)
        XCTAssertEqual(state.profiles.first?.login, "a")
    }

    func testProfileListIsLimited() {
        let many = (1...12).map { profile(id: "id-\($0)", login: "login-\($0)") }
        let state = ProfileRules.sanitize(many, activeId: "id-12")
        XCTAssertEqual(state.profiles.count, ProfileRules.maxProfiles)
        XCTAssertEqual(state.profiles.first?.id, "id-1")
        XCTAssertEqual(state.profiles.last?.id, "id-10")
        XCTAssertEqual(state.activeId, "id-1")
    }

    func testInvalidActiveIdFallsBackToFirstProfile() {
        let state = ProfileRules.sanitize(
            [profile(id: "1", login: "a"), profile(id: "2", login: "b")],
            activeId: "missing"
        )
        XCTAssertEqual(state.activeId, "1")
    }

    func testMissingActiveIdFallsBackToFirstProfile() {
        let state = ProfileRules.sanitize(
            [profile(id: "1", login: "a"), profile(id: "2", login: "b")],
            activeId: nil
        )
        XCTAssertEqual(state.activeId, "1")
    }

    func testSanitizeTrimsLoginAndId() {
        let state = ProfileRules.sanitize([profile(id: " 1 ", login: " user ")], activeId: nil)
        XCTAssertEqual(state.profiles.first?.id, "1")
        XCTAssertEqual(state.profiles.first?.login, "user")
    }

    func testEmptyStateHasNoActiveProfile() {
        let state = ProfileCodec.decode(ProfileCodec.encode(ProfileState()))
        XCTAssertTrue(state.profiles.isEmpty)
        XCTAssertNil(state.activeId)
        XCTAssertNil(state.active)
    }
}

private extension Profile {
    func replacing(login: String) -> Profile {
        var copy = self
        copy.login = login
        return copy
    }
}
