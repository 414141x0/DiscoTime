// Models.swift — Pure Embedded Swift Discord v10 domain models, CDN URL builders, and session types.
// Zero Foundation, zero Apple frameworks, stack-allocated SmallUTF8 where bounded.

// MARK: - Authentication & Session

/// Kind of Discord authorization credential.
@frozen
public enum DiscordAuthKind: UInt8, Equatable, Hashable, Sendable, CaseIterable, CustomStringConvertible {
    /// Standard user session token (`Authorization: <token>` + `X-Super-Properties`).
    case user = 0
    /// Discord Bot token (`Authorization: Bot <token>`).
    case bot = 1

    public var description: String {
        switch self {
        case .user: "User Token"
        case .bot: "Bot Token"
        }
    }
}

/// Active DiscoTime authentication and Gateway connection configuration.
public struct DiscordSession: Equatable, Sendable {
    public var token: String
    public var authKind: DiscordAuthKind
    public var restBaseURL: String
    public var gatewayBaseURL: String

    public init(
        token: String = "",
        authKind: DiscordAuthKind = .user,
        restBaseURL: String = "https://discord.com/api/v10",
        gatewayBaseURL: String = "wss://gateway.discord.gg/?v=10&encoding=json&compress=zlib-stream"
    ) {
        self.token = token
        self.authKind = authKind
        self.restBaseURL = restBaseURL
        self.gatewayBaseURL = gatewayBaseURL
    }

    /// `true` when a non-empty authorization token is configured.
    public var isSignedIn: Bool { !token.isEmpty }

    /// Exact HTTP `Authorization` header value for REST requests.
    public var authorizationHeader: String {
        guard !token.isEmpty else { return "" }
        switch authKind {
        case .user: return token
        case .bot: return "Bot \(token)"
        }
    }
}

/// Lifecycle state of the live Discord Gateway v10 WebSocket session.
public enum GatewayConnectionState: Equatable, Sendable {
    case offline
    case connecting
    case handshaking(cipherHex: String)
    case connected(latencyMilliseconds: Int, cipherHex: String)
    case reconnecting(attempt: Int)
    case error(String)

    public var isOnline: Bool {
        if case .connected = self { return true }
        return false
    }

    public var statusLabel: String {
        switch self {
        case .offline: "Showcase Mode"
        case .connecting: "Connecting…"
        case .handshaking: "TLS 1.3 + WSS…"
        case .connected(let ms, _): ms > 0 ? "Live • \(ms) ms" : "Live • TLS 1.3"
        case .reconnecting(let n): "Reconnecting (\(n))…"
        case .error(let msg): msg
        }
    }
}

// MARK: - Presence & Activity

/// Discord user presence indicator.
@frozen
public enum PresenceStatus: UInt8, Equatable, Hashable, Sendable, CaseIterable, CustomStringConvertible {
    case online = 0
    case idle = 1
    case dnd = 2
    case invisible = 3
    case offline = 4

    public init(apiString: String) {
        switch apiString {
        case "online": self = .online
        case "idle": self = .idle
        case "dnd": self = .dnd
        case "invisible": self = .invisible
        default: self = .offline
        }
    }

    public var apiValue: String {
        switch self {
        case .online: "online"
        case .idle: "idle"
        case .dnd: "dnd"
        case .invisible: "invisible"
        case .offline: "offline"
        }
    }

    public var description: String {
        switch self {
        case .online: "Online"
        case .idle: "Idle"
        case .dnd: "Do Not Disturb"
        case .invisible: "Invisible"
        case .offline: "Offline"
        }
    }

    /// Standard Discord presence indicator RGB hex.
    public var colorHex: UInt32 {
        switch self {
        case .online: 0x23A55A
        case .idle: 0xF0B232
        case .dnd: 0xF23F43
        case .invisible, .offline: 0x80848E
        }
    }
}

/// Kind of rich presence activity displayed under a member's name.
@frozen
public enum ActivityKind: UInt8, Equatable, Hashable, Sendable {
    case playing = 0
    case streaming = 1
    case listening = 2
    case watching = 3
    case custom = 4
    case competing = 5

    public var verb: String {
        switch self {
        case .playing: "Playing"
        case .streaming: "Streaming"
        case .listening: "Listening to"
        case .watching: "Watching"
        case .custom: ""
        case .competing: "Competing in"
        }
    }
}

/// Rich presence or custom status entry for a user.
public struct DiscordActivity: Equatable, Hashable, Sendable {
    public var kind: ActivityKind
    public var name: String
    public var state: String
    public var details: String

    public init(kind: ActivityKind = .custom, name: String = "", state: String = "", details: String = "") {
        self.kind = kind
        self.name = name
        self.state = state
        self.details = details
    }

    public var displayLine: String {
        if kind == .custom {
            return state.isEmpty ? name : state
        }
        let target = name.isEmpty ? state : name
        return target.isEmpty ? "" : "\(kind.verb) \(target)"
    }
}

// MARK: - Users, Roles & Guild Members

/// A Discord user account.
public struct DiscordUser: Identifiable, Equatable, Hashable, Sendable {
    public let id: UserID
    public var username: SmallUTF8<64>
    public var globalName: SmallUTF8<64>
    public var discriminator: SmallUTF8<8>
    public var avatarHash: SmallUTF8<64>
    public var bannerHash: SmallUTF8<64>
    public var accentColor: UInt32
    public var bio: String
    public var isBot: Bool
    public var isSystem: Bool
    public var presence: PresenceStatus
    public var activity: DiscordActivity?

    public init(
        id: UserID,
        username: String,
        globalName: String = "",
        discriminator: String = "0",
        avatarHash: String = "",
        bannerHash: String = "",
        accentColor: UInt32 = 0x5865F2,
        bio: String = "",
        isBot: Bool = false,
        isSystem: Bool = false,
        presence: PresenceStatus = .offline,
        activity: DiscordActivity? = nil
    ) {
        self.id = id
        self.username = SmallUTF8(username)
        self.globalName = SmallUTF8(globalName)
        self.discriminator = SmallUTF8(discriminator)
        self.avatarHash = SmallUTF8(avatarHash)
        self.bannerHash = SmallUTF8(bannerHash)
        self.accentColor = accentColor
        self.bio = bio
        self.isBot = isBot
        self.isSystem = isSystem
        self.presence = presence
        self.activity = activity
    }

    /// Preferred display name (`globalName` if set, otherwise `username`).
    public var displayName: String {
        globalName.isEmpty ? username.string : globalName.string
    }

    /// Canonical handle (`@username` or legacy `username#1234`).
    public var handle: String {
        let d = discriminator.string
        if d.isEmpty || d == "0" { return "@\(username.string)" }
        return "\(username.string)#\(d)"
    }

    /// Deterministic fallback monogram color derived from the user's snowflake.
    public var fallbackColorHex: UInt32 {
        if accentColor != 0 { return accentColor }
        let palette: InlineArray<6, UInt32> = [0x5865F2, 0x23A55A, 0xF0B232, 0xEB459E, 0x00A8FC, 0xF23F43]
        return palette[Int(id.rawValue.rawValue % 6)]
    }

    /// Up to 2 uppercase initials for avatar monograms before CDN images load.
    public var initials: String {
        let name = displayName
        let s = name.utf8Span.span
        var out: [UInt8] = []
        out.reserveCapacity(2)
        var takeNext = true
        for i in 0..<s.count {
            let b = s[i]
            if b == 0x20 || b == 0x5F || b == 0x2D {
                takeNext = true
            } else if takeNext && b >= 0x21 && b <= 0x7E {
                let up = (b >= 0x61 && b <= 0x7A) ? (b &- 32) : b
                out.append(up)
                takeNext = false
                if out.count == 2 { break }
            }
        }
        return out.isEmpty ? "?" : String(decoding: out, as: UTF8.self)
    }

    /// Discord CDN avatar URL (`128px` PNG/GIF) when `avatarHash` is non-empty.
    public var avatarURL: String {
        let hash = avatarHash.string
        guard !hash.isEmpty else { return "" }
        let ext = hash.hasPrefix("a_") ? "gif" : "png"
        return "https://cdn.discordapp.com/avatars/\(id.description)/\(hash).\(ext)?size=128"
    }
}

/// A guild role defining display color, hoist grouping, ordering, and base permissions.
public struct DiscordRole: Identifiable, Equatable, Hashable, Sendable {
    public let id: RoleID
    public var name: SmallUTF8<64>
    public var color: UInt32
    public var position: Int
    public var isHoisted: Bool
    public var isMentionable: Bool
    public var permissions: PermissionSet

    public init(
        id: RoleID,
        name: String,
        color: UInt32 = 0,
        position: Int = 0,
        isHoisted: Bool = false,
        isMentionable: Bool = false,
        permissions: PermissionSet = []
    ) {
        self.id = id
        self.name = SmallUTF8(name)
        self.color = color
        self.position = position
        self.isHoisted = isHoisted
        self.isMentionable = isMentionable
        self.permissions = permissions
    }
}

/// A user's guild-scoped membership (nickname, role IDs, voice state flags).
public struct DiscordGuildMember: Identifiable, Equatable, Hashable, Sendable {
    public var id: UserID { userID }
    public let userID: UserID
    public let guildID: GuildID
    public var nickname: SmallUTF8<64>
    public var roleIDs: [RoleID]
    public var isMuted: Bool
    public var isDeafened: Bool

    public init(
        userID: UserID,
        guildID: GuildID,
        nickname: String = "",
        roleIDs: [RoleID] = [],
        isMuted: Bool = false,
        isDeafened: Bool = false
    ) {
        self.userID = userID
        self.guildID = guildID
        self.nickname = SmallUTF8(nickname)
        self.roleIDs = roleIDs
        self.isMuted = isMuted
        self.isDeafened = isDeafened
    }
}

// MARK: - Guilds, Folders & Channels

/// A user-configured server rail folder grouping multiple guilds.
public struct DiscordGuildFolder: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var color: UInt32
    public var guildIDs: [GuildID]

    public init(id: String, name: String = "", color: UInt32 = 0x5865F2, guildIDs: [GuildID]) {
        self.id = id
        self.name = name
        self.color = color
        self.guildIDs = guildIDs
    }
}

/// A Discord server (guild).
public struct DiscordGuild: Identifiable, Equatable, Hashable, Sendable {
    public let id: GuildID
    public var name: String
    public var iconHash: SmallUTF8<64>
    public var bannerHash: SmallUTF8<64>
    public var ownerID: UserID?
    public var descriptionText: String
    public var memberCount: Int
    public var accentHex: UInt32
    public var roles: [DiscordRole]
    public var boostTier: Int

    public init(
        id: GuildID,
        name: String,
        iconHash: String = "",
        bannerHash: String = "",
        ownerID: UserID? = nil,
        descriptionText: String = "",
        memberCount: Int = 0,
        accentHex: UInt32 = 0x5865F2,
        roles: [DiscordRole] = [],
        boostTier: Int = 0
    ) {
        self.id = id
        self.name = name
        self.iconHash = SmallUTF8(iconHash)
        self.bannerHash = SmallUTF8(bannerHash)
        self.ownerID = ownerID
        self.descriptionText = descriptionText
        self.memberCount = memberCount
        self.accentHex = accentHex
        self.roles = roles
        self.boostTier = boostTier
    }

    /// Acronym rendered in the server rail when no custom icon image is loaded.
    public var acronym: String {
        let s = name.utf8Span.span
        var out: [UInt8] = []
        out.reserveCapacity(3)
        var takeNext = true
        for i in 0..<s.count {
            let b = s[i]
            if b == 0x20 || b == 0x2D || b == 0x5F {
                takeNext = true
            } else if takeNext && b >= 0x21 && b <= 0x7E {
                out.append(b)
                takeNext = false
                if out.count == 3 { break }
            }
        }
        return out.isEmpty ? "S" : String(decoding: out, as: UTF8.self)
    }

    /// Discord CDN guild icon URL (`128px` PNG/GIF) when `iconHash` is present.
    public var iconURL: String {
        let hash = iconHash.string
        guard !hash.isEmpty else { return "" }
        let ext = hash.hasPrefix("a_") ? "gif" : "png"
        return "https://cdn.discordapp.com/icons/\(id.description)/\(hash).\(ext)?size=128"
    }
}

/// Discord channel type discriminator (API v10).
@frozen
public enum DiscordChannelKind: Int, Equatable, Hashable, Sendable {
    case guildText = 0
    case directMessage = 1
    case guildVoice = 2
    case groupDM = 3
    case guildCategory = 4
    case guildAnnouncement = 5
    case announcementThread = 10
    case publicThread = 11
    case privateThread = 12
    case guildStageVoice = 13
    case guildForum = 15
    case guildMedia = 16

    public var isTextLike: Bool {
        switch self {
        case .guildText, .directMessage, .groupDM, .guildAnnouncement,
             .announcementThread, .publicThread, .privateThread, .guildForum, .guildMedia:
            true
        case .guildVoice, .guildCategory, .guildStageVoice:
            false
        }
    }

    public var isVoiceLike: Bool {
        self == .guildVoice || self == .guildStageVoice
    }

    public var isThread: Bool {
        self == .announcementThread || self == .publicThread || self == .privateThread
    }

    public var isDM: Bool {
        self == .directMessage || self == .groupDM
    }
}

/// A guild channel, category, thread, voice room, or direct message channel.
public struct DiscordChannel: Identifiable, Equatable, Hashable, Sendable {
    public let id: ChannelID
    public var kind: DiscordChannelKind
    public var guildID: GuildID?
    public var parentID: ChannelID?
    public var name: String
    public var topic: String
    public var position: Int
    public var lastMessageID: MessageID?
    public var recipientIDs: [UserID]
    public var overwrites: [PermissionOverwrite]
    public var rateLimitPerUser: Int
    public var isNSFW: Bool
    public var unreadCount: Int
    public var mentionCount: Int

    public init(
        id: ChannelID,
        kind: DiscordChannelKind,
        guildID: GuildID? = nil,
        parentID: ChannelID? = nil,
        name: String = "",
        topic: String = "",
        position: Int = 0,
        lastMessageID: MessageID? = nil,
        recipientIDs: [UserID] = [],
        overwrites: [PermissionOverwrite] = [],
        rateLimitPerUser: Int = 0,
        isNSFW: Bool = false,
        unreadCount: Int = 0,
        mentionCount: Int = 0
    ) {
        self.id = id
        self.kind = kind
        self.guildID = guildID
        self.parentID = parentID
        self.name = name
        self.topic = topic
        self.position = position
        self.lastMessageID = lastMessageID
        self.recipientIDs = recipientIDs
        self.overwrites = overwrites
        self.rateLimitPerUser = rateLimitPerUser
        self.isNSFW = isNSFW
        self.unreadCount = unreadCount
        self.mentionCount = mentionCount
    }
}

// MARK: - Messages, Embeds, Attachments & Reactions

/// File or media attachment embedded in a Discord message.
public struct DiscordAttachment: Identifiable, Equatable, Hashable, Sendable {
    public let id: AttachmentID
    public var filename: String
    public var contentType: String
    public var url: String
    public var proxyURL: String
    public var sizeBytes: Int
    public var width: Int
    public var height: Int
    public var descriptionText: String

    public init(
        id: AttachmentID,
        filename: String,
        contentType: String = "",
        url: String,
        proxyURL: String = "",
        sizeBytes: Int = 0,
        width: Int = 0,
        height: Int = 0,
        descriptionText: String = ""
    ) {
        self.id = id
        self.filename = filename
        self.contentType = contentType
        self.url = url
        self.proxyURL = proxyURL
        self.sizeBytes = sizeBytes
        self.width = width
        self.height = height
        self.descriptionText = descriptionText
    }

    public var isImage: Bool {
        if contentType.hasPrefix("image/") { return true }
        let lower = Self.asciiLowerSuffix(filename)
        return lower == ".png" || lower == ".jpg" || lower == ".jpeg" || lower == ".gif" || lower == ".webp"
    }

    public var isVideo: Bool {
        if contentType.hasPrefix("video/") { return true }
        let lower = Self.asciiLowerSuffix(filename)
        return lower == ".mp4" || lower == ".mov" || lower == ".webm"
    }

    public var isAudio: Bool {
        if contentType.hasPrefix("audio/") { return true }
        let lower = Self.asciiLowerSuffix(filename)
        return lower == ".mp3" || lower == ".ogg" || lower == ".wav" || lower == ".flac" || lower == ".m4a"
    }

    public var aspectRatio: Float {
        guard width > 0 && height > 0 else { return 16.0 / 9.0 }
        return Float(width) / Float(height)
    }

    public var formattedSize: String {
        if sizeBytes >= 1_048_576 {
            let mb10 = (sizeBytes &* 10) / 1_048_576
            return "\(mb10 / 10).\(mb10 % 10) MB"
        } else if sizeBytes >= 1024 {
            return "\(sizeBytes / 1024) KB"
        }
        return "\(sizeBytes) B"
    }

    private static func asciiLowerSuffix(_ s: String) -> String {
        let sp = s.utf8Span.span
        var dot = -1
        for i in stride(from: sp.count &- 1, through: max(0, sp.count &- 6), by: -1) {
            if sp[i] == 0x2E { dot = i; break }
        }
        guard dot >= 0 else { return "" }
        let out = [UInt8](capacity: sp.count &- dot) { dst in
            for i in dot..<sp.count {
                let b = sp[i]
                dst.append((b >= 0x41 && b <= 0x5A) ? (b | 0x20) : b)
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
}

/// A structured field inside a ``DiscordEmbed``.
public struct DiscordEmbedField: Equatable, Hashable, Sendable {
    public var name: String
    public var value: String
    public var isInline: Bool

    public init(name: String, value: String, isInline: Bool = false) {
        self.name = name
        self.value = value
        self.isInline = isInline
    }
}

/// A rich left-bordered Discord embed card (link preview, bot card, GitHub commit, media embed).
public struct DiscordEmbed: Equatable, Hashable, Sendable {
    public var title: String
    public var descriptionText: String
    public var url: String
    public var colorHex: UInt32
    public var authorName: String
    public var footerText: String
    public var imageURL: String
    public var thumbnailURL: String
    public var fields: [DiscordEmbedField]

    public init(
        title: String = "",
        descriptionText: String = "",
        url: String = "",
        colorHex: UInt32 = 0x5865F2,
        authorName: String = "",
        footerText: String = "",
        imageURL: String = "",
        thumbnailURL: String = "",
        fields: [DiscordEmbedField] = []
    ) {
        self.title = title
        self.descriptionText = descriptionText
        self.url = url
        self.colorHex = colorHex
        self.authorName = authorName
        self.footerText = footerText
        self.imageURL = imageURL
        self.thumbnailURL = thumbnailURL
        self.fields = fields
    }
}

/// An emoji reaction pill attached to a message.
public struct DiscordReaction: Equatable, Hashable, Sendable {
    public var emojiID: EmojiID?
    public var emojiName: String
    public var count: Int
    public var me: Bool

    public init(emojiID: EmojiID? = nil, emojiName: String, count: Int, me: Bool = false) {
        self.emojiID = emojiID
        self.emojiName = emojiName
        self.count = count
        self.me = me
    }

    /// URL-safe identifier used in Discord reaction REST routes (`name:id` or percent-encoded unicode).
    public var routeIdentifier: String {
        if let emojiID, emojiID.isValid {
            return "\(emojiName):\(emojiID.description)"
        }
        return Self.percentEncodeUTF8(emojiName)
    }

    public var displayBadge: String {
        if let emojiID, emojiID.isValid {
            return ":\(emojiName):"
        }
        return emojiName
    }

    private static func percentEncodeUTF8(_ s: String) -> String {
        let hex: InlineArray<16, UInt8> = [
            0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37,
            0x38, 0x39, 0x41, 0x42, 0x43, 0x44, 0x45, 0x46,
        ]
        let sp = s.utf8Span.span
        var out: [UInt8] = []
        out.reserveCapacity(sp.count &* 3)
        for i in 0..<sp.count {
            let b = sp[i]
            let unreserved = (b >= 0x41 && b <= 0x5A)
                || (b >= 0x61 && b <= 0x7A)
                || (b >= 0x30 && b <= 0x39)
                || b == 0x2D || b == 0x5F || b == 0x2E || b == 0x7E
            if unreserved {
                out.append(b)
            } else {
                out.append(0x25)
                out.append(hex[Int(b &>> 4)])
                out.append(hex[Int(b & 0x0F)])
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
}

/// Reply target reference embedded on a message.
public struct DiscordMessageReference: Equatable, Hashable, Sendable {
    public var messageID: MessageID
    public var channelID: ChannelID
    public var guildID: GuildID?
    public var previewAuthorName: String
    public var previewExcerpt: String

    public init(
        messageID: MessageID,
        channelID: ChannelID,
        guildID: GuildID? = nil,
        previewAuthorName: String = "",
        previewExcerpt: String = ""
    ) {
        self.messageID = messageID
        self.channelID = channelID
        self.guildID = guildID
        self.previewAuthorName = previewAuthorName
        self.previewExcerpt = previewExcerpt
    }
}

/// A Discord chat message.
public struct DiscordMessage: Identifiable, Equatable, Hashable, Sendable {
    public let id: MessageID
    public let channelID: ChannelID
    public var guildID: GuildID?
    public var author: DiscordUser
    public var content: String
    public var timestampText: SmallUTF8<32>
    public var editedTimestampText: SmallUTF8<32>
    public var isPinned: Bool
    public var isPending: Bool
    public var isSystemJoin: Bool
    public var replyTo: DiscordMessageReference?
    public var attachments: [DiscordAttachment]
    public var embeds: [DiscordEmbed]
    public var reactions: [DiscordReaction]
    public var threadChannelID: ChannelID?
    public var threadName: String
    public var threadMessageCount: Int

    public init(
        id: MessageID,
        channelID: ChannelID,
        guildID: GuildID? = nil,
        author: DiscordUser,
        content: String,
        timestampText: String = "",
        editedTimestampText: String = "",
        isPinned: Bool = false,
        isPending: Bool = false,
        isSystemJoin: Bool = false,
        replyTo: DiscordMessageReference? = nil,
        attachments: [DiscordAttachment] = [],
        embeds: [DiscordEmbed] = [],
        reactions: [DiscordReaction] = [],
        threadChannelID: ChannelID? = nil,
        threadName: String = "",
        threadMessageCount: Int = 0
    ) {
        self.id = id
        self.channelID = channelID
        self.guildID = guildID
        self.author = author
        self.content = content
        self.timestampText = SmallUTF8(timestampText)
        self.editedTimestampText = SmallUTF8(editedTimestampText)
        self.isPinned = isPinned
        self.isPending = isPending
        self.isSystemJoin = isSystemJoin
        self.replyTo = replyTo
        self.attachments = attachments
        self.embeds = embeds
        self.reactions = reactions
        self.threadChannelID = threadChannelID
        self.threadName = threadName
        self.threadMessageCount = threadMessageCount
    }

    public var isEdited: Bool { !editedTimestampText.isEmpty }

    /// Concise `HH:MM` display timestamp extracted from ISO-8601 or derived from the Snowflake ID.
    public var shortClockLabel: String {
        let ts = timestampText.span
        if ts.count >= 16 && ts[10] == 0x54 {
            let hhmm = [ts[11], ts[12], ts[13], ts[14], ts[15]]
            return String(decoding: hhmm, as: UTF8.self)
        }
        let secs = id.unixSeconds
        let daySec = Int(((secs % 86400) + 86400) % 86400)
        let h = daySec / 3600
        let m = (daySec % 3600) / 60
        let hStr = h < 10 ? "0\(h)" : "\(h)"
        let mStr = m < 10 ? "0\(m)" : "\(m)"
        return "\(hStr):\(mStr)"
    }
}

/// Active participant presence inside a voice or stage channel.
public struct DiscordVoiceState: Identifiable, Equatable, Hashable, Sendable {
    public var id: UserID { userID }
    public let userID: UserID
    public let channelID: ChannelID
    public let guildID: GuildID?
    public var selfMute: Bool
    public var selfDeaf: Bool
    public var selfStream: Bool
    public var selfVideo: Bool
    public var isSpeaking: Bool

    public init(
        userID: UserID,
        channelID: ChannelID,
        guildID: GuildID? = nil,
        selfMute: Bool = false,
        selfDeaf: Bool = false,
        selfStream: Bool = false,
        selfVideo: Bool = false,
        isSpeaking: Bool = false
    ) {
        self.userID = userID
        self.channelID = channelID
        self.guildID = guildID
        self.selfMute = selfMute
        self.selfDeaf = selfDeaf
        self.selfStream = selfStream
        self.selfVideo = selfVideo
        self.isSpeaking = isSpeaking
    }
}

/// An ephemeral typing indicator entry for a channel.
public struct TypingEntry: Equatable, Hashable, Sendable {
    public let channelID: ChannelID
    public let userID: UserID
    public let displayName: String
    public let expiresAtSeconds: Int64

    public init(channelID: ChannelID, userID: UserID, displayName: String, expiresAtSeconds: Int64) {
        self.channelID = channelID
        self.userID = userID
        self.displayName = displayName
        self.expiresAtSeconds = expiresAtSeconds
    }
}
