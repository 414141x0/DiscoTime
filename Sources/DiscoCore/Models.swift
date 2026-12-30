// What Discord sends: people, servers, channels and messages. Each reads itself from JSON, and leaves out what it doesn't know.

import JSON

// MARK: Who

/// How somebody signs in.
public enum DiscordAuthKind: Equatable, Hashable, Sendable, CaseIterable, CustomStringConvertible {
    case bot
    /// As a person, with the token of their own account. Discord doesn't allow that for other apps than its own.
    case user

    public var description: String { self == .bot ? "Bot" : "Personal account" }
}

public struct DiscordSession: Equatable, Sendable {
    public var token = "", authKind = DiscordAuthKind.bot

    public init(token: String = "", authKind: DiscordAuthKind = .bot) { self.token = token; self.authKind = authKind }

    public var isSignedIn: Bool { !token.isEmpty }
    /// Discord wants to know who asks, and for bots in this form.
    var userAgent: String { authKind == .bot ? "DiscordBot (https://github.com/414141x0/DiscoTime, 0.1)" : "DiscoTime/0.1 (https://github.com/414141x0/DiscoTime)" }
    var authorization: String { token.isEmpty ? "" : authKind == .bot ? "Bot \(token)" : token }
}

public enum PresenceStatus: Equatable, Hashable, Sendable, CaseIterable, CustomStringConvertible {
    case online, idle, dnd, invisible, offline

    init(_ name: String) { self = Self.allCases.first { $0.name == name } ?? .offline }
    var name: String {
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
    public var colorHex: UInt32 {
        switch self {
        case .online: 0x23A55A
        case .idle: 0xF0B232
        case .dnd: 0xF23F43
        case .invisible, .offline: 0x80848E
        }
    }
}

public struct DiscordActivity: Equatable, Hashable, Sendable {
    var kind = 4, name = "", state = ""

    init?(_ json: inout JSONReader) {
        json.object { key, json in
            switch key {
            case "type": json.read(&kind)
            case "name": json.read(&name)
            case "state": json.read(&state)
            default: break
            }
        }
        if displayLine.isEmpty { return nil }
    }
    /// Such as "Listening to Radio".
    public var displayLine: String {
        let what = name.isEmpty ? state : name
        if kind == 4 { return state.isEmpty ? name : state }
        if what.isEmpty { return "" }
        return switch kind {
        case 1: "Streaming \(what)"
        case 2: "Listening to \(what)"
        case 3: "Watching \(what)"
        case 5: "Competing in \(what)"
        default: "Playing \(what)"
        }
    }
}

public struct DiscordUser: Identifiable, Equatable, Hashable, Sendable {
    public private(set) var id = UserID(0)
    public private(set) var username = "", globalName = "", discriminator = "0", avatar = "", bio = "", accentColor: UInt32 = 0, isBot = false
    public var presence = PresenceStatus.offline
    public var activity: DiscordActivity?

    init?(_ json: inout JSONReader) {
        json.object { key, json in
            switch key {
            case "id": json.read(&id)
            case "username": json.read(&username)
            case "global_name": json.read(&globalName)
            case "discriminator": json.read(&discriminator)
            case "avatar": json.read(&avatar)
            case "accent_color": json.read(&accentColor)
            case "bio": json.read(&bio)
            case "bot": json.read(&isBot)
            default: break
            }
        }
        if !id.isReal { return nil }
    }
    /// Somebody nobody knows anything about.
    init(unknown id: UserID) { self.id = id; username = "unknown" }

    public var displayName: String { globalName.isEmpty ? username : globalName }
    /// Bots still have four digits after their names.
    public var handle: String { discriminator == "0" || discriminator.isEmpty ? "@\(username)" : "\(username)#\(discriminator)" }
    public var colorHex: UInt32 { accentColor != 0 ? accentColor : nameColor(id.rawValue) }
    public var initials: String { firstLetters(displayName, 2).uppercased() }
    public var avatarURL: String { pictureURL("avatars", id.rawValue, avatar) }
}

/// The colour of what has no picture. It stays the same.
private func nameColor(_ id: UInt64) -> UInt32 {
    let all: InlineArray<6, UInt32> = [0x5865F2, 0x23A55A, 0xB9770E, 0xEB459E, 0x0A84C6, 0xD8383C]
    // The lowest bits count within a millisecond, and are nearly always zero.
    return all[Int((id >> 22) % 6)]
}
private func firstLetters(_ name: String, _ most: Int) -> String {
    let letters = name.split { $0 == " " || $0 == "-" || $0 == "_" }.prefix(most).compactMap { $0.first }
    return letters.isEmpty ? "?" : String(letters)
}
private func pictureURL(_ kind: String, _ id: UInt64, _ hash: String) -> String {
    // It is a part of an address, and comes from others.
    if hash.isEmpty || !hash.utf8.allSatisfy({ $0 == 0x5F || $0 &- 0x30 < 10 || ($0 | 0x20) &- 0x61 < 26 }) { return "" }
    return "https://cdn.discordapp.com/\(kind)/\(id)/\(hash).\(hash.hasPrefix("a_") ? "gif" : "png")?size=128"
}

// MARK: Servers

public struct DiscordRole: Identifiable, Equatable, Hashable, Sendable {
    public private(set) var id = RoleID(0)
    public private(set) var name = "", color: UInt32 = 0, position = 0, isHoisted = false, permissions = PermissionSet()

    init?(_ json: inout JSONReader) {
        var permissions: UInt64 = 0
        json.object { key, json in
            switch key {
            case "id": json.read(&id)
            case "name": json.read(&name)
            case "color": json.read(&color)
            case "position": json.read(&position)
            case "hoist": json.read(&isHoisted)
            case "permissions": json.read(&permissions)
            default: break
            }
        }
        if !id.isReal { return nil }
        self.permissions = PermissionSet(rawValue: permissions)
    }
}

public struct DiscordGuildMember: Identifiable, Equatable, Hashable, Sendable {
    public private(set) var id = UserID(0)
    public private(set) var nickname = "", roleIDs: [RoleID] = []

    /// - Parameter users: Who they are is added to these.
    init?(_ json: inout JSONReader, users: inout [DiscordUser]) {
        json.object { key, json in
            switch key {
            case "user": if let u = DiscordUser(&json) { users.append(u); id = u.id }
            case "user_id": json.read(&id)
            case "nick": json.read(&nickname)
            case "roles": roleIDs = json.compactMap { $0.id() }
            default: break
            }
        }
        if !id.isReal { return nil }
    }
}

public struct DiscordVoiceState: Equatable, Hashable, Sendable {
    public private(set) var userID = UserID(0)
    /// Nothing if they have left.
    public private(set) var channelID: ChannelID?
    public private(set) var guildID: GuildID?, isMuted = false, isDeafened = false, isStreaming = false

    init?(_ json: inout JSONReader) {
        var isMutedByServer = false, isDeafenedByServer = false
        json.object { key, json in
            switch key {
            case "user_id": json.read(&userID)
            case "channel_id": json.read(&channelID)
            case "guild_id": json.read(&guildID)
            case "self_mute": json.read(&isMuted)
            case "self_deaf": json.read(&isDeafened)
            case "mute": json.read(&isMutedByServer)
            case "deaf": json.read(&isDeafenedByServer)
            case "self_stream": json.read(&isStreaming)
            default: break
            }
        }
        if !userID.isReal { return nil }
        isMuted = isMuted || isMutedByServer; isDeafened = isDeafened || isDeafenedByServer
    }
}

public struct DiscordGuildFolder: Identifiable, Equatable, Hashable, Sendable {
    public private(set) var name = "", color: UInt32 = 0x5865F2, guildIDs: [GuildID] = []
    public var id: GuildID { guildIDs[0] }

    init?(_ json: inout JSONReader) {
        json.object { key, json in
            switch key {
            case "name": json.read(&name)
            case "color": json.read(&color)
            case "guild_ids": guildIDs = json.compactMap { $0.id() }
            default: break
            }
        }
        // One server on its own is in a folder without a name, too.
        if guildIDs.isEmpty || guildIDs.count == 1 && name.isEmpty { return nil }
    }
}

/// A server. Discord calls it a guild where nobody sees it.
public struct DiscordGuild: Identifiable, Equatable, Hashable, Sendable {
    public internal(set) var id = GuildID(0)
    public internal(set) var name = "", icon = "", ownerID: UserID?, roles: [DiscordRole] = []

    public var acronym: String { firstLetters(name, 3) }
    public var iconURL: String { pictureURL("icons", id.rawValue, icon) }
    public var colorHex: UInt32 { nameColor(id.rawValue) }
}

/// A server and what is in it.
public struct GuildContents: Sendable {
    public private(set) var guild = DiscordGuild()
    public private(set) var channels: [DiscordChannel] = [], members: [DiscordGuildMember] = [], voiceStates: [DiscordVoiceState] = [], users: [DiscordUser] = []
    /// A server that Discord can't reach itself now. Its number is all there is.
    public private(set) var isUnavailable = false

    init?(_ json: inout JSONReader) {
        func fact(_ key: borrowing JSONKey, _ json: inout JSONReader) {
            switch key {
            case "id": json.read(&guild.id)
            case "name": json.read(&guild.name)
            case "icon": json.read(&guild.icon)
            case "owner_id": json.read(&guild.ownerID)
            default: break
            }
        }
        json.object { key, json in
            switch key {
            // For people, some of it is one level deeper.
            case "properties": json.object { fact($0, &$1) }
            case "roles": guild.roles = json.compactMap { DiscordRole(&$0) }
            case "channels", "threads": channels += json.compactMap { DiscordChannel(&$0, users: &users) }
            case "members": members = json.compactMap { DiscordGuildMember(&$0, users: &users) }
            case "voice_states": voiceStates = json.compactMap { DiscordVoiceState(&$0) }
            case "unavailable": json.read(&isUnavailable)
            default: fact(key, &json)
            }
        }
        if !guild.id.isReal { return nil }
        for i in channels.indices { channels[i].guildID = guild.id }
    }
}

// MARK: Channels

public struct DiscordChannel: Identifiable, Equatable, Hashable, Sendable {
    public enum Kind: Int, Equatable, Hashable, Sendable {
        case text = 0, direct = 1, voice = 2, group = 3, category = 4, announcement = 5, announcementThread = 10, thread = 11, privateThread = 12, stage = 13, forum = 15, media = 16

        public var isVoice: Bool { self == .voice || self == .stage }
        public var isThread: Bool { 10...12 ~= rawValue }
        public var isDirect: Bool { self == .direct || self == .group }
        /// Whether messages can be in it. In a forum, they are in its threads.
        public var hasMessages: Bool { !isVoice && self != .category && self != .forum && self != .media }
    }
    public private(set) var id = ChannelID(0)
    public private(set) var kind = Kind.text
    public internal(set) var guildID: GuildID?
    public private(set) var parentID: ChannelID?, name = "", topic = "", position = 0, recipientIDs: [UserID] = [], overwrites: [PermissionOverwrite] = []
    public package(set) var lastMessageID: MessageID?

    /// - Parameter users: Who is in a conversation is added to these.
    init?(_ json: inout JSONReader, users: inout [DiscordUser]) {
        var number = 0
        json.object { key, json in
            switch key {
            case "id": json.read(&id)
            case "type": json.read(&number)
            case "guild_id": json.read(&guildID)
            case "parent_id": json.read(&parentID)
            case "name": json.read(&name)
            case "topic": json.read(&topic)
            case "position": json.read(&position)
            case "last_message_id": json.read(&lastMessageID)
            case "recipient_ids": recipientIDs = json.compactMap { $0.id() }
            case "recipients":
                let all = json.compactMap { DiscordUser(&$0) }
                recipientIDs = all.map { $0.id }; users += all
            case "permission_overwrites": overwrites = json.compactMap { PermissionOverwrite(&$0) }
            default: break
            }
        }
        // A kind that is newer than this app can do things that it can't.
        guard id.isReal, let kind = Kind(rawValue: number) else { return nil }
        self.kind = kind
    }
    /// A conversation that Discord has said nothing about but what somebody has written in it.
    init(_ id: ChannelID, with user: UserID) { self.id = id; kind = .direct; recipientIDs = [user] }
}

// MARK: Messages

public struct DiscordAttachment: Identifiable, Equatable, Hashable, Sendable {
    public private(set) var id = AttachmentID(0)
    public private(set) var filename = "", contentType = "", url = "", proxyURL = "", size = 0, width = 0, height = 0, altText = ""

    init?(_ json: inout JSONReader) {
        json.object { key, json in
            switch key {
            case "id": json.read(&id)
            case "filename": json.read(&filename)
            case "content_type": json.read(&contentType)
            case "url": json.read(&url)
            case "proxy_url": json.read(&proxyURL)
            case "size": json.read(&size)
            case "width": json.read(&width)
            case "height": json.read(&height)
            case "description": json.read(&altText)
            default: break
            }
        }
        if !id.isReal || url.isEmpty { return nil }
    }
    private var ending: String { filename.lastIndex(of: ".").map { filename[$0...].lowercased() } ?? "" }
    public var isImage: Bool { contentType.isEmpty ? [".png", ".jpg", ".jpeg", ".gif", ".webp"].contains(ending) : contentType.hasPrefix("image/") }
    public var isVideo: Bool { contentType.isEmpty ? [".mp4", ".mov", ".webm"].contains(ending) : contentType.hasPrefix("video/") }
    public var isAudio: Bool { contentType.isEmpty ? [".mp3", ".ogg", ".wav", ".flac", ".m4a"].contains(ending) : contentType.hasPrefix("audio/") }
    /// How wide it is for its height.
    public var aspectRatio: Float { width > 0 && height > 0 ? Float(width) / Float(height) : 16 / 9 }
    public var formattedSize: String { size >= 1 << 20 ? "\(size / 1_048_576).\(size % 1_048_576 * 10 / 1_048_576) MB" : size >= 1024 ? "\(size >> 10) KB" : "\(size) bytes" }
    /// What it is called by those who can't see it.
    public var label: String { altText.isEmpty ? filename : altText }
}

public struct DiscordEmbed: Equatable, Hashable, Sendable {
    public struct Field: Equatable, Hashable, Sendable { public var name = "", value = "" }
    public private(set) var title = "", text = "", url = "", color: UInt32 = 0, author = "", footer = "", imageURL = "", fields: [Field] = []

    init?(_ json: inout JSONReader) {
        /// One text of something that has several.
        func one(_ name: String, _ json: inout JSONReader) -> String {
            var v = ""
            json.object { if $0 == name { $1.read(&v) } }
            return v
        }
        json.object { key, json in
            switch key {
            case "title": json.read(&title)
            case "description": json.read(&text)
            case "url": json.read(&url)
            case "color": json.read(&color)
            case "author": author = one("name", &json)
            case "footer": footer = one("text", &json)
            // The address of Discord's copy. That of the original would tell its server who looks at it.
            case "image": imageURL = one("proxy_url", &json)
            case "thumbnail": if imageURL.isEmpty { imageURL = one("proxy_url", &json) }
            case "fields":
                fields = json.compactMap { json in
                    var f = Field()
                    json.object { key, json in
                        switch key { case "name": json.read(&f.name); case "value": json.read(&f.value); default: break }
                    }
                    return f.name.isEmpty && f.value.isEmpty ? nil : f
                }
            default: break
            }
        }
        if title.isEmpty && text.isEmpty && imageURL.isEmpty && fields.isEmpty && author.isEmpty { return nil }
    }
}

public struct DiscordEmoji: Equatable, Hashable, Sendable {
    /// Nothing for those that every computer has.
    public private(set) var id: EmojiID?
    public private(set) var name = ""

    public init(_ name: String) { self.name = name }
    init(_ json: inout JSONReader) {
        json.object { key, json in
            switch key { case "id": json.read(&id); case "name": json.read(&name); default: break }
        }
    }
    /// How it is written.
    public var text: String { id == nil ? name : ":\(name):" }
    /// Others can change its name, and it is still the same.
    public static func == (a: Self, b: Self) -> Bool { a.id == b.id && (a.id != nil || a.name == b.name) }
    public func hash(into h: inout Hasher) { if let id { h.combine(id) } else { h.combine(name) } }
}

public struct DiscordReaction: Equatable, Hashable, Sendable {
    public private(set) var emoji = DiscordEmoji("")
    public private(set) var count = 0, isMine = false

    init?(_ json: inout JSONReader) {
        json.object { key, json in
            switch key {
            case "emoji": emoji = DiscordEmoji(&json)
            case "count": json.read(&count)
            case "me": json.read(&isMine)
            default: break
            }
        }
        if count <= 0 || emoji.text.isEmpty { return nil }
    }
    init(_ emoji: DiscordEmoji) { self.emoji = emoji }
    mutating func add(_ n: Int, isMine mine: Bool) {
        // What somebody has done themselves is seen at once, and comes from Discord again later.
        if mine { if isMine == (n > 0) { return }; isMine = n > 0 }
        count += n
    }
}

public struct DiscordMessage: Identifiable, Equatable, Hashable, Sendable {
    public struct Reply: Equatable, Hashable, Sendable {
        public let id: MessageID
        public internal(set) var author = "", text = ""
    }
    public enum Sending: Equatable, Hashable, Sendable {
        case done, waiting
        /// Why it couldn't be sent, for people.
        case failed(String)
    }
    public package(set) var id = MessageID(0)
    public private(set) var channelID = ChannelID(0), guildID: GuildID?, author = DiscordUser(unknown: UserID(0)), kind = 0
    public private(set) var isEdited = false, replyTo: Reply?, attachments: [DiscordAttachment] = [], embeds: [DiscordEmbed] = []
    /// What it says.
    public package(set) var content = ""
    public package(set) var isPinned = false
    public private(set) var reactions: [DiscordReaction] = []
    /// The thread that began with it.
    public private(set) var threadID: ChannelID?, threadName = ""
    /// Whom it calls.
    public private(set) var mentionedUsers: [UserID] = [], mentionedRoles: [RoleID] = [], mentionsEverybody = false
    /// What the app that has sent it calls it.
    public private(set) var nonce = ""
    public package(set) var sending = Sending.done

    init?(_ json: inout JSONReader) {
        read(&json)
        if !id.isReal { return nil }
    }
    /// One that is on its way.
    package init(_ text: String, in channel: DiscordChannel, by author: DiscordUser, replyTo: DiscordMessage?, at seconds: Double) {
        id = MessageID(at: seconds)
        channelID = channel.id; guildID = channel.guildID; self.author = author; content = text; nonce = id.description; sending = .waiting
        self.replyTo = replyTo.map { Reply(id: $0.id, author: $0.author.displayName, text: $0.content) }
    }

    /// Reads what is there, and leaves alone what isn't: of a message that has changed, Discord may send only what is new.
    mutating func read(_ json: inout JSONReader) {
        json.object { key, json in
            switch key {
            case "id": json.read(&id)
            case "channel_id": json.read(&channelID)
            case "guild_id": json.read(&guildID)
            case "author": if let u = DiscordUser(&json) { author = u }
            case "content": json.read(&content)
            case "edited_timestamp": isEdited = json.string() != nil
            case "pinned": json.read(&isPinned)
            case "type": json.read(&kind)
            case "nonce": json.read(&nonce)
            case "mentions": mentionedUsers = json.compactMap { DiscordUser(&$0)?.id }
            case "mention_roles": mentionedRoles = json.compactMap { $0.id() }
            case "mention_everyone": json.read(&mentionsEverybody)
            case "referenced_message":
                if let m = DiscordMessage(&json) { replyTo = Reply(id: m.id, author: m.author.displayName, text: m.content) }
            case "message_reference":
                var ref: MessageID?
                json.object { if $0 == "message_id" { $1.read(&ref) } }
                if let ref, replyTo == nil { replyTo = Reply(id: ref) }
            case "attachments": attachments = json.compactMap { DiscordAttachment(&$0) }
            case "embeds": embeds = json.compactMap { DiscordEmbed(&$0) }
            case "reactions": reactions = json.compactMap { DiscordReaction(&$0) }
            case "thread":
                json.object { key, json in
                    switch key { case "id": json.read(&threadID); case "name": json.read(&threadName); default: break }
                }
            default: break
            }
        }
    }

    /// When it was sent, in seconds since the beginning of 1970.
    public var seconds: Double { id.seconds }
    /// Whether it is Discord that says something, such as that somebody has come. Then there is no text.
    public var isNotice: Bool { kind != 0 && kind != 19 && kind != 20 && kind != 23 }
    public var notice: String {
        switch kind {
        case 1: "has added somebody"
        case 2: "has left"
        case 3: "has called"
        case 4: "has changed the name of this conversation"
        case 6: "has pinned a message"
        case 7: "is new here. Say hello!"
        case 8...11: "has boosted this server"
        case 18: "has begun a thread"
        default: "has done something that this app doesn't know yet"
        }
    }
    package mutating func react(_ emoji: DiscordEmoji, isOn: Bool, isMine: Bool) {
        if let i = reactions.firstIndex(where: { $0.emoji == emoji }) {
            reactions[i].add(isOn ? 1 : -1, isMine: isMine)
            if reactions[i].count <= 0 { reactions.remove(at: i) }
        } else if isOn {
            var r = DiscordReaction(emoji)
            r.add(1, isMine: isMine)
            reactions.append(r)
        }
    }
}

/// What has changed about a message.
public struct MessageChange: Sendable {
    public let id: MessageID, channelID: ChannelID
    private let json: [UInt8]

    init?(_ json: Span<UInt8>) {
        var r = JSONReader(json)
        guard let m = DiscordMessage(&r) else { return nil }
        id = m.id; channelID = m.channelID
        self.json = [UInt8](capacity: json.count) { for i in json.indices { $0.append(json[i]) } }
    }
    public func apply(to m: inout DiscordMessage) {
        guard m.id == id else { return }
        var r = JSONReader(json.span)
        m.read(&r)
    }
}
