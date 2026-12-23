import Foundation

/// The account list predates single-account sign-in. Keep old registrations visible until
/// their owner disconnects them. Two registrations can have the same email address.
enum MeetingAccounts: Equatable {
    case loading, unavailable, signedOut
    case saved(MeetingAccount)
    case multiple([MeetingAccount])

    init(_ accounts: [MeetingAccount]) {
        guard let first = accounts.first else { self = .signedOut; return }
        self = accounts.count == 1 ? .saved(first) : .multiple(accounts)
    }

    static func read(_ files: MeetingFiles) throws -> Self {
        let values = try files.read("accounts.json", fallback: [MeetingAccount]())
        var seen = [String: MeetingAccount]()
        var unique = [MeetingAccount]()
        for value in values {
            guard !value.id.isEmpty, !value.client.isEmpty, value.client != "dynamic_agent_client",
                  !value.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw MeetingIdentity.invalid }
            if let previous = seen[value.id] {
                guard previous == value else { throw MeetingIdentity.invalid }
            } else {
                seen[value.id] = value
                unique.append(value)
            }
        }
        return Self(unique)
    }

    func permits(_ account: MeetingAccount?) -> Bool {
        switch self {
        case .signedOut: account == nil
        case .saved(let saved): account == saved
        case .loading, .unavailable, .multiple: false
        }
    }

    func removing(_ target: MeetingAccount) throws -> [MeetingAccount] {
        switch self {
        case .saved(let account) where account.matches(target): return []
        case .multiple(let accounts) where accounts.contains(where: { $0.matches(target) }): return accounts.filter { !$0.matches(target) }
        default: throw MeetingFailure("This account is no longer saved in Meeting.")
        }
    }
}
