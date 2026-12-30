// The numbers that everything on Discord is known by.

public import JSON

/// The number of a thing. That of a server can't be taken for that of a channel.
///
/// It also says when the thing was made, so what was made later is larger.
public struct Snowflake<Thing>: Hashable, Comparable, Sendable, CustomStringConvertible, JSONWritable {
    public let rawValue: UInt64

    public init(_ rawValue: UInt64) { self.rawValue = rawValue }
    /// One that is as new as a time, in seconds since the beginning of 1970.
    public init(at seconds: Double) { rawValue = UInt64(max(seconds * 1000 - 1_420_070_400_000, 0)) << 22 }

    /// When the thing was made, in seconds since the beginning of 1970.
    public var seconds: Double { Double((rawValue >> 22) + 1_420_070_400_000) / 1000 }
    public var description: String { "\(rawValue)" }
    /// Whether it was in what Discord has sent: nothing has the number 0.
    var isReal: Bool { rawValue != 0 }

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    /// In quotes: it is too large for the numbers of JavaScript.
    public func write(to json: inout JSONWriter) { json.value(description) }
}

/// What a ``Snowflake`` is the number of.
public enum Things {
    public enum Guild {}
    public enum Channel {}
    public enum Message {}
    public enum User {}
    public enum Role {}
    public enum Emoji {}
    public enum Attachment {}
}
public typealias GuildID = Snowflake<Things.Guild>
public typealias ChannelID = Snowflake<Things.Channel>
public typealias MessageID = Snowflake<Things.Message>
public typealias UserID = Snowflake<Things.User>
public typealias RoleID = Snowflake<Things.Role>
public typealias EmojiID = Snowflake<Things.Emoji>
public typealias AttachmentID = Snowflake<Things.Attachment>

extension JSONReader {
    mutating func id<Thing>() -> Snowflake<Thing>? { integer(UInt64.self).map { Snowflake($0) } }
    mutating func read<Thing>(_ id: inout Snowflake<Thing>) { if let v: Snowflake<Thing> = self.id() { id = v } }
    mutating func read<Thing>(_ id: inout Snowflake<Thing>?) { if let v: Snowflake<Thing> = self.id() { id = v } }
}
