import Foundation

extension Login {
    /// The site does not tell names apart by case, so one person is never here twice.
    public var id: String { name.lowercased() }
}

/// The logins of a device, and which one is on.
public struct AccountBook: Codable, Equatable, Sendable {
    public private(set) var logins: [Login] = []
    public private(set) var active: String?

    public init(_ logins: [Login] = [], active: String? = nil) {
        for login in logins { add(login) }
        self.active = nil
        select(active ?? self.logins.first?.id ?? "")
        if self.active == nil { self.active = self.logins.first?.id }
    }

    public var isEmpty: Bool { logins.isEmpty }
    public var current: Login? { logins.first { $0.id == active } }

    /// New, or the same person with another key. It is on afterwards.
    public mutating func add(_ login: Login) {
        if let at = logins.firstIndex(where: { $0.id == login.id }) { logins[at] = login } else { logins.append(login) }
        active = login.id
    }

    public mutating func select(_ id: String) { if logins.contains(where: { $0.id == id.lowercased() }) { active = id.lowercased() } }

    public mutating func remove(_ id: String) {
        logins.removeAll { $0.id == id }
        if active == id { active = logins.first?.id }
    }

    /// What the iPhone has now. Each device keeps its own choice of who is on, as long as that account is still there.
    public mutating func take(_ other: AccountBook) {
        let mine = active
        self = other
        if let mine { select(mine) }
    }
}
