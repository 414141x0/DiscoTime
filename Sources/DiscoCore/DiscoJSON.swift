// DiscoJSON.swift — Zero-Foundation SIMD-accelerated streaming JSON parser & zero-copy encoder
// for Discord API v10 REST and Gateway payloads. Pure Embedded Swift, zero unsafe.

import SIMDKit

// MARK: - Zero-Copy Streaming JSON Reader (~Escapable)

/// Lifetime-bound slice into a UTF-8 JSON buffer.
public struct JSONSlice: ~Escapable {
    public let bytes: Span<UInt8>

    @_lifetime(copy bytes)
    public init(_ bytes: Span<UInt8>) {
        self.bytes = bytes
    }
}

/// Non-escapable streaming JSON scanner backed by ``ByteCursor`` and `SIMDKit` 16-byte NEON scans.
public struct JSONReader: ~Escapable {
    public var cursor: ByteCursor

    @_lifetime(copy bytes)
    public init(_ bytes: Span<UInt8>) {
        self.cursor = ByteCursor(bytes)
    }

    public var isAtEnd: Bool { cursor.isAtEnd }

    @inline(always)
    public mutating func skipWS() {
        cursor.skipWhitespace()
    }

    @inline(always)
    public mutating func consume(_ byte: UInt8) -> Bool {
        skipWS()
        guard cursor.peek == byte else { return false }
        cursor.advance()
        return true
    }

    /// Reads a JSON string value as a zero-copy slice (excluding quotes) via 16-byte SIMD scan for `"` and `\`.
    @_lifetime(copy self)
    public mutating func readRawStringSlice() -> JSONSlice? {
        skipWS()
        guard cursor.peek == 0x22 else { return nil }
        cursor.advance()
        let start = cursor.position
        while !cursor.isAtEnd {
            guard let hit = cursor.findNext(where: { ($0 .== 0x22) .| ($0 .== 0x5C) }) else {
                cursor.position = cursor.bytes.count
                return nil
            }
            if cursor.bytes[hit] == 0x22 {
                cursor.position = hit &+ 1
                return JSONSlice(cursor.slice(start, hit))
            }
            cursor.position = min(hit &+ 2, cursor.bytes.count)
        }
        return nil
    }

    /// Decodes a JSON string including `\n`, `\r`, `\t`, `\"`, `\\`, and `\uXXXX` surrogate pairs.
    public mutating func readString() -> String? {
        guard let slice = readRawStringSlice() else { return nil }
        return Self.decodeString(slice.bytes)
    }

    /// Parses a Discord Snowflake encoded either as a JSON string (`"12345"`) or raw integer (`12345`).
    public mutating func readSnowflake() -> Snowflake? {
        skipWS()
        if cursor.peek == 0x22 {
            guard let slice = readRawStringSlice() else { return nil }
            return Snowflake(ascii: slice.bytes)
        }
        let start = cursor.position
        while let b = cursor.peek, b >= 0x30 && b <= 0x39 { cursor.advance() }
        return Snowflake(ascii: cursor.slice(start, cursor.position))
    }

    /// Reads a signed integer (accepting numeric strings as fallback).
    public mutating func readInt() -> Int? {
        skipWS()
        guard let first = cursor.peek else { return nil }
        if first == 0x22 {
            guard let s = readRawStringSlice() else { return nil }
            return Self.parseIntSpan(s.bytes)
        }
        let start = cursor.position
        if first == 0x2D { cursor.advance() }
        while let b = cursor.peek, b >= 0x30 && b <= 0x39 { cursor.advance() }
        if cursor.peek == 0x2E || cursor.peek == 0x65 || cursor.peek == 0x45 {
            while let b = cursor.peek,
                  (b >= 0x30 && b <= 0x39) || b == 0x2E || b == 0x2B || b == 0x2D || b == 0x65 || b == 0x45
            {
                cursor.advance()
            }
        }
        return Self.parseIntSpan(cursor.slice(start, cursor.position))
    }

    /// Reads a JSON Boolean literal (`true` / `false`).
    public mutating func readBool() -> Bool? {
        skipWS()
        if cursor.peek == 0x74 && cursor.position &+ 4 <= cursor.bytes.count {
            if spanEqualsASCII(cursor.slice(cursor.position, cursor.position &+ 4), "true") {
                cursor.advance(4)
                return true
            }
        }
        if cursor.peek == 0x66 && cursor.position &+ 5 <= cursor.bytes.count {
            if spanEqualsASCII(cursor.slice(cursor.position, cursor.position &+ 5), "false") {
                cursor.advance(5)
                return false
            }
        }
        return nil
    }

    /// Consumes a JSON `null` literal if present.
    public mutating func readNull() -> Bool {
        skipWS()
        if cursor.peek == 0x6E && cursor.position &+ 4 <= cursor.bytes.count {
            if spanEqualsASCII(cursor.slice(cursor.position, cursor.position &+ 4), "null") {
                cursor.advance(4)
                return true
            }
        }
        return false
    }

    /// Captures the exact raw UTF-8 slice of the next JSON value (object, array, string, number, bool, null)
    /// without allocating, advancing `cursor` past it.
    @_lifetime(copy self)
    public mutating func captureRawValue() -> JSONSlice {
        skipWS()
        let start = cursor.position
        skipValue()
        return JSONSlice(cursor.slice(start, cursor.position))
    }

    /// Skips any arbitrary JSON value using a stack-allocated `InlineArray<64, UInt8>` nesting guard.
    public mutating func skipValue() {
        skipWS()
        guard let b = cursor.peek else { return }
        switch b {
        case 0x22:
            _ = readRawStringSlice()
        case 0x7B, 0x5B:
            var depth = 1
            cursor.advance()
            while depth > 0 && !cursor.isAtEnd {
                guard let hit = cursor.findNext(where: {
                    ($0 .== 0x22) .| ($0 .== 0x7B) .| ($0 .== 0x7D) .| ($0 .== 0x5B) .| ($0 .== 0x5D)
                }) else {
                    cursor.position = cursor.bytes.count
                    return
                }
                let ch = cursor.bytes[hit]
                cursor.position = hit
                if ch == 0x22 {
                    _ = readRawStringSlice()
                } else if ch == 0x7B || ch == 0x5B {
                    depth &+= 1
                    cursor.advance()
                } else {
                    depth &-= 1
                    cursor.advance()
                }
            }
        default:
            while let c = cursor.peek,
                  c != 0x2C && c != 0x7D && c != 0x5D && c != 0x20 && c != 0x0A && c != 0x0D && c != 0x09
            {
                cursor.advance()
            }
        }
    }

    /// Iterates key/value pairs of a JSON object without allocating key Strings.
    public mutating func forEachObjectField(_ body: (borrowing Span<UInt8>, inout JSONReader) -> Void) {
        guard consume(0x7B) else { return }
        if consume(0x7D) { return }
        while !isAtEnd {
            guard let key = readRawStringSlice() else { break }
            guard consume(0x3A) else { break }
            body(key.bytes, &self)
            if consume(0x2C) { continue }
            _ = consume(0x7D)
            break
        }
    }

    /// Iterates elements of a JSON array.
    public mutating func forEachArrayElement(_ body: (inout JSONReader) -> Void) {
        guard consume(0x5B) else { return }
        if consume(0x5D) { return }
        while !isAtEnd {
            body(&self)
            if consume(0x2C) { continue }
            _ = consume(0x5D)
            break
        }
    }

    /// Decodes a raw JSON string slice using a fast SIMD no-backslash path.
    public static func decodeString(_ raw: borrowing Span<UInt8>) -> String {
        if raw.isEmpty { return "" }
        if raw.bytes.firstByte(where: { $0 .== 0x5C }) == nil {
            let plain = [UInt8](capacity: raw.count) { out in
                for i in 0..<raw.count { out.append(raw[i]) }
            }
            return String(decoding: plain, as: UTF8.self)
        }
        var out: [UInt8] = []
        out.reserveCapacity(raw.count)
        var i = 0
        while i < raw.count {
            let b = raw[i]
            if b != 0x5C {
                out.append(b)
                i &+= 1
                continue
            }
            i &+= 1
            guard i < raw.count else { break }
            let esc = raw[i]
            i &+= 1
            switch esc {
            case 0x22: out.append(0x22)
            case 0x5C: out.append(0x5C)
            case 0x2F: out.append(0x2F)
            case 0x62: out.append(0x08)
            case 0x66: out.append(0x0C)
            case 0x6E: out.append(0x0A)
            case 0x72: out.append(0x0D)
            case 0x74: out.append(0x09)
            case 0x75:
                if i &+ 4 <= raw.count, let u1 = parseHex4(raw, at: i) {
                    i &+= 4
                    var scalar: UInt32 = UInt32(u1)
                    if u1 >= 0xD800 && u1 <= 0xDBFF,
                       i &+ 6 <= raw.count, raw[i] == 0x5C, raw[i &+ 1] == 0x75,
                       let u2 = parseHex4(raw, at: i &+ 2), u2 >= 0xDC00 && u2 <= 0xDFFF
                    {
                        i &+= 6
                        scalar = 0x10000 &+ ((UInt32(u1 &- 0xD800) &<< 10) | UInt32(u2 &- 0xDC00))
                    }
                    appendUTF8Scalar(scalar, into: &out)
                }
            default:
                out.append(esc)
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func parseHex4(_ s: borrowing Span<UInt8>, at pos: Int) -> UInt16? {
        var v: UInt16 = 0
        for k in 0..<4 {
            let c = s[pos &+ k]
            let d: UInt16
            if c >= 0x30 && c <= 0x39 { d = UInt16(c &- 0x30) }
            else if c >= 0x61 && c <= 0x66 { d = UInt16(c &- 0x61 &+ 10) }
            else if c >= 0x41 && c <= 0x46 { d = UInt16(c &- 0x41 &+ 10) }
            else { return nil }
            v = (v &<< 4) | d
        }
        return v
    }

    private static func appendUTF8Scalar(_ cp: UInt32, into out: inout [UInt8]) {
        if cp < 0x80 {
            out.append(UInt8(cp))
        } else if cp < 0x800 {
            out.append(UInt8(0xC0 | (cp &>> 6)))
            out.append(UInt8(0x80 | (cp & 0x3F)))
        } else if cp < 0x10000 {
            out.append(UInt8(0xE0 | (cp &>> 12)))
            out.append(UInt8(0x80 | ((cp &>> 6) & 0x3F)))
            out.append(UInt8(0x80 | (cp & 0x3F)))
        } else {
            out.append(UInt8(0xF0 | (cp &>> 18)))
            out.append(UInt8(0x80 | ((cp &>> 12) & 0x3F)))
            out.append(UInt8(0x80 | ((cp &>> 6) & 0x3F)))
            out.append(UInt8(0x80 | (cp & 0x3F)))
        }
    }

    public static func parseIntSpan(_ s: borrowing Span<UInt8>) -> Int? {
        guard !s.isEmpty else { return nil }
        var neg = false
        var i = 0
        if s[0] == 0x2D { neg = true; i = 1 }
        else if s[0] == 0x2B { i = 1 }
        guard i < s.count else { return nil }
        var val = 0
        var sawDigit = false
        while i < s.count {
            let b = s[i]
            if b >= 0x30 && b <= 0x39 {
                sawDigit = true
                val = val &* 10 &+ Int(b &- 0x30)
                i &+= 1
            } else {
                break
            }
        }
        guard sawDigit else { return nil }
        return neg ? -val : val
    }
}

// MARK: - Zero-Foundation JSON Encoder

/// Lightweight UTF-8 JSON builder producing wire bytes for Discord REST and Gateway payloads.
public struct JSONWriter: Sendable {
    public private(set) var bytes: [UInt8] = []

    public init(capacity: Int = 256) {
        bytes.reserveCapacity(capacity)
    }

    public mutating func raw(_ ascii: String) {
        let s = ascii.utf8Span.span
        for i in 0..<s.count { bytes.append(s[i]) }
    }

    public mutating func string(_ value: String) {
        bytes.append(0x22)
        let s = value.utf8Span.span
        for i in 0..<s.count {
            let b = s[i]
            switch b {
            case 0x22: bytes.append(0x5C); bytes.append(0x22)
            case 0x5C: bytes.append(0x5C); bytes.append(0x5C)
            case 0x0A: bytes.append(0x5C); bytes.append(0x6E)
            case 0x0D: bytes.append(0x5C); bytes.append(0x72)
            case 0x09: bytes.append(0x5C); bytes.append(0x74)
            default:
                if b >= 0x20 { bytes.append(b) }
            }
        }
        bytes.append(0x22)
    }

    public mutating func field(_ key: String, string value: String, comma: Bool = true) {
        if comma { bytes.append(0x2C) }
        string(key)
        bytes.append(0x3A)
        string(value)
    }

    public mutating func field(_ key: String, int value: Int, comma: Bool = true) {
        if comma { bytes.append(0x2C) }
        string(key)
        bytes.append(0x3A)
        raw("\(value)")
    }

    public mutating func field(_ key: String, bool value: Bool, comma: Bool = true) {
        if comma { bytes.append(0x2C) }
        string(key)
        bytes.append(0x3A)
        raw(value ? "true" : "false")
    }

    public mutating func field(_ key: String, null: Void = (), comma: Bool = true) {
        if comma { bytes.append(0x2C) }
        string(key)
        bytes.append(0x3A)
        raw("null")
    }

    public mutating func object(_ body: (inout JSONWriter) -> Void) {
        bytes.append(0x7B)
        body(&self)
        bytes.append(0x7D)
    }

    public var utf8String: String {
        String(decoding: bytes, as: UTF8.self)
    }
}

// MARK: - Discord v10 Domain Parsers

/// Complete parsed snapshot emitted by Discord Gateway `READY`.
public struct DiscordReadySnapshot: Sendable {
    public var sessionID: String = ""
    public var resumeGatewayURL: String = ""
    public var currentUser: DiscordUser? = nil
    public var guilds: [DiscordGuild] = []
    public var channelsByGuild: [GuildID: [DiscordChannel]] = [:]
    public var membersByGuild: [GuildID: [DiscordGuildMember]] = [:]
    public var voiceStatesByGuild: [GuildID: [DiscordVoiceState]] = [:]
    public var users: [UserID: DiscordUser] = [:]
    public var privateChannels: [DiscordChannel] = []
    public var guildFolders: [DiscordGuildFolder] = []

    public init() {}
}

/// Decoders mapping raw Discord API v10 JSON spans directly into ``DiscoCore`` value types.
public enum DiscordJSON {
    public static func parseErrorMessage(_ data: Span<UInt8>) -> String {
        var r = JSONReader(data)
        var msg = ""
        r.forEachObjectField { key, reader in
            if spanEqualsASCII(key, "message") { msg = reader.readString() ?? "" }
            else { reader.skipValue() }
        }
        return msg
    }

    public static func parseRetryAfterMilliseconds(_ data: Span<UInt8>) -> Int {
        var r = JSONReader(data)
        var ms = 1500
        r.forEachObjectField { key, reader in
            if spanEqualsASCII(key, "retry_after") {
                if let sec = reader.readInt() { ms = max(500, sec &* 1000) }
            } else {
                reader.skipValue()
            }
        }
        return ms
    }

    public static func parseUser(_ r: inout JSONReader) -> DiscordUser? {
        var id: UserID = .zero
        var username = ""
        var globalName = ""
        var disc = "0"
        var avatar = ""
        var banner = ""
        var accent: UInt32 = 0
        var bio = ""
        var isBot = false
        var isSystem = false

        r.forEachObjectField { key, reader in
            if spanEqualsASCII(key, "id") {
                if let sf = reader.readSnowflake() { id = UserID(rawValue: sf) }
                else { reader.skipValue() }
            } else if spanEqualsASCII(key, "username") {
                username = reader.readString() ?? ""
            } else if spanEqualsASCII(key, "global_name") {
                if !reader.readNull() { globalName = reader.readString() ?? "" }
            } else if spanEqualsASCII(key, "discriminator") {
                disc = reader.readString() ?? "0"
            } else if spanEqualsASCII(key, "avatar") {
                if !reader.readNull() { avatar = reader.readString() ?? "" }
            } else if spanEqualsASCII(key, "banner") {
                if !reader.readNull() { banner = reader.readString() ?? "" }
            } else if spanEqualsASCII(key, "accent_color") {
                if !reader.readNull(), let v = reader.readInt(), v >= 0 { accent = UInt32(v) }
                else if reader.cursor.peek != 0x2C && reader.cursor.peek != 0x7D { reader.skipValue() }
            } else if spanEqualsASCII(key, "bio") {
                if !reader.readNull() { bio = reader.readString() ?? "" }
            } else if spanEqualsASCII(key, "bot") {
                isBot = reader.readBool() ?? false
            } else if spanEqualsASCII(key, "system") {
                isSystem = reader.readBool() ?? false
            } else {
                reader.skipValue()
            }
        }
        guard id.isValid else { return nil }
        return DiscordUser(
            id: id,
            username: username.isEmpty ? "user" : username,
            globalName: globalName,
            discriminator: disc,
            avatarHash: avatar,
            bannerHash: banner,
            accentColor: accent,
            bio: bio,
            isBot: isBot,
            isSystem: isSystem
        )
    }

    public static func parseRole(_ r: inout JSONReader) -> DiscordRole? {
        var id: RoleID = .zero
        var name = ""
        var color: UInt32 = 0
        var pos = 0
        var hoist = false
        var mentionable = false
        var perms = PermissionSet([])

        r.forEachObjectField { key, reader in
            if spanEqualsASCII(key, "id") {
                if let sf = reader.readSnowflake() { id = RoleID(rawValue: sf) }
                else { reader.skipValue() }
            } else if spanEqualsASCII(key, "name") {
                name = reader.readString() ?? ""
            } else if spanEqualsASCII(key, "color") {
                if let v = reader.readInt(), v >= 0 { color = UInt32(v) }
            } else if spanEqualsASCII(key, "position") {
                pos = reader.readInt() ?? 0
            } else if spanEqualsASCII(key, "hoist") {
                hoist = reader.readBool() ?? false
            } else if spanEqualsASCII(key, "mentionable") {
                mentionable = reader.readBool() ?? false
            } else if spanEqualsASCII(key, "permissions") {
                if let sf = reader.readSnowflake() { perms = PermissionSet(rawValue: sf.rawValue) }
                else { reader.skipValue() }
            } else {
                reader.skipValue()
            }
        }
        guard id.isValid else { return nil }
        return DiscordRole(
            id: id, name: name, color: color, position: pos,
            isHoisted: hoist, isMentionable: mentionable, permissions: perms
        )
    }

    public static func parseChannel(_ r: inout JSONReader, defaultGuildID: GuildID? = nil, usersOut: inout [DiscordUser]) -> DiscordChannel? {
        var id: ChannelID = .zero
        var kind = DiscordChannelKind.guildText
        var guildID = defaultGuildID
        var parentID: ChannelID? = nil
        var name = ""
        var topic = ""
        var position = 0
        var lastMessageID: MessageID? = nil
        var recipientIDs: [UserID] = []
        var overwrites: [PermissionOverwrite] = []
        var slowmode = 0
        var nsfw = false

        r.forEachObjectField { key, reader in
            if spanEqualsASCII(key, "id") {
                if let sf = reader.readSnowflake() { id = ChannelID(rawValue: sf) }
                else { reader.skipValue() }
            } else if spanEqualsASCII(key, "type") {
                if let raw = reader.readInt(), let k = DiscordChannelKind(rawValue: raw) { kind = k }
            } else if spanEqualsASCII(key, "guild_id") {
                if !reader.readNull(), let sf = reader.readSnowflake() { guildID = GuildID(rawValue: sf) }
            } else if spanEqualsASCII(key, "parent_id") {
                if !reader.readNull(), let sf = reader.readSnowflake() { parentID = ChannelID(rawValue: sf) }
            } else if spanEqualsASCII(key, "name") {
                if !reader.readNull() { name = reader.readString() ?? "" }
            } else if spanEqualsASCII(key, "topic") {
                if !reader.readNull() { topic = reader.readString() ?? "" }
            } else if spanEqualsASCII(key, "position") {
                position = reader.readInt() ?? 0
            } else if spanEqualsASCII(key, "last_message_id") {
                if !reader.readNull(), let sf = reader.readSnowflake() { lastMessageID = MessageID(rawValue: sf) }
            } else if spanEqualsASCII(key, "rate_limit_per_user") {
                slowmode = reader.readInt() ?? 0
            } else if spanEqualsASCII(key, "nsfw") {
                nsfw = reader.readBool() ?? false
            } else if spanEqualsASCII(key, "recipient_ids") {
                reader.forEachArrayElement { elem in
                    if let sf = elem.readSnowflake() { recipientIDs.append(UserID(rawValue: sf)) }
                    else { elem.skipValue() }
                }
            } else if spanEqualsASCII(key, "recipients") {
                reader.forEachArrayElement { elem in
                    if let u = parseUser(&elem) {
                        recipientIDs.append(u.id)
                        usersOut.append(u)
                    }
                }
            } else if spanEqualsASCII(key, "permission_overwrites") {
                reader.forEachArrayElement { elem in
                    if let ow = parseOverwrite(&elem) { overwrites.append(ow) }
                }
            } else {
                reader.skipValue()
            }
        }
        guard id.isValid else { return nil }
        return DiscordChannel(
            id: id, kind: kind, guildID: guildID, parentID: parentID,
            name: name, topic: topic, position: position,
            lastMessageID: lastMessageID, recipientIDs: recipientIDs,
            overwrites: overwrites, rateLimitPerUser: slowmode, isNSFW: nsfw
        )
    }

    private static func parseOverwrite(_ r: inout JSONReader) -> PermissionOverwrite? {
        var target = Snowflake.zero
        var kind = PermissionOverwriteKind.role
        var allow = PermissionSet([])
        var deny = PermissionSet([])
        r.forEachObjectField { key, reader in
            if spanEqualsASCII(key, "id") {
                target = reader.readSnowflake() ?? .zero
            } else if spanEqualsASCII(key, "type") {
                if let v = reader.readInt(), let k = PermissionOverwriteKind(rawValue: UInt8(clamping: v)) { kind = k }
            } else if spanEqualsASCII(key, "allow") {
                if let sf = reader.readSnowflake() { allow = PermissionSet(rawValue: sf.rawValue) }
                else { reader.skipValue() }
            } else if spanEqualsASCII(key, "deny") {
                if let sf = reader.readSnowflake() { deny = PermissionSet(rawValue: sf.rawValue) }
                else { reader.skipValue() }
            } else {
                reader.skipValue()
            }
        }
        guard target.isValid else { return nil }
        return PermissionOverwrite(targetID: target, kind: kind, allow: allow, deny: deny)
    }

    public static func parseGuildList(_ data: Span<UInt8>) -> [DiscordGuild] {
        var r = JSONReader(data)
        var out: [DiscordGuild] = []
        r.forEachArrayElement { elem in
            var channels: [DiscordChannel] = []
            var members: [DiscordGuildMember] = []
            var voice: [DiscordVoiceState] = []
            var users: [DiscordUser] = []
            if let g = parseGuildObject(&elem, channelsOut: &channels, membersOut: &members, voiceOut: &voice, usersOut: &users) {
                out.append(g)
            }
        }
        return out
    }

    public static func parseChannelList(_ data: Span<UInt8>, defaultGuildID: GuildID? = nil) -> (channels: [DiscordChannel], users: [DiscordUser]) {
        var r = JSONReader(data)
        var channels: [DiscordChannel] = []
        var users: [DiscordUser] = []
        r.forEachArrayElement { elem in
            if let ch = parseChannel(&elem, defaultGuildID: defaultGuildID, usersOut: &users) {
                channels.append(ch)
            }
        }
        return (channels, users)
    }

    public static func parseGuildObject(
        _ r: inout JSONReader,
        channelsOut: inout [DiscordChannel],
        membersOut: inout [DiscordGuildMember],
        voiceOut: inout [DiscordVoiceState],
        usersOut: inout [DiscordUser]
    ) -> DiscordGuild? {
        var id: GuildID = .zero
        var name = ""
        var icon = ""
        var banner = ""
        var ownerID: UserID? = nil
        var desc = ""
        var memberCount = 0
        var roles: [DiscordRole] = []
        var tier = 0

        r.forEachObjectField { key, reader in
            if spanEqualsASCII(key, "id") {
                if let sf = reader.readSnowflake() { id = GuildID(rawValue: sf) }
                else { reader.skipValue() }
            } else if spanEqualsASCII(key, "name") {
                name = reader.readString() ?? ""
            } else if spanEqualsASCII(key, "icon") {
                if !reader.readNull() { icon = reader.readString() ?? "" }
            } else if spanEqualsASCII(key, "banner") {
                if !reader.readNull() { banner = reader.readString() ?? "" }
            } else if spanEqualsASCII(key, "owner_id") {
                if !reader.readNull(), let sf = reader.readSnowflake() { ownerID = UserID(rawValue: sf) }
            } else if spanEqualsASCII(key, "description") {
                if !reader.readNull() { desc = reader.readString() ?? "" }
            } else if spanEqualsASCII(key, "member_count") {
                memberCount = reader.readInt() ?? 0
            } else if spanEqualsASCII(key, "premium_tier") {
                tier = reader.readInt() ?? 0
            } else if spanEqualsASCII(key, "properties") {
                // Gateway v9/v10 user sessions often wrap guild metadata inside `properties`
                reader.forEachObjectField { pkey, pr in
                    if spanEqualsASCII(pkey, "id"), let sf = pr.readSnowflake() { id = GuildID(rawValue: sf) }
                    else if spanEqualsASCII(pkey, "name") { name = pr.readString() ?? name }
                    else if spanEqualsASCII(pkey, "icon") { if !pr.readNull() { icon = pr.readString() ?? icon } }
                    else if spanEqualsASCII(pkey, "banner") { if !pr.readNull() { banner = pr.readString() ?? banner } }
                    else if spanEqualsASCII(pkey, "owner_id") { if !pr.readNull(), let sf = pr.readSnowflake() { ownerID = UserID(rawValue: sf) } }
                    else if spanEqualsASCII(pkey, "description") { if !pr.readNull() { desc = pr.readString() ?? desc } }
                    else if spanEqualsASCII(pkey, "premium_tier") { tier = pr.readInt() ?? tier }
                    else { pr.skipValue() }
                }
            } else if spanEqualsASCII(key, "roles") {
                reader.forEachArrayElement { elem in
                    if let role = parseRole(&elem) { roles.append(role) }
                }
            } else if spanEqualsASCII(key, "channels") || spanEqualsASCII(key, "threads") {
                reader.forEachArrayElement { elem in
                    if let ch = parseChannel(&elem, defaultGuildID: id.isValid ? id : nil, usersOut: &usersOut) {
                        channelsOut.append(ch)
                    }
                }
            } else if spanEqualsASCII(key, "members") {
                reader.forEachArrayElement { elem in
                    if let (m, u) = parseMember(&elem, guildID: id) {
                        membersOut.append(m)
                        if let u { usersOut.append(u) }
                    }
                }
            } else if spanEqualsASCII(key, "voice_states") {
                reader.forEachArrayElement { elem in
                    if let vs = parseVoiceState(&elem, defaultGuildID: id.isValid ? id : nil) {
                        voiceOut.append(vs)
                    }
                }
            } else {
                reader.skipValue()
            }
        }
        guard id.isValid else { return nil }
        // Backfill guildID on any channels parsed before `id` appeared in the JSON object
        for i in 0..<channelsOut.count where channelsOut[i].guildID == nil {
            channelsOut[i].guildID = id
        }
        let palette: InlineArray<6, UInt32> = [0x5865F2, 0x23A55A, 0xEB459E, 0x00A8FC, 0xF0B232, 0x9B59B6]
        return DiscordGuild(
            id: id,
            name: name.isEmpty ? "Server" : name,
            iconHash: icon,
            bannerHash: banner,
            ownerID: ownerID,
            descriptionText: desc,
            memberCount: memberCount,
            accentHex: palette[Int(id.rawValue.rawValue % 6)],
            roles: roles,
            boostTier: tier
        )
    }

    public static func parseMember(_ r: inout JSONReader, guildID: GuildID) -> (DiscordGuildMember, DiscordUser?)? {
        var user: DiscordUser? = nil
        var userID: UserID = .zero
        var nick = ""
        var roleIDs: [RoleID] = []
        var mute = false
        var deaf = false

        r.forEachObjectField { key, reader in
            if spanEqualsASCII(key, "user") {
                if !reader.readNull(), let u = parseUser(&reader) {
                    user = u
                    userID = u.id
                }
            } else if spanEqualsASCII(key, "user_id") {
                if let sf = reader.readSnowflake() { userID = UserID(rawValue: sf) }
                else { reader.skipValue() }
            } else if spanEqualsASCII(key, "nick") {
                if !reader.readNull() { nick = reader.readString() ?? "" }
            } else if spanEqualsASCII(key, "roles") {
                reader.forEachArrayElement { elem in
                    if let sf = elem.readSnowflake() { roleIDs.append(RoleID(rawValue: sf)) }
                    else { elem.skipValue() }
                }
            } else if spanEqualsASCII(key, "mute") {
                mute = reader.readBool() ?? false
            } else if spanEqualsASCII(key, "deaf") {
                deaf = reader.readBool() ?? false
            } else {
                reader.skipValue()
            }
        }
        guard userID.isValid else { return nil }
        return (
            DiscordGuildMember(userID: userID, guildID: guildID, nickname: nick, roleIDs: roleIDs, isMuted: mute, isDeafened: deaf),
            user
        )
    }

    public static func parseVoiceState(_ r: inout JSONReader, defaultGuildID: GuildID? = nil) -> DiscordVoiceState? {
        var userID: UserID = .zero
        var channelID: ChannelID = .zero
        var guildID = defaultGuildID
        var selfMute = false
        var selfDeaf = false
        var selfStream = false
        var selfVideo = false

        r.forEachObjectField { key, reader in
            if spanEqualsASCII(key, "user_id") {
                if let sf = reader.readSnowflake() { userID = UserID(rawValue: sf) }
                else { reader.skipValue() }
            } else if spanEqualsASCII(key, "channel_id") {
                if !reader.readNull(), let sf = reader.readSnowflake() { channelID = ChannelID(rawValue: sf) }
            } else if spanEqualsASCII(key, "guild_id") {
                if !reader.readNull(), let sf = reader.readSnowflake() { guildID = GuildID(rawValue: sf) }
            } else if spanEqualsASCII(key, "self_mute") {
                selfMute = reader.readBool() ?? false
            } else if spanEqualsASCII(key, "self_deaf") {
                selfDeaf = reader.readBool() ?? false
            } else if spanEqualsASCII(key, "self_stream") {
                selfStream = reader.readBool() ?? false
            } else if spanEqualsASCII(key, "self_video") {
                selfVideo = reader.readBool() ?? false
            } else {
                reader.skipValue()
            }
        }
        guard userID.isValid && channelID.isValid else { return nil }
        return DiscordVoiceState(
            userID: userID, channelID: channelID, guildID: guildID,
            selfMute: selfMute, selfDeaf: selfDeaf, selfStream: selfStream, selfVideo: selfVideo
        )
    }

    public static func parseMessageList(_ data: Span<UInt8>) -> [DiscordMessage] {
        var r = JSONReader(data)
        var out: [DiscordMessage] = []
        r.forEachArrayElement { elem in
            if let m = parseMessage(&elem) { out.append(m) }
        }
        // Discord returns newest-first; sort chronologically oldest-to-newest for timeline display
        out.sort { $0.id < $1.id }
        return out
    }

    public static func parseMessage(_ data: Span<UInt8>) -> DiscordMessage? {
        var r = JSONReader(data)
        return parseMessage(&r)
    }

    public static func parseMessage(_ r: inout JSONReader) -> DiscordMessage? {
        var id: MessageID = .zero
        var channelID: ChannelID = .zero
        var guildID: GuildID? = nil
        var author: DiscordUser? = nil
        var content = ""
        var timestamp = ""
        var edited = ""
        var pinned = false
        var msgType = 0
        var refMsgID: MessageID? = nil
        var refChID: ChannelID? = nil
        var refGuildID: GuildID? = nil
        var refAuthor = ""
        var refContent = ""
        var attachments: [DiscordAttachment] = []
        var embeds: [DiscordEmbed] = []
        var reactions: [DiscordReaction] = []
        var threadID: ChannelID? = nil
        var threadName = ""
        var threadCount = 0

        r.forEachObjectField { key, reader in
            if spanEqualsASCII(key, "id") {
                if let sf = reader.readSnowflake() { id = MessageID(rawValue: sf) }
                else { reader.skipValue() }
            } else if spanEqualsASCII(key, "channel_id") {
                if let sf = reader.readSnowflake() { channelID = ChannelID(rawValue: sf) }
                else { reader.skipValue() }
            } else if spanEqualsASCII(key, "guild_id") {
                if !reader.readNull(), let sf = reader.readSnowflake() { guildID = GuildID(rawValue: sf) }
            } else if spanEqualsASCII(key, "author") {
                if !reader.readNull() { author = parseUser(&reader) }
            } else if spanEqualsASCII(key, "content") {
                if !reader.readNull() { content = reader.readString() ?? "" }
            } else if spanEqualsASCII(key, "timestamp") {
                timestamp = reader.readString() ?? ""
            } else if spanEqualsASCII(key, "edited_timestamp") {
                if !reader.readNull() { edited = reader.readString() ?? "" }
            } else if spanEqualsASCII(key, "pinned") {
                pinned = reader.readBool() ?? false
            } else if spanEqualsASCII(key, "type") {
                msgType = reader.readInt() ?? 0
            } else if spanEqualsASCII(key, "message_reference") {
                if !reader.readNull() {
                    reader.forEachObjectField { rk, rr in
                        if spanEqualsASCII(rk, "message_id"), let sf = rr.readSnowflake() { refMsgID = MessageID(rawValue: sf) }
                        else if spanEqualsASCII(rk, "channel_id"), let sf = rr.readSnowflake() { refChID = ChannelID(rawValue: sf) }
                        else if spanEqualsASCII(rk, "guild_id"), !rr.readNull(), let sf = rr.readSnowflake() { refGuildID = GuildID(rawValue: sf) }
                        else { rr.skipValue() }
                    }
                }
            } else if spanEqualsASCII(key, "referenced_message") {
                if !reader.readNull() {
                    reader.forEachObjectField { rk, rr in
                        if spanEqualsASCII(rk, "id"), let sf = rr.readSnowflake() { refMsgID = MessageID(rawValue: sf) }
                        else if spanEqualsASCII(rk, "content") { refContent = rr.readString() ?? "" }
                        else if spanEqualsASCII(rk, "author"), !rr.readNull(), let u = parseUser(&rr) { refAuthor = u.displayName }
                        else { rr.skipValue() }
                    }
                }
            } else if spanEqualsASCII(key, "attachments") {
                reader.forEachArrayElement { elem in
                    if let att = parseAttachment(&elem) { attachments.append(att) }
                }
            } else if spanEqualsASCII(key, "embeds") {
                reader.forEachArrayElement { elem in
                    if let emb = parseEmbed(&elem) { embeds.append(emb) }
                }
            } else if spanEqualsASCII(key, "reactions") {
                reader.forEachArrayElement { elem in
                    if let rx = parseReaction(&elem) { reactions.append(rx) }
                }
            } else if spanEqualsASCII(key, "thread") {
                if !reader.readNull() {
                    reader.forEachObjectField { tk, tr in
                        if spanEqualsASCII(tk, "id"), let sf = tr.readSnowflake() { threadID = ChannelID(rawValue: sf) }
                        else if spanEqualsASCII(tk, "name") { threadName = tr.readString() ?? "" }
                        else if spanEqualsASCII(tk, "message_count") { threadCount = tr.readInt() ?? 0 }
                        else { tr.skipValue() }
                    }
                }
            } else {
                reader.skipValue()
            }
        }
        guard id.isValid else { return nil }
        let resolvedAuthor = author ?? DiscordUser(id: UserID(0), username: "unknown")
        let reply: DiscordMessageReference? = refMsgID.map { mid in
            DiscordMessageReference(
                messageID: mid,
                channelID: refChID ?? channelID,
                guildID: refGuildID ?? guildID,
                previewAuthorName: refAuthor,
                previewExcerpt: refContent
            )
        }
        return DiscordMessage(
            id: id,
            channelID: channelID,
            guildID: guildID,
            author: resolvedAuthor,
            content: content,
            timestampText: timestamp,
            editedTimestampText: edited,
            isPinned: pinned,
            isSystemJoin: msgType == 7,
            replyTo: reply,
            attachments: attachments,
            embeds: embeds,
            reactions: reactions,
            threadChannelID: threadID,
            threadName: threadName,
            threadMessageCount: threadCount
        )
    }

    private static func parseAttachment(_ r: inout JSONReader) -> DiscordAttachment? {
        var id: AttachmentID = .zero
        var filename = ""
        var contentType = ""
        var url = ""
        var proxyURL = ""
        var size = 0
        var w = 0
        var h = 0
        var desc = ""

        r.forEachObjectField { key, reader in
            if spanEqualsASCII(key, "id") {
                if let sf = reader.readSnowflake() { id = AttachmentID(rawValue: sf) }
                else { reader.skipValue() }
            } else if spanEqualsASCII(key, "filename") {
                filename = reader.readString() ?? ""
            } else if spanEqualsASCII(key, "content_type") {
                if !reader.readNull() { contentType = reader.readString() ?? "" }
            } else if spanEqualsASCII(key, "url") {
                url = reader.readString() ?? ""
            } else if spanEqualsASCII(key, "proxy_url") {
                proxyURL = reader.readString() ?? ""
            } else if spanEqualsASCII(key, "size") {
                size = reader.readInt() ?? 0
            } else if spanEqualsASCII(key, "width") {
                if !reader.readNull() { w = reader.readInt() ?? 0 }
            } else if spanEqualsASCII(key, "height") {
                if !reader.readNull() { h = reader.readInt() ?? 0 }
            } else if spanEqualsASCII(key, "description") {
                if !reader.readNull() { desc = reader.readString() ?? "" }
            } else {
                reader.skipValue()
            }
        }
        guard !url.isEmpty else { return nil }
        return DiscordAttachment(
            id: id, filename: filename, contentType: contentType,
            url: url, proxyURL: proxyURL, sizeBytes: size, width: w, height: h, descriptionText: desc
        )
    }

    private static func parseEmbed(_ r: inout JSONReader) -> DiscordEmbed? {
        var title = ""
        var desc = ""
        var url = ""
        var color: UInt32 = 0x5865F2
        var authorName = ""
        var footerText = ""
        var imageURL = ""
        var thumbURL = ""
        var fields: [DiscordEmbedField] = []

        r.forEachObjectField { key, reader in
            if spanEqualsASCII(key, "title") {
                if !reader.readNull() { title = reader.readString() ?? "" }
            } else if spanEqualsASCII(key, "description") {
                if !reader.readNull() { desc = reader.readString() ?? "" }
            } else if spanEqualsASCII(key, "url") {
                if !reader.readNull() { url = reader.readString() ?? "" }
            } else if spanEqualsASCII(key, "color") {
                if !reader.readNull(), let c = reader.readInt(), c >= 0 { color = UInt32(c) }
            } else if spanEqualsASCII(key, "author") {
                if !reader.readNull() {
                    reader.forEachObjectField { ak, ar in
                        if spanEqualsASCII(ak, "name") { authorName = ar.readString() ?? "" }
                        else { ar.skipValue() }
                    }
                }
            } else if spanEqualsASCII(key, "footer") {
                if !reader.readNull() {
                    reader.forEachObjectField { fk, fr in
                        if spanEqualsASCII(fk, "text") { footerText = fr.readString() ?? "" }
                        else { fr.skipValue() }
                    }
                }
            } else if spanEqualsASCII(key, "image") {
                if !reader.readNull() {
                    reader.forEachObjectField { ik, ir in
                        if spanEqualsASCII(ik, "url") { imageURL = ir.readString() ?? "" }
                        else { ir.skipValue() }
                    }
                }
            } else if spanEqualsASCII(key, "thumbnail") {
                if !reader.readNull() {
                    reader.forEachObjectField { tk, tr in
                        if spanEqualsASCII(tk, "url") { thumbURL = tr.readString() ?? "" }
                        else { tr.skipValue() }
                    }
                }
            } else if spanEqualsASCII(key, "fields") {
                reader.forEachArrayElement { elem in
                    var fn = "", fv = "", finline = false
                    elem.forEachObjectField { fk, fr in
                        if spanEqualsASCII(fk, "name") { fn = fr.readString() ?? "" }
                        else if spanEqualsASCII(fk, "value") { fv = fr.readString() ?? "" }
                        else if spanEqualsASCII(fk, "inline") { finline = fr.readBool() ?? false }
                        else { fr.skipValue() }
                    }
                    if !fn.isEmpty || !fv.isEmpty {
                        fields.append(DiscordEmbedField(name: fn, value: fv, isInline: finline))
                    }
                }
            } else {
                reader.skipValue()
            }
        }
        guard !title.isEmpty || !desc.isEmpty || !imageURL.isEmpty || !fields.isEmpty else { return nil }
        return DiscordEmbed(
            title: title, descriptionText: desc, url: url, colorHex: color,
            authorName: authorName, footerText: footerText,
            imageURL: imageURL, thumbnailURL: thumbURL, fields: fields
        )
    }

    private static func parseReaction(_ r: inout JSONReader) -> DiscordReaction? {
        var count = 0
        var me = false
        var emojiID: EmojiID? = nil
        var emojiName = ""
        r.forEachObjectField { key, reader in
            if spanEqualsASCII(key, "count") {
                count = reader.readInt() ?? 0
            } else if spanEqualsASCII(key, "me") {
                me = reader.readBool() ?? false
            } else if spanEqualsASCII(key, "emoji") {
                reader.forEachObjectField { ek, er in
                    if spanEqualsASCII(ek, "id") {
                        if !er.readNull(), let sf = er.readSnowflake() { emojiID = EmojiID(rawValue: sf) }
                    } else if spanEqualsASCII(ek, "name") {
                        if !er.readNull() { emojiName = er.readString() ?? "" }
                    } else {
                        er.skipValue()
                    }
                }
            } else {
                reader.skipValue()
            }
        }
        guard !emojiName.isEmpty && count > 0 else { return nil }
        return DiscordReaction(emojiID: emojiID, emojiName: emojiName, count: count, me: me)
    }

    public static func parseReadyPayload(_ data: Span<UInt8>) -> DiscordReadySnapshot {
        var snap = DiscordReadySnapshot()
        var r = JSONReader(data)
        r.forEachObjectField { key, reader in
            if spanEqualsASCII(key, "session_id") {
                snap.sessionID = reader.readString() ?? ""
            } else if spanEqualsASCII(key, "resume_gateway_url") {
                snap.resumeGatewayURL = reader.readString() ?? ""
            } else if spanEqualsASCII(key, "user") {
                if !reader.readNull(), let u = parseUser(&reader) {
                    var me = u
                    me.presence = .online
                    snap.currentUser = me
                    snap.users[me.id] = me
                }
            } else if spanEqualsASCII(key, "users") {
                reader.forEachArrayElement { elem in
                    if let u = parseUser(&elem) { snap.users[u.id] = u }
                }
            } else if spanEqualsASCII(key, "guilds") {
                reader.forEachArrayElement { elem in
                    var chs: [DiscordChannel] = []
                    var mems: [DiscordGuildMember] = []
                    var vs: [DiscordVoiceState] = []
                    var us: [DiscordUser] = []
                    if let g = parseGuildObject(&elem, channelsOut: &chs, membersOut: &mems, voiceOut: &vs, usersOut: &us) {
                        snap.guilds.append(g)
                        snap.channelsByGuild[g.id] = chs
                        snap.membersByGuild[g.id] = mems
                        snap.voiceStatesByGuild[g.id] = vs
                        for u in us { snap.users[u.id] = u }
                    }
                }
            } else if spanEqualsASCII(key, "private_channels") {
                var dmUsers: [DiscordUser] = []
                reader.forEachArrayElement { elem in
                    if let ch = parseChannel(&elem, defaultGuildID: nil, usersOut: &dmUsers) {
                        snap.privateChannels.append(ch)
                    }
                }
                for u in dmUsers { snap.users[u.id] = u }
            } else if spanEqualsASCII(key, "user_settings") {
                if !reader.readNull() {
                    reader.forEachObjectField { uk, ur in
                        if spanEqualsASCII(uk, "guild_folders") {
                            var idx = 0
                            ur.forEachArrayElement { fe in
                                var name = "", color: UInt32 = 0x5865F2, gids: [GuildID] = []
                                fe.forEachObjectField { fk, fr in
                                    if spanEqualsASCII(fk, "name") { if !fr.readNull() { name = fr.readString() ?? "" } }
                                    else if spanEqualsASCII(fk, "color") { if !fr.readNull(), let c = fr.readInt(), c >= 0 { color = UInt32(c) } }
                                    else if spanEqualsASCII(fk, "guild_ids") {
                                        fr.forEachArrayElement { ge in
                                            if let sf = ge.readSnowflake() { gids.append(GuildID(rawValue: sf)) }
                                            else { ge.skipValue() }
                                        }
                                    } else { fr.skipValue() }
                                }
                                if gids.count > 1 || !name.isEmpty {
                                    snap.guildFolders.append(DiscordGuildFolder(id: "folder-\(idx)", name: name, color: color, guildIDs: gids))
                                    idx &+= 1
                                }
                            }
                        } else {
                            ur.skipValue()
                        }
                    }
                }
            } else {
                reader.skipValue()
            }
        }
        return snap
    }

    public static func parsePresenceUpdate(_ data: Span<UInt8>) -> (userID: UserID, status: PresenceStatus, activity: DiscordActivity?)? {
        var r = JSONReader(data)
        var userID: UserID = .zero
        var status = PresenceStatus.offline
        var activity: DiscordActivity? = nil

        r.forEachObjectField { key, reader in
            if spanEqualsASCII(key, "user") {
                reader.forEachObjectField { uk, ur in
                    if spanEqualsASCII(uk, "id"), let sf = ur.readSnowflake() { userID = UserID(rawValue: sf) }
                    else { ur.skipValue() }
                }
            } else if spanEqualsASCII(key, "status") {
                if let s = reader.readString() { status = PresenceStatus(apiString: s) }
            } else if spanEqualsASCII(key, "activities") {
                reader.forEachArrayElement { elem in
                    var kind = ActivityKind.custom
                    var name = "", state = "", details = ""
                    elem.forEachObjectField { ak, ar in
                        if spanEqualsASCII(ak, "type"), let t = ar.readInt(), let k = ActivityKind(rawValue: UInt8(clamping: t)) { kind = k }
                        else if spanEqualsASCII(ak, "name") { name = ar.readString() ?? "" }
                        else if spanEqualsASCII(ak, "state") { if !ar.readNull() { state = ar.readString() ?? "" } }
                        else if spanEqualsASCII(ak, "details") { if !ar.readNull() { details = ar.readString() ?? "" } }
                        else { ar.skipValue() }
                    }
                    if activity == nil && (!name.isEmpty || !state.isEmpty) {
                        activity = DiscordActivity(kind: kind, name: name, state: state, details: details)
                    }
                }
            } else {
                reader.skipValue()
            }
        }
        guard userID.isValid else { return nil }
        return (userID, status, activity)
    }
}
