import Foundation

struct Profile: Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    var id: String
    var login: String
    var password: String
    var contract: String? = nil
    var address: String? = nil
    var phone: String? = nil
    var fio: String? = nil
    var balance: String? = nil
    var currency: String? = nil
    var updatedAt: Int64 = 0

    var description: String {
        "Profile(id=\(id), login=\(login), contract=\(contract.map { $0 } ?? "nil"), password=<hidden>)"
    }

    var debugDescription: String { description }
}

struct ProfileState: Equatable {
    var profiles: [Profile] = []
    var activeId: String? = nil

    var active: Profile? {
        profiles.first { $0.id == activeId }
    }
}

enum ProfileRules {
    static let maxProfiles = 10

    static func normalizeLogin(_ login: String) -> String {
        login.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(with: Locale(identifier: "en_US_POSIX"))
    }

    static func newId() -> String { UUID().uuidString }

    static func sanitize(_ profiles: [Profile], activeId: String?) -> ProfileState {
        var seenIds = Set<String>()
        var seenLogins = Set<String>()
        var result: [Profile] = []
        result.reserveCapacity(min(profiles.count, maxProfiles))
        for profile in profiles {
            let id = profile.id.trimmingCharacters(in: .whitespacesAndNewlines)
            let login = profile.login.trimmingCharacters(in: .whitespacesAndNewlines)
            if id.isEmpty || login.isEmpty || profile.password.isEmpty { continue }
            if !seenIds.insert(id).inserted { continue }
            if !seenLogins.insert(normalizeLogin(login)).inserted { continue }
            var copy = profile
            copy.id = id
            copy.login = login
            result.append(copy)
            if result.count >= maxProfiles { break }
        }
        let active = activeId.flatMap { id in result.contains { $0.id == id } ? id : nil }
            ?? result.first?.id
        return ProfileState(profiles: result, activeId: active)
    }
}

struct PasswordChangeForm: Equatable {
    var action: String
    var csrf: String
    var fields: [String] = []
    var requirements: String? = nil
    var r: String = "password/settings"
    var submitName: String = "yt0"
    var submitValue: String = "Сменить"
}

struct PendingChange: Equatable {
    var login: String
    var action: String
    var csrf: String
    var r: String
    var submitName: String
    var submitValue: String
}

enum LoginResult: Equatable {
    case success(token: String, balance: BalanceResponse?, accounts: [ServiceAccount])
    case passwordChangeRequired(pendingToken: String, form: PasswordChangeForm?)
    case failure(message: String, passwordChanged: Bool = false)
}

enum PasswordChangeResult: Equatable {
    case changed(session: LoginResult)
    case failure(message: String, form: PasswordChangeForm? = nil, passwordChanged: Bool = false)
}

struct BalanceResponse: Equatable {
    var balance: String? = nil
    var currency: String? = nil
}

struct Payment: Equatable {
    var date: String? = nil
    var amount: String? = nil
    var status: String? = nil
    var method: String? = nil
    var paymentId: String? = nil
    var contract: String? = nil
    var validUntil: String? = nil
    var fee: String? = nil
    var operatorName: String? = nil
}

struct PaymentsResponse: Equatable {
    var items: [Payment] = []
    var promised: [Payment] = []
}

struct PaymentFormInfo: Equatable {
    var agreement: String? = nil
    var agrmid: String? = nil
    var csrf: String? = nil
    var sum: String? = nil
    var minAmount: Double? = nil
}

struct PromisedPaymentInfo: Equatable {
    var agreement: String? = nil
    var agrmid: String? = nil
    var csrf: String? = nil
    var validUntil: String? = nil
    var minAmount: String? = nil
    var maxAmount: String? = nil
    var recommendedAmount: String? = nil
    var fee: Double? = nil
}

struct ServiceAccount: Equatable {
    var login: String? = nil
    var tariff: String? = nil
    var rent: String? = nil
    var status: String? = nil
    var address: String? = nil
}

struct Dashboard: Equatable {
    var balance: BalanceResponse
    var accounts: [ServiceAccount]
}

struct ProfileInfo: Equatable {
    var fio: String?
    var phone: String?
    var address: String?
    var addressDetail: String? = nil
}

struct TariffOption: Equatable {
    var tarid: String
    var name: String
    var description: String
    var fee: String
}

struct TariffChangeAccount: Equatable {
    var vgid: String
    var account: String
    var currentTariff: String
    var fee: String
}

struct TariffChangeInfo: Equatable {
    var vgid: String
    var tarid: String
    var account: String
    var tariff: String
    var defaultDate: String
}

struct VoluntaryBlockForm: Equatable {
    var agreement: String? = nil
    var agrmid: String? = nil
    var account: String? = nil
    var vgid: String? = nil
    var available: String? = nil
    var period: String? = nil
    var note: String? = nil
    var csrf: String? = nil
    var startDate: String? = nil
    var scheduled: [ScheduledBlock] = []
}

struct ScheduledBlock: Equatable {
    var account: String? = nil
    var from: String? = nil
    var to: String? = nil
    var state: String? = nil
}

struct VoluntaryBlockPreview: Equatable {
    var agreement: String? = nil
    var account: String? = nil
    var from: String? = nil
    var to: String? = nil
    var csrf: String? = nil
    var agrmid: String? = nil
    var vgid: String? = nil
    var duration: String? = nil
    var done: String? = nil
}

enum VoluntaryBlockResult: Equatable {
    case needConfirm(VoluntaryBlockPreview)
    case success(message: String)
    case failure(message: String)
}

struct VkLink: Equatable {
    var start: Int
    var end: Int
    var url: String
}

struct VkPost: Equatable {
    var id: Int?
    var date: String
    var text: String
    var links: [VkLink] = []
    var images: [String] = []
}

struct NotificationPreferences: Equatable {
    var master: Bool = true
    var news: Bool = true
    var balance: Bool = true
    var payments: Bool = false
}

struct SecuritySettings: Equatable {
    var enabled: Bool = false
    var hasPin: Bool = false
    var biometricEnabled: Bool = false
    var corrupted: Bool = false
}

struct CabinetFailure: Error, Equatable {
    var message: String
}

struct SessionExpiredError: Error, Equatable {}

struct PasswordChangeRequiredError: Error, Equatable {
    var pendingToken: String
    var form: PasswordChangeForm?
}

func shouldRestorePendingChange(_ result: LoginResult) -> Bool {
    if case .failure(_, let passwordChanged) = result {
        return !passwordChanged
    }
    return false
}

let promisedPaymentSuccessMessage = "Обещанный платеж успешно проведен"
