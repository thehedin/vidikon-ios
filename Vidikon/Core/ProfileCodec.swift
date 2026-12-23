import Foundation

/// Итог разбора сохранённого blob: выжившие профили и признак повреждения.
/// Пустой список без `damaged` — нормальное отсутствие данных, а не потеря.
struct ProfileDecodeResult: Equatable {
    var state: ProfileState
    var damaged: Bool
    var unknownVersion: Bool

    static let empty = ProfileDecodeResult(state: ProfileState(), damaged: false, unknownVersion: false)

    static func unreadable(unknownVersion: Bool = false) -> ProfileDecodeResult {
        ProfileDecodeResult(state: ProfileState(), damaged: true, unknownVersion: unknownVersion)
    }
}

enum ProfileCodec {
    /// Текущий формат записи. Версия 1 читается как старый blob без миграции полей.
    static let version = 2
    static let legacyVersion = 1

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
        else { return #"{"version":2,"profiles":[]}"# }
        return text
    }

    static func decode(_ raw: String?) -> ProfileState {
        inspect(raw).state
    }

    /// Совместимость со старыми вызовами: nil только при полном отказе чтения.
    /// Частичное повреждение больше не маскируется — для него нужен inspect().
    static func decodeOrNull(_ raw: String?) -> ProfileState? {
        let result = inspect(raw)
        if result.damaged && result.state.profiles.isEmpty { return nil }
        return result.state
    }

    /// Разбор без тихой потери: выжившие профили возвращаются вместе с флагом damage.
    static func inspect(_ raw: String?) -> ProfileDecodeResult {
        guard let raw else { return .empty }
        // Пустой blob в хранилище — порча записи, а не «абонентов нет».
        // Отсутствие ключа по-прежнему даёт nil и пустой список.
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .unreadable() }
        guard let data = raw.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data)
        else { return .unreadable() }
        guard let root = parsed as? [String: Any] else { return .unreadable() }
        if let version = jsonInt(root["version"]), version > Self.version {
            return .unreadable(unknownVersion: true)
        }
        guard let array = root["profiles"] as? [Any] else { return .unreadable() }
        var parsedProfiles: [Profile] = []
        var dropped = 0
        parsedProfiles.reserveCapacity(array.count)
        for element in array {
            guard let object = element as? [String: Any], let profile = parseProfile(object) else {
                dropped += 1
                continue
            }
            parsedProfiles.append(profile)
        }
        let activeId = jsonString(root["activeId"], trim: true)
        let sanitized = ProfileRules.sanitize(parsedProfiles, activeId: activeId)
        // Дубликаты id/логина и обрезка по лимиту — штатная санитизация, не damage.
        // Повреждение — только неразобранные элементы массива.
        let damaged = dropped > 0
        return ProfileDecodeResult(state: sanitized, damaged: damaged, unknownVersion: false)
    }

    /// Версия blob: nil, если поля нет (считаем старым форматом).
    static func storedVersion(_ raw: String?) -> Int? {
        guard let raw,
              let data = raw.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data),
              let root = parsed as? [String: Any]
        else { return nil }
        return jsonInt(root["version"])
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
    if let text = value as? String {
        return trim ? text.trimmingCharacters(in: .whitespacesAndNewlines) : text
    }
    if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
        let text = number.stringValue
        return trim ? text.trimmingCharacters(in: .whitespacesAndNewlines) : text
    }
    return nil
}

private func jsonInt(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
    return number.intValue
}

private func jsonLong(_ value: Any?) -> Int64? {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
    return number.int64Value
}
