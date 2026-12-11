import Foundation

enum ProfileCodec {
    static let version = 1

    static func encode(_ state: ProfileState) -> String {
        let safe = ProfileRules.sanitize(state.profiles, activeId: state.activeId)
        var root: [String: Any] = [
            "version": version,
            "profiles": safe.profiles.map { profile -> [String: Any] in
                var item: [String: Any] = [
                    "id": profile.id,
                    "login": profile.login,
                    "password": profile.password,
                    "updatedAt": profile.updatedAt,
                ]
                if let contract = profile.contract { item["contract"] = contract }
                if let address = profile.address { item["address"] = address }
                if let phone = profile.phone { item["phone"] = phone }
                if let fio = profile.fio { item["fio"] = fio }
                if let balance = profile.balance { item["balance"] = balance }
                if let currency = profile.currency { item["currency"] = currency }
                return item
            },
        ]
        if let activeId = safe.activeId { root["activeId"] = activeId }
        guard let data = try? JSONSerialization.data(withJSONObject: root),
              let text = String(data: data, encoding: .utf8)
        else { return #"{"version":1,"profiles":[]}"# }
        return text
    }

    static func decode(_ raw: String?) -> ProfileState {
        decodeOrNull(raw) ?? ProfileState()
    }

    static func decodeOrNull(_ raw: String?) -> ProfileState? {
        guard let raw else { return ProfileState() }
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return ProfileState() }
        guard let data = raw.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        guard let root = parsed as? [String: Any] else { return nil }
        if let version = jsonInt(root["version"]), version > Self.version { return nil }
        guard let array = root["profiles"] as? [Any] else { return nil }
        let profiles = array.compactMap { element -> Profile? in
            guard let object = element as? [String: Any] else { return nil }
            return parseProfile(object)
        }
        if !array.isEmpty && profiles.isEmpty { return nil }
        let activeId = jsonString(root["activeId"], trim: true)
        return ProfileRules.sanitize(profiles, activeId: activeId)
    }

    private static func parseProfile(_ json: [String: Any]) -> Profile? {
        let id = jsonString(json["id"], trim: true) ?? ""
        let login = jsonString(json["login"], trim: true) ?? ""
        let password = jsonString(json["password"], trim: false) ?? ""
        if id.isEmpty || login.isEmpty || password.isEmpty { return nil }
        return Profile(
            id: id,
            login: login,
            password: password,
            contract: clean(jsonString(json["contract"], trim: true)),
            address: clean(jsonString(json["address"], trim: true)),
            phone: clean(jsonString(json["phone"], trim: true)),
            fio: clean(jsonString(json["fio"], trim: true)),
            balance: clean(jsonString(json["balance"], trim: true)),
            currency: clean(jsonString(json["currency"], trim: true)),
            updatedAt: jsonLong(json["updatedAt"]) ?? 0
        )
    }

    private static func clean(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

private func jsonString(_ value: Any?, trim: Bool) -> String? {
    guard let value, !(value is NSNull) else { return nil }
    guard let text = value as? String else { return nil }
    return trim ? text.trimmingCharacters(in: .whitespacesAndNewlines) : text
}

private func jsonInt(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
    return number.intValue
}

private func jsonLong(_ value: Any?) -> Int64? {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
    return number.int64Value
}
