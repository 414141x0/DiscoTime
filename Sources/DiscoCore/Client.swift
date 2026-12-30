// Asking Discord.

import Executors
import JSON
import LoomSystem
import Synchronization
public import TLS
public import TLSCore
import _Concurrency

/// Why something couldn't be done.
public enum DiscoError: Error, Equatable, Sendable {
    case unreachable(TLSError)
    /// Discord doesn't want to, and says why if it says anything.
    case refused(status: Int, reason: String)
    /// What came isn't what Discord sends.
    case unreadable

    /// For people.
    public var message: String {
        switch self {
        case .unreachable(.connectFailed): "Discord can't be reached. Are you online?"
        case .unreachable(.responseTooLarge): "It is too large."
        case .unreachable: "The connection to Discord was lost."
        case .refused(401, _): "Discord doesn't know this token."
        case .refused(429, _): "Discord has been asked too often. Try again in a moment."
        case .refused(_, let reason) where !reason.isEmpty: reason
        case .refused(let status, _): status == 403 ? "You may not do that here." : status == 404 ? "It isn't there any more." : status >= 500 ? "Discord has a problem. Try again later." : "Discord says no (\(status))."
        case .unreadable: "What came isn't from Discord."
        }
    }
}

/// What is asked of Discord.
public struct DiscordRequest: Sendable {
    public let method: String, url: String, authorization: String, userAgent: String, body: [UInt8], maxBytes: Int
}

/// Knows how long to wait. Discord bans who doesn't.
public final class DiscordLimits: Sendable {
    private struct State {
        /// Which limit counts for what is asked, and how much of each is left until when.
        var names: [String: String] = [:], left: [String: (count: Int, until: Double)] = [:], all = 0.0
    }
    private let state = Mutex(State())

    public init() {}

    /// How many seconds to wait until something can be asked. If none, it counts as asked.
    func wait(for route: String, now: Double) -> Double {
        state.withLock { s in
            if s.all > now { return s.all - now }
            guard let name = s.names[route], let l = s.left[name], l.until > now else { return 0 }
            if l.count <= 0 { return l.until - now }
            s.left[name] = (l.count - 1, l.until)
            return 0
        }
    }
    /// - Returns: How many seconds to wait before it is asked again, if it has to be.
    func learn(_ answer: HTTPSResponse, from route: String, now: Double) -> Double? {
        func seconds(_ header: String) -> Double? { answer.header(header).flatMap { Double($0) }.flatMap { $0.isFinite ? max($0, 0) : nil } }
        return state.withLock { s in
            let name = answer.header("x-ratelimit-bucket").map { $0 + route.drop { $0 != " " } } ?? route
            // What limits have been learnt long ago means nothing any more.
            if s.left.count > 500 { s.left = s.left.filter { $0.value.until > now }; s.names = s.names.filter { s.left[$0.value] != nil } }
            if answer.statusCode == 429 {
                var json = JSONReader(answer.body.span), wait = seconds("retry-after") ?? 1
                json.object { if $0 == "retry_after" { $1.read(&wait) } }
                wait = min(max(wait.isFinite ? wait : 1, 0.1), 86_400)
                if answer.header("x-ratelimit-global") != nil { s.all = now + wait } else { s.names[route] = name; s.left[name] = (0, now + wait) }
                return wait
            }
            if let left = answer.header("x-ratelimit-remaining").flatMap({ Int($0) }), let after = seconds("x-ratelimit-reset-after") {
                s.names[route] = name; s.left[name] = (left, now + after)
            }
            return nil
        }
    }
}

/// Asks Discord.
public struct DiscordClient: Sendable {
    /// Something that knows what Discord says: the net, or in tests what they want.
    public typealias Transport = @Sendable (DiscordRequest) throws(TLSError) -> HTTPSResponse

    public let session: DiscordSession
    private let transport: Transport, limits: DiscordLimits

    public init(_ session: DiscordSession, limits: DiscordLimits, transport: @escaping Transport = DiscordClient.net) { self.session = session; self.limits = limits; self.transport = transport }

    /// Asks over the net, always encrypted.
    public static let net: Transport = { r throws(TLSError) in
        try HTTPSClient.send(method: r.method, url: r.url, body: r.body, authorization: r.authorization, userAgent: r.userAgent, maxBytes: r.maxBytes)
    }

    /// - Parameter route: What limits count for, if it isn't the path. Discord counts for each channel and server, but not for each message.
    @discardableResult private func ask(_ method: String, _ path: String, route: String? = nil, _ body: (inout JSONWriter) -> Void = { _ in }) async throws(DiscoError) -> [UInt8] {
        var w = JSONWriter()
        body(&w)
        let route = "\(method) \(route ?? String(path.prefix { $0 != "?" }))"
        for turn in 0... {
            while case let seconds = limits.wait(for: route, now: Clock.uptime), seconds > 0 {
                if seconds > 30 { throw .refused(status: 429, reason: "") }
                _ = await Executors.sleep(seconds: seconds)
            }
            let answer: HTTPSResponse
            do { answer = try transport(DiscordRequest(method: method, url: "https://discord.com/api/v10" + path, authorization: session.authorization, userAgent: session.userAgent, body: w.bytes, maxBytes: 8 << 20)) } catch { throw .unreachable(error) }
            if limits.learn(answer, from: route, now: Clock.uptime) != nil, turn < 3 { continue }
            if 200..<300 ~= answer.statusCode { return answer.body }
            var json = JSONReader(answer.body.span), reason = ""
            json.object { if $0 == "message" { $1.read(&reason) } }
            throw .refused(status: answer.statusCode, reason: reason)
        }
        throw .unreadable
    }
    private func read<Value>(_ body: [UInt8], _ value: (inout JSONReader) -> Value?) throws(DiscoError) -> Value {
        var json = JSONReader(body.span)
        guard let v = value(&json), json.isAtEnd() else { throw .unreadable }
        return v
    }

    // MARK: Who and where

    public func me() async throws(DiscoError) -> DiscordUser { try read(await ask("GET", "/users/@me")) { DiscordUser(&$0) } }

    // MARK: Messages

    /// The newest messages of a channel, or those before one. The oldest comes first.
    public func messages(in channel: ChannelID, before: MessageID? = nil) async throws(DiscoError) -> [DiscordMessage] {
        let all = try read(await ask("GET", "/channels/\(channel)/messages?limit=50" + (before.map { "&before=\($0)" } ?? ""))) { $0.compactMap { DiscordMessage(&$0) } }
        return all.sorted { $0.id < $1.id }
    }
    public func pins(in channel: ChannelID) async throws(DiscoError) -> [DiscordMessage] {
        try read(await ask("GET", "/channels/\(channel)/messages/pins")) { json -> [DiscordMessage]? in
            var all: [DiscordMessage] = []
            json.object { if $0 == "items" { all = $1.compactMap { json in
                var m: DiscordMessage?
                json.object { if $0 == "message" { m = DiscordMessage(&$1) } }
                return m
            } } }
            return all
        }
    }
    /// Sends one that was made with ``DiscordMessage/init(_:in:by:replyTo:at:)``.
    public func send(_ m: DiscordMessage) async throws(DiscoError) -> DiscordMessage {
        try read(await ask("POST", "/channels/\(m.channelID)/messages") {
            $0.object {
                $0.field("content", m.content)
                // If it is sent a second time since the first answer got lost, Discord knows it by this.
                $0.field("nonce", m.nonce); $0.field("enforce_nonce", true)
                if let to = m.replyTo?.id { $0.field("message_reference") { $0.object { $0.field("message_id", to); $0.field("fail_if_not_exists", false) } } }
            }
        }) { DiscordMessage(&$0) }
    }
    public func edit(_ id: MessageID, in channel: ChannelID, to text: String) async throws(DiscoError) -> DiscordMessage {
        try read(await ask("PATCH", "/channels/\(channel)/messages/\(id)", route: "/channels/\(channel)/messages/") { $0.object { $0.field("content", text) } }) { DiscordMessage(&$0) }
    }
    public func delete(_ id: MessageID, in channel: ChannelID) async throws(DiscoError) { try await ask("DELETE", "/channels/\(channel)/messages/\(id)", route: "/channels/\(channel)/messages/") }
    public func pin(_ id: MessageID, in channel: ChannelID, _ isOn: Bool) async throws(DiscoError) {
        try await ask(isOn ? "PUT" : "DELETE", "/channels/\(channel)/messages/pins/\(id)", route: "/channels/\(channel)/messages/pins/")
    }
    public func react(_ emoji: DiscordEmoji, to id: MessageID, in channel: ChannelID, _ isOn: Bool) async throws(DiscoError) {
        let name = percentEncodeURLComponent(emoji.id.map { "\(emoji.name):\($0)" } ?? emoji.name)
        try await ask(isOn ? "PUT" : "DELETE", "/channels/\(channel)/messages/\(id)/reactions/\(name)/@me", route: "/channels/\(channel)/messages/reactions/")
    }
    /// Says that somebody writes something. The others see that for ten seconds.
    public func typing(in channel: ChannelID) async throws(DiscoError) { try await ask("POST", "/channels/\(channel)/typing") }

    /// The conversation with somebody, which begins with this if there was none.
    public func conversation(with user: UserID) async throws(DiscoError) -> (DiscordChannel, [DiscordUser]) {
        var users: [DiscordUser] = []
        let c = try read(await ask("POST", "/users/@me/channels") { $0.object { $0.field("recipient_id", user) } }) { DiscordChannel(&$0, users: &users) }
        return (c, users)
    }

    /// Gets a picture or a file. Who asks isn't told.
    public func download(_ url: String, maxBytes: Int) throws(DiscoError) -> [UInt8] {
        let answer: HTTPSResponse
        do { answer = try transport(DiscordRequest(method: "GET", url: url, authorization: "", userAgent: "DiscoTime/0.1", body: [], maxBytes: maxBytes)) } catch { throw .unreachable(error) }
        guard 200..<300 ~= answer.statusCode else { throw .refused(status: answer.statusCode, reason: "") }
        return answer.body
    }
}

/// Makes text that can stand in an address.
func percentEncodeURLComponent(_ value: String) -> String {
    let digits = Array("0123456789ABCDEF".utf8)
    var all: [UInt8] = []
    for b in value.utf8 {
        if b &- 0x30 < 10 || (b | 0x20) &- 0x61 < 26 || b == 0x2D || b == 0x2E || b == 0x5F || b == 0x7E { all.append(b) } else { all += [0x25, digits[Int(b >> 4)], digits[Int(b & 15)]] }
    }
    return String(decoding: all, as: UTF8.self)
}
