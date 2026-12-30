// DiscordREST.swift — Complete pure Embedded Swift Discord API v10 REST client over swift-tls.
// Uses SIMDBase64 for X-Super-Properties, DiscordRateLimiter (Sync.Mutex), and DiscordJSON.
// Zero URLSession, zero curl, zero Foundation, zero unsafe.

import ASN1
public import TLS
import _Concurrency

/// Pure Embedded Swift Discord API v10 REST client built over `swift-tls` ``HTTPSClient``.
public final class DiscordRESTClient: Sendable {
    public let rateLimiter = DiscordRateLimiter()

    /// Precomputed RFC 4648 Base64 `X-Super-Properties` header encoded once via 16-byte NEON `SIMDBase64`.
    public static let superPropertiesBase64: String = {
        var w = JSONWriter(capacity: 256)
        w.object { j in
            j.field("os", string: "Mac OS X", comma: false)
            j.field("browser", string: "DiscoTime")
            j.field("device", string: "")
            j.field("system_locale", string: "en-US")
            j.field("browser_user_agent", string: userAgentString)
            j.field("browser_version", string: "1.0.0")
            j.field("os_version", string: "15.0")
            j.field("release_channel", string: "stable")
            j.field("client_build_number", int: 350_000)
            j.field("client_event_source", null: ())
        }
        let encoded = SIMDBase64.encode(w.bytes.span)
        return String(decoding: encoded, as: UTF8.self)
    }()

    public static let userAgentString = "DiscoTime/1.0 (EmbeddedSwift-TLS; +https://github.com/414141x0/DiscoTime)"

    public init() {}

    // MARK: - Core Request Execution

    /// Executes a rate-limited Discord API v10 REST call over our pure Embedded Swift TLS 1.3 stack.
    public func call(
        method: String,
        path: String,
        routeKey: String,
        session: DiscordSession,
        jsonBody: [UInt8] = [],
        contentType: String = "application/json"
    ) async throws(DiscoError) -> HTTPSResponse {
        guard session.isSignedIn else { throw .unauthorized }
        let url = session.restBaseURL + path
        let headers = buildHeaders(for: session)

        for attempt in 0..<2 {
            await rateLimiter.waitIfNeeded(for: routeKey)
            let response: HTTPSResponse
            do {
                response = try HTTPSClient.send(
                    method: method,
                    url: url,
                    headers: headers,
                    body: jsonBody,
                    contentType: contentType,
                    authorization: session.authorizationHeader,
                    userAgent: Self.userAgentString
                )
            } catch {
                throw .tls(error)
            }

            rateLimiter.record(response: response, for: routeKey)

            if response.statusCode == 429 {
                let retryMS = DiscordJSON.parseRetryAfterMilliseconds(response.body.span)
                if attempt == 0 && retryMS <= 5000 {
                    continue
                }
                throw .rateLimited(retryAfterMilliseconds: retryMS)
            }
            if response.statusCode == 401 {
                throw .unauthorized
            }
            if response.statusCode < 200 || response.statusCode >= 300 {
                let msg = DiscordJSON.parseErrorMessage(response.body.span)
                throw .httpStatus(code: response.statusCode, message: msg)
            }
            return response
        }
        throw .rateLimited(retryAfterMilliseconds: 2000)
    }

    private func buildHeaders(for session: DiscordSession) -> [HTTPHeader] {
        var out: [HTTPHeader] = [
            HTTPHeader(name: "Accept", value: "application/json"),
            HTTPHeader(name: "Accept-Language", value: "en-US,en;q=0.9"),
        ]
        if session.authKind == .user {
            out.append(HTTPHeader(name: "Origin", value: "https://discord.com"))
            out.append(HTTPHeader(name: "X-Super-Properties", value: Self.superPropertiesBase64))
            out.append(HTTPHeader(name: "X-Discord-Locale", value: "en-US"))
        }
        return out
    }

    // MARK: - Users, Guilds & Channels

    /// Verifies the active token and returns the authenticated ``DiscordUser``.
    public func fetchMe(session: DiscordSession) async throws(DiscoError) -> DiscordUser {
        let resp = try await call(method: "GET", path: "/users/@me", routeKey: "GET /users/@me", session: session)
        var reader = JSONReader(resp.body.span)
        guard let user = DiscordJSON.parseUser(&reader) else { throw .invalidJSON }
        return user
    }

    /// Fetches all guilds the authenticated account belongs to.
    public func fetchGuilds(session: DiscordSession) async throws(DiscoError) -> [DiscordGuild] {
        let resp = try await call(method: "GET", path: "/users/@me/guilds", routeKey: "GET /users/@me/guilds", session: session)
        return DiscordJSON.parseGuildList(resp.body.span)
    }

    /// Fetches all channels inside `guildID`.
    public func fetchGuildChannels(guildID: GuildID, session: DiscordSession) async throws(DiscoError) -> [DiscordChannel] {
        let resp = try await call(
            method: "GET",
            path: "/guilds/\(guildID.description)/channels",
            routeKey: "GET /guilds/\(guildID.description)/channels",
            session: session
        )
        return DiscordJSON.parseChannelList(resp.body.span, defaultGuildID: guildID).channels
    }

    /// Fetches direct message and group DM channels along with recipient ``DiscordUser`` records.
    public func fetchPrivateChannels(session: DiscordSession) async throws(DiscoError) -> (channels: [DiscordChannel], users: [DiscordUser]) {
        let resp = try await call(method: "GET", path: "/users/@me/channels", routeKey: "GET /users/@me/channels", session: session)
        return DiscordJSON.parseChannelList(resp.body.span, defaultGuildID: nil)
    }

    // MARK: - Messages, Pins, Reactions & Typing

    /// Fetches up to `limit` chronological messages in `channelID` (optionally before `before`).
    public func fetchMessages(
        channelID: ChannelID,
        before: MessageID? = nil,
        limit: Int = 50,
        session: DiscordSession
    ) async throws(DiscoError) -> [DiscordMessage] {
        var path = "/channels/\(channelID.description)/messages?limit=\(min(max(limit, 1), 100))"
        if let before, before.isValid {
            path += "&before=\(before.description)"
        }
        let resp = try await call(
            method: "GET",
            path: path,
            routeKey: "GET /channels/\(channelID.description)/messages",
            session: session
        )
        return DiscordJSON.parseMessageList(resp.body.span)
    }

    /// Fetches pinned messages in `channelID`.
    public func fetchPinnedMessages(channelID: ChannelID, session: DiscordSession) async throws(DiscoError) -> [DiscordMessage] {
        let resp = try await call(
            method: "GET",
            path: "/channels/\(channelID.description)/pins",
            routeKey: "GET /channels/\(channelID.description)/pins",
            session: session
        )
        return DiscordJSON.parseMessageList(resp.body.span)
    }

    /// Sends a new chat message (optionally replying to `replyTo`).
    public func sendMessage(
        channelID: ChannelID,
        content: String,
        replyTo: MessageID? = nil,
        nonce: Snowflake? = nil,
        session: DiscordSession
    ) async throws(DiscoError) -> DiscordMessage {
        var w = JSONWriter(capacity: content.utf8.count &+ 128)
        w.object { j in
            j.field("content", string: content, comma: false)
            j.field("tts", bool: false)
            if let nonce, nonce.isValid {
                j.field("nonce", string: nonce.description)
            }
            if let replyTo, replyTo.isValid {
                j.raw(",\"message_reference\":")
                j.object { r in
                    r.field("message_id", string: replyTo.description, comma: false)
                    r.field("channel_id", string: channelID.description)
                    r.field("fail_if_not_exists", bool: false)
                }
            }
        }
        let resp = try await call(
            method: "POST",
            path: "/channels/\(channelID.description)/messages",
            routeKey: "POST /channels/\(channelID.description)/messages",
            session: session,
            jsonBody: w.bytes
        )
        guard let msg = DiscordJSON.parseMessage(resp.body.span) else { throw .invalidJSON }
        return msg
    }

    /// Edits an existing message's text content.
    public func editMessage(
        channelID: ChannelID,
        messageID: MessageID,
        content: String,
        session: DiscordSession
    ) async throws(DiscoError) -> DiscordMessage {
        var w = JSONWriter(capacity: content.utf8.count &+ 32)
        w.object { j in j.field("content", string: content, comma: false) }
        let resp = try await call(
            method: "PATCH",
            path: "/channels/\(channelID.description)/messages/\(messageID.description)",
            routeKey: "PATCH /channels/\(channelID.description)/messages",
            session: session,
            jsonBody: w.bytes
        )
        guard let msg = DiscordJSON.parseMessage(resp.body.span) else { throw .invalidJSON }
        return msg
    }

    /// Deletes a message in `channelID`.
    public func deleteMessage(
        channelID: ChannelID,
        messageID: MessageID,
        session: DiscordSession
    ) async throws(DiscoError) {
        _ = try await call(
            method: "DELETE",
            path: "/channels/\(channelID.description)/messages/\(messageID.description)",
            routeKey: "DELETE /channels/\(channelID.description)/messages",
            session: session
        )
    }

    /// Pins or unpins a message in `channelID`.
    public func setPinned(
        channelID: ChannelID,
        messageID: MessageID,
        pinned: Bool,
        session: DiscordSession
    ) async throws(DiscoError) {
        _ = try await call(
            method: pinned ? "PUT" : "DELETE",
            path: "/channels/\(channelID.description)/pins/\(messageID.description)",
            routeKey: "PIN /channels/\(channelID.description)/pins",
            session: session
        )
    }

    /// Adds or removes the current user's emoji reaction on a message.
    public func setReaction(
        channelID: ChannelID,
        messageID: MessageID,
        reaction: DiscordReaction,
        add: Bool,
        session: DiscordSession
    ) async throws(DiscoError) {
        _ = try await call(
            method: add ? "PUT" : "DELETE",
            path: "/channels/\(channelID.description)/messages/\(messageID.description)/reactions/\(reaction.routeIdentifier)/@me",
            routeKey: "REACT /channels/\(channelID.description)/reactions",
            session: session
        )
    }

    /// Broadcasts a 10-second typing indicator in `channelID`.
    public func triggerTyping(channelID: ChannelID, session: DiscordSession) async throws(DiscoError) {
        _ = try await call(
            method: "POST",
            path: "/channels/\(channelID.description)/typing",
            routeKey: "POST /channels/\(channelID.description)/typing",
            session: session
        )
    }

    /// Marks `messageID` as read in `channelID` (user sessions).
    public func acknowledgeMessage(channelID: ChannelID, messageID: MessageID, session: DiscordSession) async throws(DiscoError) {
        var w = JSONWriter(capacity: 32)
        w.object { j in j.field("token", null: (), comma: false) }
        _ = try await call(
            method: "POST",
            path: "/channels/\(channelID.description)/messages/\(messageID.description)/ack",
            routeKey: "POST /channels/\(channelID.description)/ack",
            session: session,
            jsonBody: w.bytes
        )
    }

    /// Downloads raw image, video, avatar, or attachment bytes from Discord CDN over TLS 1.3.
    public func downloadMedia(url: String, maxBytes: Int = 16 * 1024 * 1024) throws(DiscoError) -> [UInt8] {
        guard url.hasPrefix("https://") else { throw .invalidURL }
        let resp: HTTPSResponse
        do {
            resp = try HTTPSClient.send(
                method: "GET",
                url: url,
                userAgent: Self.userAgentString,
                maxBytes: maxBytes
            )
        } catch {
            throw .tls(error)
        }
        guard resp.statusCode >= 200 && resp.statusCode < 300 else {
            throw .httpStatus(code: resp.statusCode, message: "CDN fetch failed")
        }
        return resp.body
    }
}
