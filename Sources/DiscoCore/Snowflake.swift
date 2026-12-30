// Snowflake.swift — Zero-allocation 64-bit Discord Snowflake identifier and phantom-typed IDs.
// Pure Embedded Swift, zero Foundation, BitwiseCopyable value types.

// MARK: - Discord 64-bit Snowflake

/// A 64-bit Discord Snowflake identifier encoding a millisecond timestamp since the Discord epoch
/// (`2015-01-01T00:00:00.000Z`), internal worker ID, process ID, and per-millisecond increment.
@frozen
public struct Snowflake: RawRepresentable, Hashable, Comparable, Sendable, BitwiseCopyable, CustomStringConvertible {
    /// Discord epoch in UNIX milliseconds (`2015-01-01T00:00:00.000Z`).
    public static let discordEpochMilliseconds: UInt64 = 1_420_070_400_000

    /// Sentinel zero snowflake representing an unassigned or empty identifier.
    public static let zero = Snowflake(rawValue: 0)

    /// Raw unsigned 64-bit value.
    public let rawValue: UInt64

    /// Creates a snowflake from its raw 64-bit integer value.
    @inlinable
    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    /// Creates a snowflake by parsing an ASCII base-10 decimal span (`"0"`..`"18446744073709551615"`).
    @inlinable
    public init?(ascii bytes: borrowing Span<UInt8>) {
        guard !bytes.isEmpty && bytes.count <= 20 else { return nil }
        var acc: UInt64 = 0
        for i in 0..<bytes.count {
            let b = bytes[i]
            guard b >= 0x30 && b <= 0x39 else { return nil }
            let digit = UInt64(b &- 0x30)
            let (mul, ov1) = acc.multipliedReportingOverflow(by: 10)
            if ov1 { return nil }
            let (sum, ov2) = mul.addingReportingOverflow(digit)
            if ov2 { return nil }
            acc = sum
        }
        self.rawValue = acc
    }

    /// Creates a snowflake by parsing a decimal string.
    @inlinable
    public init?(_ string: String) {
        guard let parsed = Snowflake(ascii: string.utf8Span.span) else { return nil }
        self = parsed
    }

    /// Composes a snowflake from a UNIX millisecond timestamp and shard metadata.
    @inlinable
    public init(
        unixMilliseconds: UInt64,
        worker: UInt8 = 0,
        process: UInt8 = 0,
        increment: UInt16 = 0
    ) {
        let delta = unixMilliseconds >= Self.discordEpochMilliseconds
            ? (unixMilliseconds &- Self.discordEpochMilliseconds)
            : 0
        let tsBits = delta &<< 22
        let workerBits = UInt64(worker & 0x1F) &<< 17
        let processBits = UInt64(process & 0x1F) &<< 12
        let incBits = UInt64(increment & 0x0FFF)
        self.rawValue = tsBits | workerBits | processBits | incBits
    }

    /// `true` when `rawValue != 0`.
    @inlinable
    public var isValid: Bool { rawValue != 0 }

    /// Creation time in UNIX milliseconds since `1970-01-01T00:00:00Z`.
    @inlinable
    public var unixMilliseconds: UInt64 {
        (rawValue &>> 22) &+ Self.discordEpochMilliseconds
    }

    /// Creation time in whole UNIX seconds since `1970-01-01T00:00:00Z`.
    @inlinable
    public var unixSeconds: Int64 {
        Int64(unixMilliseconds / 1000)
    }

    /// 5-bit internal worker ID (`0...31`).
    @inlinable
    public var worker: UInt8 {
        UInt8((rawValue &>> 17) & 0x1F)
    }

    /// 5-bit internal process ID (`0...31`).
    @inlinable
    public var process: UInt8 {
        UInt8((rawValue &>> 12) & 0x1F)
    }

    /// 12-bit per-millisecond sequence increment (`0...4095`).
    @inlinable
    public var increment: UInt16 {
        UInt16(rawValue & 0x0FFF)
    }

    /// Formats the decimal representation directly into stack-allocated `SmallUTF8<24>` with zero heap allocation.
    public var smallText: SmallUTF8<24> {
        var digits = InlineArray<20, UInt8>(repeating: 0)
        var n = rawValue
        var count = 0
        if n == 0 {
            digits[0] = 0x30
            count = 1
        } else {
            while n > 0 {
                digits[count] = UInt8(0x30 &+ (n % 10))
                n /= 10
                count &+= 1
            }
        }
        var ordered = InlineArray<20, UInt8>(repeating: 0)
        for i in 0..<count { ordered[i] = digits[count &- 1 &- i] }
        return SmallUTF8<24>(ordered.span.extracting(first: count))
    }

    /// Base-10 decimal string representation used in Discord REST paths and JSON payloads.
    public var description: String {
        smallText.string
    }

    @inlinable
    public static func < (lhs: Snowflake, rhs: Snowflake) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

// MARK: - Phantom-Typed Domain Identifiers

/// Zero-overhead phantom-typed Discord identifier preventing accidental mixing of Guild, Channel,
/// Message, User, Role, and Emoji snowflakes at compile time.
@frozen
public struct TaggedID<Tag>: RawRepresentable, Hashable, Comparable, Sendable, BitwiseCopyable, CustomStringConvertible {
    public let rawValue: Snowflake

    @inlinable
    public init(rawValue: Snowflake) {
        self.rawValue = rawValue
    }

    @inlinable
    public init(_ rawValue: UInt64) {
        self.rawValue = Snowflake(rawValue: rawValue)
    }

    @inlinable
    public init?(_ decimal: String) {
        guard let sf = Snowflake(decimal) else { return nil }
        self.rawValue = sf
    }

    @inlinable
    public init?(ascii bytes: borrowing Span<UInt8>) {
        guard let sf = Snowflake(ascii: bytes) else { return nil }
        self.rawValue = sf
    }

    @inlinable
    public static var zero: Self { Self(rawValue: .zero) }

    @inlinable
    public var isValid: Bool { rawValue.isValid }

    @inlinable
    public var unixSeconds: Int64 { rawValue.unixSeconds }

    public var description: String { rawValue.description }

    @inlinable
    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Phantom tag namespace for strongly typed Discord snowflakes.
public enum IDTag {
    public enum Guild {}
    public enum Channel {}
    public enum Message {}
    public enum User {}
    public enum Role {}
    public enum Emoji {}
    public enum Attachment {}
}

public typealias GuildID = TaggedID<IDTag.Guild>
public typealias ChannelID = TaggedID<IDTag.Channel>
public typealias MessageID = TaggedID<IDTag.Message>
public typealias UserID = TaggedID<IDTag.User>
public typealias RoleID = TaggedID<IDTag.Role>
public typealias EmojiID = TaggedID<IDTag.Emoji>
public typealias AttachmentID = TaggedID<IDTag.Attachment>
