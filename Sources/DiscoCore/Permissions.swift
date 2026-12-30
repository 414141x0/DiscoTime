// Permissions.swift — 64-bit Discord PermissionSet OptionSet and channel overwrite resolver.
// Pure Embedded Swift, BitwiseCopyable, zero heap allocations during permission checks.

/// 64-bit Discord permission bitfield (`OptionSet`) matching Discord API v10 permission flags.
@frozen
public struct PermissionSet: OptionSet, Hashable, Sendable, BitwiseCopyable {
    public let rawValue: UInt64

    @inlinable
    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    /// Parses a decimal permission bitfield string (as transmitted in Discord JSON).
    @inlinable
    public init?(decimalString: String) {
        guard let sf = Snowflake(decimalString) else { return nil }
        self.rawValue = sf.rawValue
    }

    public static let createInstantInvite     = PermissionSet(rawValue: 1 &<< 0)
    public static let kickMembers             = PermissionSet(rawValue: 1 &<< 1)
    public static let banMembers              = PermissionSet(rawValue: 1 &<< 2)
    public static let administrator           = PermissionSet(rawValue: 1 &<< 3)
    public static let manageChannels          = PermissionSet(rawValue: 1 &<< 4)
    public static let manageGuild             = PermissionSet(rawValue: 1 &<< 5)
    public static let addReactions            = PermissionSet(rawValue: 1 &<< 6)
    public static let viewAuditLog            = PermissionSet(rawValue: 1 &<< 7)
    public static let prioritySpeaker         = PermissionSet(rawValue: 1 &<< 8)
    public static let stream                  = PermissionSet(rawValue: 1 &<< 9)
    public static let viewChannel             = PermissionSet(rawValue: 1 &<< 10)
    public static let sendMessages            = PermissionSet(rawValue: 1 &<< 11)
    public static let sendTTSMessages         = PermissionSet(rawValue: 1 &<< 12)
    public static let manageMessages          = PermissionSet(rawValue: 1 &<< 13)
    public static let embedLinks              = PermissionSet(rawValue: 1 &<< 14)
    public static let attachFiles             = PermissionSet(rawValue: 1 &<< 15)
    public static let readMessageHistory      = PermissionSet(rawValue: 1 &<< 16)
    public static let mentionEveryone         = PermissionSet(rawValue: 1 &<< 17)
    public static let useExternalEmojis       = PermissionSet(rawValue: 1 &<< 18)
    public static let viewGuildInsights       = PermissionSet(rawValue: 1 &<< 19)
    public static let connect                 = PermissionSet(rawValue: 1 &<< 20)
    public static let speak                   = PermissionSet(rawValue: 1 &<< 21)
    public static let muteMembers             = PermissionSet(rawValue: 1 &<< 22)
    public static let deafenMembers           = PermissionSet(rawValue: 1 &<< 23)
    public static let moveMembers             = PermissionSet(rawValue: 1 &<< 24)
    public static let useVAD                  = PermissionSet(rawValue: 1 &<< 25)
    public static let changeNickname          = PermissionSet(rawValue: 1 &<< 26)
    public static let manageNicknames         = PermissionSet(rawValue: 1 &<< 27)
    public static let manageRoles             = PermissionSet(rawValue: 1 &<< 28)
    public static let manageWebhooks          = PermissionSet(rawValue: 1 &<< 29)
    public static let manageExpressions       = PermissionSet(rawValue: 1 &<< 30)
    public static let useApplicationCommands  = PermissionSet(rawValue: 1 &<< 31)
    public static let requestToSpeak          = PermissionSet(rawValue: 1 &<< 32)
    public static let manageEvents            = PermissionSet(rawValue: 1 &<< 33)
    public static let manageThreads           = PermissionSet(rawValue: 1 &<< 34)
    public static let createPublicThreads     = PermissionSet(rawValue: 1 &<< 35)
    public static let createPrivateThreads    = PermissionSet(rawValue: 1 &<< 36)
    public static let useExternalStickers     = PermissionSet(rawValue: 1 &<< 37)
    public static let sendMessagesInThreads   = PermissionSet(rawValue: 1 &<< 38)
    public static let moderateMembers         = PermissionSet(rawValue: 1 &<< 40)

    /// All 64 permission bits enabled (effective permissions for guild owner or `.administrator`).
    public static let all = PermissionSet(rawValue: UInt64.max)

    /// Standard member default permissions for interactive text & voice channels.
    public static let standardMember: PermissionSet = [
        .createInstantInvite, .addReactions, .viewChannel, .sendMessages,
        .embedLinks, .attachFiles, .readMessageHistory, .useExternalEmojis,
        .connect, .speak, .stream, .useVAD, .changeNickname,
        .createPublicThreads, .sendMessagesInThreads,
    ]
}

/// Target category for a channel permission overwrite (`0` = role, `1` = member).
@frozen
public enum PermissionOverwriteKind: UInt8, Hashable, Sendable, BitwiseCopyable {
    case role = 0
    case member = 1
}

/// A single per-channel permission allow/deny overwrite entry.
@frozen
public struct PermissionOverwrite: Hashable, Sendable, BitwiseCopyable {
    public let targetID: Snowflake
    public let kind: PermissionOverwriteKind
    public let allow: PermissionSet
    public let deny: PermissionSet

    @inlinable
    public init(
        targetID: Snowflake,
        kind: PermissionOverwriteKind,
        allow: PermissionSet,
        deny: PermissionSet
    ) {
        self.targetID = targetID
        self.kind = kind
        self.allow = allow
        self.deny = deny
    }
}

/// Pure, allocation-free Discord permission hierarchy resolver.
public enum PermissionResolver {
    /// Computes effective permissions for a member in a channel following Discord's exact precedence:
    /// 1. Guild owner or any role with `.administrator` receives `.all`.
    /// 2. Base permissions = union of `@everyone` role + all assigned member roles.
    /// 3. Apply `@everyone` channel overwrite (`deny` then `allow`).
    /// 4. Apply union of all matching role channel overwrites (`deny` then `allow`).
    /// 5. Apply member-specific channel overwrite (`deny` then `allow`).
    public static func effectivePermissions(
        guildID: GuildID,
        ownerID: UserID?,
        memberUserID: UserID,
        memberRoleIDs: borrowing Span<RoleID>,
        guildRoles: [DiscordRole],
        channelOverwrites: borrowing Span<PermissionOverwrite>
    ) -> PermissionSet {
        if let ownerID, ownerID == memberUserID {
            return .all
        }

        // 1. Base permissions from @everyone (role.id == guildID) + member roles
        var base: PermissionSet = []
        for role in guildRoles {
            if role.id.rawValue == guildID.rawValue {
                base.formUnion(role.permissions)
            } else {
                for i in 0..<memberRoleIDs.count {
                    if memberRoleIDs[i] == role.id {
                        base.formUnion(role.permissions)
                        break
                    }
                }
            }
        }
        if base.contains(.administrator) {
            return .all
        }

        // 2. @everyone channel overwrite
        var perms = base
        for i in 0..<channelOverwrites.count {
            let ow = channelOverwrites[i]
            if ow.kind == .role && ow.targetID == guildID.rawValue {
                perms.subtract(ow.deny)
                perms.formUnion(ow.allow)
                break
            }
        }

        // 3. Role overwrites (accumulated allow/deny across all member roles)
        var roleAllow: PermissionSet = []
        var roleDeny: PermissionSet = []
        for i in 0..<channelOverwrites.count {
            let ow = channelOverwrites[i]
            guard ow.kind == .role && ow.targetID != guildID.rawValue else { continue }
            for r in 0..<memberRoleIDs.count {
                if memberRoleIDs[r].rawValue == ow.targetID {
                    roleAllow.formUnion(ow.allow)
                    roleDeny.formUnion(ow.deny)
                    break
                }
            }
        }
        perms.subtract(roleDeny)
        perms.formUnion(roleAllow)

        // 4. Member-specific overwrite
        for i in 0..<channelOverwrites.count {
            let ow = channelOverwrites[i]
            if ow.kind == .member && ow.targetID == memberUserID.rawValue {
                perms.subtract(ow.deny)
                perms.formUnion(ow.allow)
                break
            }
        }

        // Implicit Discord rule: without .viewChannel, text/voice actions are stripped
        if !perms.contains(.viewChannel) {
            return []
        }
        return perms
    }
}
