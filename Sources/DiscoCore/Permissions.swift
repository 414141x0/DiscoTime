// Who may do what.

import JSON

/// What somebody may do. Discord has more of them; these are the ones the app asks for.
public struct PermissionSet: OptionSet, Hashable, Sendable {
    public let rawValue: UInt64
    public init(rawValue: UInt64) { self.rawValue = rawValue }

    public static let administrator = Self(rawValue: 1 << 3), addReactions = Self(rawValue: 1 << 6), viewChannel = Self(rawValue: 1 << 10), sendMessages = Self(rawValue: 1 << 11)
    public static let manageMessages = Self(rawValue: 1 << 13), readMessageHistory = Self(rawValue: 1 << 16), sendMessagesInThreads = Self(rawValue: 1 << 38), pinMessages = Self(rawValue: 1 << 51)
    public static let all = Self(rawValue: .max)
}

/// What is different in one channel, for a role or for one person.
public struct PermissionOverwrite: Hashable, Sendable {
    let id: UInt64, isForMember: Bool, allow: PermissionSet, deny: PermissionSet

    init?(_ json: inout JSONReader) {
        var id: UInt64?, type = 0, allow: UInt64 = 0, deny: UInt64 = 0
        json.object { key, json in
            switch key {
            case "id": id = json.integer()
            case "type": json.read(&type)
            case "allow": json.read(&allow)
            case "deny": json.read(&deny)
            default: break
            }
        }
        guard let id else { return nil }
        self.id = id; isForMember = type == 1; self.allow = Self.set(allow); self.deny = Self.set(deny)
    }
    private static func set(_ n: UInt64) -> PermissionSet { PermissionSet(rawValue: n) }
}

extension DiscordGuild {
    /// What somebody may do in a channel.
    ///
    /// First come the roles, where that of everybody has the number of the server. Then come the differences of the channel: for everybody, for the
    /// roles together, and for this person. At each step, what is allowed wins over what is forbidden.
    public func permissions(of user: UserID, roles: [RoleID], in channel: DiscordChannel) -> PermissionSet {
        if user == ownerID { return .all }
        let mine = Set(roles.map { $0.rawValue }), everybody = id.rawValue
        var p = self.roles.filter { mine.contains($0.id.rawValue) || $0.id.rawValue == everybody }.reduce(PermissionSet()) { $0.union($1.permissions) }
        if p.contains(.administrator) { return .all }
        func apply(_ some: [PermissionOverwrite]) {
            for o in some { p.subtract(o.deny) }
            for o in some { p.formUnion(o.allow) }
        }
        apply(channel.overwrites.filter { !$0.isForMember && $0.id == everybody })
        apply(channel.overwrites.filter { !$0.isForMember && $0.id != everybody && mine.contains($0.id) })
        apply(channel.overwrites.filter { $0.isForMember && $0.id == user.rawValue })
        return p.contains(.viewChannel) ? p : []
    }
}
