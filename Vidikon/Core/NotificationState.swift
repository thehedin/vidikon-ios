import Foundation

enum NotificationValue: Equatable {
    case string(String)
    case stringSet(Set<String>)
    case int(Int)
    case long(Int64)
    case bool(Bool)
}

struct LegacyMigrationPlan: Equatable {
    var writes: [String: NotificationValue]
    var removals: Set<String>
}

let legacyProfileId = "legacy"

enum NotificationKeys {
    static let post = "last_post"
    static let postId = "last_post_id"
    static let seenPayments = "seen_payments"
    static let paymentBaselineReady = "payment_baseline_ready"
    static let notifiedInsufficient = "notified_insufficient"
    static let lastPaymentCheck = "last_payment_check_at"
    static let lastBalanceCheck = "last_balance_check_at"
    static let balanceNotifiedCycle = "balance_notified_cycle"
    static let lastBalanceBlockCheck = "last_balance_block_check_at"
    static let balanceBlockNotifiedCycle = "balance_block_notified_cycle"
    static let scheduleVersion = "schedule_version"
    static let lastNewsCheck = "last_news_check_at"
    static let pendingPaymentSum = "pending_payment_sum"
    static let pendingPaymentStartedAt = "pending_payment_started_at"
    static let prefMaster = "pref_master"
    static let prefNews = "pref_news"
    static let prefBalance = "pref_balance"
    static let prefPayments = "pref_payments"
    static let legacyGlobalKeys: Set<String> = [
        seenPayments,
        paymentBaselineReady,
        notifiedInsufficient,
        lastPaymentCheck,
        lastBalanceCheck,
        balanceNotifiedCycle,
        lastBalanceBlockCheck,
        balanceBlockNotifiedCycle,
    ]

    static let ownedBases: Set<String> = [
        post,
        postId,
        seenPayments,
        paymentBaselineReady,
        notifiedInsufficient,
        lastPaymentCheck,
        lastBalanceCheck,
        balanceNotifiedCycle,
        lastBalanceBlockCheck,
        balanceBlockNotifiedCycle,
        scheduleVersion,
        lastNewsCheck,
        pendingPaymentSum,
        pendingPaymentStartedAt,
        prefMaster,
        prefNews,
        prefBalance,
        prefPayments,
    ]
}

/// Ключ принадлежит состоянию уведомлений: база или база@профиль.
func notificationStateOwnsKey(_ key: String) -> Bool {
    if NotificationKeys.ownedBases.contains(key) { return true }
    guard let at = key.firstIndex(of: "@") else { return false }
    return NotificationKeys.ownedBases.contains(String(key[..<at]))
}

func legacyMigrationPlan(
    snapshot: [String: NotificationValue],
    profileId: String,
    legacyGlobalKeys: Set<String> = NotificationKeys.legacyGlobalKeys
) -> LegacyMigrationPlan? {
    let legacySuffix = "@\(legacyProfileId)"
    let targetSuffix = "@\(profileId)"
    var bases = Set<String>()
    for key in snapshot.keys {
        if key.hasSuffix(legacySuffix) {
            bases.insert(String(key.dropLast(legacySuffix.count)))
        } else if !key.contains("@"), legacyGlobalKeys.contains(key) {
            bases.insert(key)
        }
    }
    if bases.isEmpty { return nil }
    var writes: [String: NotificationValue] = [:]
    var removals = Set<String>()
    for base in bases {
        let targetKey = base + targetSuffix
        let legacyKey = base + legacySuffix
        if snapshot[targetKey] == nil {
            if let value = snapshot[legacyKey] ?? snapshot[base] {
                writes[targetKey] = value
            }
        }
        if legacySuffix != targetSuffix, snapshot[legacyKey] != nil {
            removals.insert(legacyKey)
        }
        if snapshot[base] != nil {
            removals.insert(base)
        }
    }
    if writes.isEmpty && removals.isEmpty { return nil }
    return LegacyMigrationPlan(writes: writes, removals: removals)
}

final class NotificationStateStore {
    static let suiteName = "vidikon_notification_state"
    let profileId: String?
    private let defaults: UserDefaults
    /// Suite недоступен и пишем в .standard: clear не должен стирать чужие ключи.
    private let usesStandardFallback: Bool

    init(profileId: String? = nil, defaults: UserDefaults? = nil) {
        self.profileId = profileId
        if let defaults {
            self.defaults = defaults
            self.usesStandardFallback = defaults === UserDefaults.standard
        } else if let suite = UserDefaults(suiteName: Self.suiteName) {
            self.defaults = suite
            self.usesStandardFallback = false
        } else {
            self.defaults = .standard
            self.usesStandardFallback = true
        }
        if profileId != nil {
            migrateLegacyState()
        }
    }

    func preferences() -> NotificationPreferences {
        NotificationPreferences(
            master: defaults.object(forKey: NotificationKeys.prefMaster) as? Bool ?? true,
            news: defaults.object(forKey: NotificationKeys.prefNews) as? Bool ?? true,
            balance: defaults.object(forKey: NotificationKeys.prefBalance) as? Bool ?? true,
            payments: defaults.object(forKey: NotificationKeys.prefPayments) as? Bool ?? false
        )
    }

    func savePreferences(_ value: NotificationPreferences) {
        defaults.set(value.master, forKey: NotificationKeys.prefMaster)
        defaults.set(value.news, forKey: NotificationKeys.prefNews)
        defaults.set(value.balance, forKey: NotificationKeys.prefBalance)
        defaults.set(value.payments, forKey: NotificationKeys.prefPayments)
    }

    var lastPostId: Int {
        get {
            let saved = defaults.integer(forKey: NotificationKeys.postId)
            if saved != 0 { return saved }
            return defaults.string(forKey: NotificationKeys.post)?
                .split(separator: "|").first.flatMap { Int($0) } ?? 0
        }
        set { defaults.set(newValue, forKey: NotificationKeys.postId) }
    }

    var lastPostKey: String? {
        get { defaults.string(forKey: NotificationKeys.post) }
        set { defaults.set(newValue, forKey: NotificationKeys.post) }
    }

    var seenPaymentKeys: Set<String> {
        get { Set(defaults.stringArray(forKey: scoped(NotificationKeys.seenPayments)) ?? []) }
        set { defaults.set(Array(newValue), forKey: scoped(NotificationKeys.seenPayments)) }
    }

    var paymentBaselineReady: Bool {
        get { defaults.bool(forKey: scoped(NotificationKeys.paymentBaselineReady)) }
        set { defaults.set(newValue, forKey: scoped(NotificationKeys.paymentBaselineReady)) }
    }

    var lastPaymentCheckAt: Int64 {
        get { Int64(defaults.double(forKey: scoped(NotificationKeys.lastPaymentCheck))) }
        set { defaults.set(Double(newValue), forKey: scoped(NotificationKeys.lastPaymentCheck)) }
    }

    var lastBalanceCheckAt: Int64 {
        get { Int64(defaults.double(forKey: scoped(NotificationKeys.lastBalanceCheck))) }
        set { defaults.set(Double(newValue), forKey: scoped(NotificationKeys.lastBalanceCheck)) }
    }

    var lastNewsCheckAt: Int64 {
        get { Int64(defaults.double(forKey: NotificationKeys.lastNewsCheck)) }
        set { defaults.set(Double(newValue), forKey: NotificationKeys.lastNewsCheck) }
    }

    var balanceNotifiedCycle: String? {
        get { defaults.string(forKey: scoped(NotificationKeys.balanceNotifiedCycle)) }
        set {
            let key = scoped(NotificationKeys.balanceNotifiedCycle)
            if let newValue { defaults.set(newValue, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
    }

    var lastBalanceBlockCheckAt: Int64 {
        get { Int64(defaults.double(forKey: scoped(NotificationKeys.lastBalanceBlockCheck))) }
        set { defaults.set(Double(newValue), forKey: scoped(NotificationKeys.lastBalanceBlockCheck)) }
    }

    var balanceBlockNotifiedCycle: String? {
        get { defaults.string(forKey: scoped(NotificationKeys.balanceBlockNotifiedCycle)) }
        set {
            let key = scoped(NotificationKeys.balanceBlockNotifiedCycle)
            if let newValue { defaults.set(newValue, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
    }

    var notifiedInsufficient: Set<String> {
        get { Set(defaults.stringArray(forKey: scoped(NotificationKeys.notifiedInsufficient)) ?? []) }
        set { defaults.set(Array(newValue), forKey: scoped(NotificationKeys.notifiedInsufficient)) }
    }

    var scheduleVersion: String? {
        get { defaults.string(forKey: NotificationKeys.scheduleVersion) }
        set {
            if let newValue { defaults.set(newValue, forKey: NotificationKeys.scheduleVersion) }
            else { defaults.removeObject(forKey: NotificationKeys.scheduleVersion) }
        }
    }

    /** Заявка на оплату, ожидающая зачисления: сумма строки формы и время
     *  отправки на шлюз. Живёт до зачисления, до истечения срока или до
     *  очистки при выходе. */
    var pendingPaymentSum: String? {
        get { defaults.string(forKey: scoped(NotificationKeys.pendingPaymentSum)) }
        set {
            let key = scoped(NotificationKeys.pendingPaymentSum)
            if let newValue { defaults.set(newValue, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
    }

    var pendingPaymentStartedAt: Int64 {
        get { Int64(defaults.double(forKey: scoped(NotificationKeys.pendingPaymentStartedAt))) }
        set { defaults.set(Double(newValue), forKey: scoped(NotificationKeys.pendingPaymentStartedAt)) }
    }

    func clear() -> Bool {
        if usesStandardFallback {
            // Fallback на .standard: снимаем только свои ключи, иначе wipe
            // стёр бы PIN, wipe-маркер и прочие настройки приложения.
            for key in defaults.dictionaryRepresentation().keys where notificationStateOwnsKey(key) {
                defaults.removeObject(forKey: key)
            }
            return defaults.synchronize()
        }
        // Только собственный домен suite: dictionaryRepresentation() содержит
        // ещё глобальный и регистрационный домены.
        let domain = defaults.persistentDomain(forName: Self.suiteName)
            ?? defaults.dictionaryRepresentation()
        for key in domain.keys {
            defaults.removeObject(forKey: key)
        }
        return defaults.synchronize()
    }

    func clearProfile(_ profileId: String) {
        let suffix = "@\(profileId)"
        for key in defaults.dictionaryRepresentation().keys where key.hasSuffix(suffix) {
            if usesStandardFallback && !notificationStateOwnsKey(key) { continue }
            defaults.removeObject(forKey: key)
        }
    }

    private func scoped(_ base: String) -> String {
        guard let profileId else { return base }
        return "\(base)@\(profileId)"
    }

    /// Миграция однократная на процесс: параллельные store разных абонентов
    /// иначе утащили бы легаси-состояние каждый к себе.
    private static let migrationLock = NSLock()
    private static var migrationDone = false

    private func migrateLegacyState() {
        guard let profileId else { return }
        Self.migrationLock.lock()
        defer { Self.migrationLock.unlock() }
        if Self.migrationDone { return }
        Self.migrationDone = true
        let snapshot = readSnapshot()
        guard let plan = legacyMigrationPlan(snapshot: snapshot, profileId: profileId) else { return }
        for (key, value) in plan.writes { write(value, key: key) }
        for key in plan.removals { defaults.removeObject(forKey: key) }
    }

    private func readSnapshot() -> [String: NotificationValue] {
        var snapshot: [String: NotificationValue] = [:]
        for (key, value) in defaults.dictionaryRepresentation() {
            if let text = value as? String { snapshot[key] = .string(text) }
            else if let list = value as? [String] { snapshot[key] = .stringSet(Set(list)) }
            else if let number = value as? NSNumber {
                if CFGetTypeID(number) == CFBooleanGetTypeID() {
                    snapshot[key] = .bool(number.boolValue)
                } else if key.contains("check") || key.contains("_at") {
                    snapshot[key] = .long(number.int64Value)
                } else {
                    snapshot[key] = .int(number.intValue)
                }
            }
        }
        return snapshot
    }

    private func write(_ value: NotificationValue, key: String) {
        switch value {
        case .string(let text): defaults.set(text, forKey: key)
        case .stringSet(let set): defaults.set(Array(set), forKey: key)
        case .int(let number): defaults.set(number, forKey: key)
        case .long(let number): defaults.set(Double(number), forKey: key)
        case .bool(let flag): defaults.set(flag, forKey: key)
        }
    }
}
