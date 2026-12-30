// Containers.swift — Embedded Swift non-escapable ByteCursor (SIMDKit), stack-allocated SmallUTF8<N>,
// fixed-capacity InlineRing<N, Element>, and typed DiscoError.
// Zero Foundation, zero Apple frameworks, zero unsafe.

public import SIMDKit
public import TLS
public import TLSCore

// MARK: - Typed Error Hierarchy

/// Typed error domain for ``DiscoCore`` REST, Gateway, JSON, and media operations.
public enum DiscoError: Error, Equatable, Hashable, Sendable {
    /// Underlying TLS 1.3 or HTTPS transport failure.
    case tls(TLSError)
    /// Underlying RFC 6455 WebSocket failure.
    case webSocket(WebSocketError)
    /// Discord REST API returned a non-2xx HTTP status code.
    case httpStatus(code: Int, message: String)
    /// Discord rate-limit bucket hit HTTP 429 (`retryAfterMilliseconds`).
    case rateLimited(retryAfterMilliseconds: Int)
    /// Malformed or unexpected JSON response payload.
    case invalidJSON
    /// Missing or invalid authentication token.
    case unauthorized
    /// Target URL or CDN asset URL was invalid.
    case invalidURL
    /// Gateway stream decompression (`ZlibStream`) failed.
    case decompressionFailed
    /// Gateway closed with a non-resumable Discord close code (e.g. `4004` Authentication Failed).
    case gatewayClosed(code: UInt16, reason: String)

    /// Concise human-readable description suitable for Embedded Swift UI banners and logs.
    public var summary: String {
        switch self {
        case .tls(let e): "TLS error: \(e.label)"
        case .webSocket(let e): "WebSocket error: \(e)"
        case .httpStatus(let code, let msg):
            msg.isEmpty ? "Discord HTTP \(code)" : "Discord HTTP \(code): \(msg)"
        case .rateLimited(let ms): "Rate limited — retry in \(ms) ms"
        case .invalidJSON: "Malformed JSON payload"
        case .unauthorized: "Invalid or missing Discord token"
        case .invalidURL: "Invalid URL"
        case .decompressionFailed: "Gateway zlib-stream decompression failed"
        case .gatewayClosed(let code, let reason):
            reason.isEmpty ? "Gateway closed (\(code))" : "Gateway closed (\(code)): \(reason)"
        }
    }
}

// MARK: - Non-Escapable SIMD ByteCursor

/// Zero-copy, lifetime-bound UTF-8 cursor over a `Span<UInt8>` with 16-byte SIMD predicate scanning.
public struct ByteCursor: ~Escapable {
    public let bytes: Span<UInt8>
    public var position: Int

    @_lifetime(copy bytes)
    public init(_ bytes: Span<UInt8>, position: Int = 0) {
        self.bytes = bytes
        self.position = position
    }

    @inline(always)
    public var isAtEnd: Bool { position >= bytes.count }

    @inline(always)
    public var remaining: Int { max(0, bytes.count &- position) }

    @inline(always)
    public var peek: UInt8? {
        position < bytes.count ? bytes[position] : nil
    }

    @inline(always)
    public mutating func advance(_ n: Int = 1) {
        position = min(bytes.count, position &+ n)
    }

    @_lifetime(copy self)
    public func slice(_ start: Int, _ end: Int) -> Span<UInt8> {
        bytes.extracting(start..<end)
    }

    /// Skips ASCII JSON whitespace (`' '`, `'\t'`, `'\n'`, `'\r'`).
    @inline(always)
    public mutating func skipWhitespace() {
        while position < bytes.count {
            let b = bytes[position]
            if b == 0x20 || b == 0x0A || b == 0x0D || b == 0x09 {
                position &+= 1
            } else {
                break
            }
        }
    }

    /// Scans forward from `position` using `SIMDKit` 16-byte NEON vector predicates.
    @inline(always)
    public func findNext(where predicate: (SIMD16<UInt8>) -> SIMDMask<SIMD16<UInt8.SIMDMaskScalar>>) -> Int? {
        bytes.bytes.firstByte(from: position, where: predicate)
    }
}

/// Exact ASCII span equality against a literal string without allocating.
@inline(always)
public func spanEqualsASCII(_ span: borrowing Span<UInt8>, _ literal: String) -> Bool {
    let lit = literal.utf8Span.span
    guard span.count == lit.count else { return false }
    for i in 0..<span.count where span[i] != lit[i] { return false }
    return true
}

/// Case-insensitive ASCII substring containment over raw UTF-8 spans.
public func spanContainsCaseInsensitiveASCII(_ hay: borrowing Span<UInt8>, _ needle: borrowing Span<UInt8>) -> Bool {
    guard needle.count > 0 else { return true }
    guard hay.count >= needle.count else { return false }
    let limit = hay.count &- needle.count
    for i in 0...limit {
        var match = true
        for j in 0..<needle.count {
            let a = (hay[i &+ j] >= 0x41 && hay[i &+ j] <= 0x5A) ? (hay[i &+ j] | 0x20) : hay[i &+ j]
            let b = (needle[j] >= 0x41 && needle[j] <= 0x5A) ? (needle[j] | 0x20) : needle[j]
            if a != b { match = false; break }
        }
        if match { return true }
    }
    return false
}

// MARK: - Stack-Allocated Generic-Int SmallUTF8<Capacity>

/// Stack-allocated, inline UTF-8 string storing up to `Capacity` bytes in an `InlineArray<Capacity, UInt8>`
/// with zero heap allocation. Ideal for usernames, channel names, hashes, discriminators, and snowflakes.
@frozen
public struct SmallUTF8<let Capacity: Int>: Equatable, Hashable, Sendable, BitwiseCopyable, CustomStringConvertible {
    private var storage: InlineArray<Capacity, UInt8>
    public private(set) var count: Int

    /// Creates an empty inline string.
    public init() {
        self.storage = InlineArray<Capacity, UInt8>(repeating: 0)
        self.count = 0
    }

    /// Creates an inline string from a UTF-8 byte span, truncating cleanly on a UTF-8 scalar boundary if needed.
    public init(_ bytes: borrowing Span<UInt8>) {
        self.storage = InlineArray<Capacity, UInt8>(repeating: 0)
        var take = min(bytes.count, Capacity)
        // Avoid splitting a multi-byte UTF-8 sequence when truncated
        if take < bytes.count && take > 0 {
            while take > 0 && (bytes[take] & 0xC0) == 0x80 {
                take &-= 1
            }
        }
        for i in 0..<take { self.storage[i] = bytes[i] }
        self.count = take
    }

    /// Creates an inline string from a Swift `String`.
    public init(_ string: String) {
        self.init(string.utf8Span.span)
    }

    /// `true` when zero bytes are stored.
    public var isEmpty: Bool { count == 0 }

    /// Lifetime-bound borrowed UTF-8 span of the stored bytes.
    public var span: Span<UInt8> {
        @_lifetime(borrow self)
        get { storage.span.extracting(first: count) }
    }

    /// Materializes a standard Swift `String`.
    public var string: String {
        guard count > 0 else { return "" }
        let bytes = [UInt8](capacity: count) { out in
            for i in 0..<count { out.append(storage[i]) }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    public var description: String { string }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for i in 0..<lhs.count where lhs.storage[i] != rhs.storage[i] { return false }
        return true
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(count)
        for i in 0..<count { hasher.combine(storage[i]) }
    }
}

// MARK: - Stack-Allocated Fixed-Capacity InlineRing<Capacity, Element>

/// Fixed-capacity ring buffer backed by `InlineArray<Capacity, Element?>` with zero heap allocations.
/// Used for recent Gateway latency samples, typing bursts, and bounded audit logs.
public struct InlineRing<let Capacity: Int, Element: Sendable>: Sendable {
    private var storage: InlineArray<Capacity, Element?>
    private var head: Int = 0
    public private(set) var count: Int = 0

    public init() {
        self.storage = InlineArray<Capacity, Element?>(repeating: nil)
    }

    public var isEmpty: Bool { count == 0 }

    /// Appends `element`, overwriting the oldest entry when full.
    public mutating func push(_ element: Element) {
        guard Capacity > 0 else { return }
        let idx = (head &+ count) % Capacity
        storage[idx] = element
        if count == Capacity {
            head = (head &+ 1) % Capacity
        } else {
            count &+= 1
        }
    }

    /// Accesses the `i`-th element in chronological (oldest-to-newest) order.
    public subscript(index: Int) -> Element? {
        guard index >= 0 && index < count else { return nil }
        return storage[(head &+ index) % Capacity]
    }

    /// Removes all stored entries.
    public mutating func clear() {
        for i in 0..<Capacity { storage[i] = nil }
        head = 0
        count = 0
    }
}
