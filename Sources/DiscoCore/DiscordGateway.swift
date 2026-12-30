// DiscordGateway.swift — Live pure Embedded Swift Discord Gateway v10 engine over
// swift-tls WebSocketConnection + ByteCodecs.ZlibStream + Sync.Mutex + Executors.
// Full HELLO / Heartbeat / ACK Latency / IDENTIFY / RESUME / Op 14 Lazy Guilds / Presence / Voice / Dispatch.

import ByteCodecs
import Executors
import LoomSystem
import SIMDKit
import Sync
import TLS
import TLSCore
import TLSTypes
import _Concurrency

// MARK: - Gateway Commands & Events

/// Outbound Gateway commands enqueued by UI/store threads and flushed on the WebSocket loop.
public enum GatewayCommand: Sendable {
    case updatePresence(status: PresenceStatus, activityName: String)
    case subscribeGuild(guildID: GuildID, channelID: ChannelID)
    case updateVoiceState(guildID: GuildID, channelID: ChannelID?, selfMute: Bool, selfDeaf: Bool)
    case disconnect
}

/// Decoded inbound Discord Gateway v10 events consumed by the UI store.
public enum GatewayEvent: Sendable {
    case stateChanged(GatewayConnectionState)
    case ready(DiscordReadySnapshot)
    case resumed
    case messageCreate(DiscordMessage)
    case messageUpdate(DiscordMessage)
    case messageDelete(channelID: ChannelID, messageID: MessageID)
    case typingStart(channelID: ChannelID, userID: UserID, timestampSeconds: Int64)
    case presenceUpdate(userID: UserID, status: PresenceStatus, activity: DiscordActivity?)
    case reactionAdd(channelID: ChannelID, messageID: MessageID, userID: UserID, emojiName: String, emojiID: EmojiID?)
    case reactionRemove(channelID: ChannelID, messageID: MessageID, userID: UserID, emojiName: String, emojiID: EmojiID?)
    case voiceStateUpdate(DiscordVoiceState)
    case channelCreate(DiscordChannel)
    case channelDelete(ChannelID)
    case guildCreate(
        guild: DiscordGuild,
        channels: [DiscordChannel],
        members: [DiscordGuildMember],
        voiceStates: [DiscordVoiceState],
        users: [DiscordUser]
    )
}

/// Result of a live unauthenticated Discord Gateway Op 10 `HELLO` diagnostic probe.
public struct GatewayProbeResult: Equatable, Sendable {
    public let cipherSuiteHex: String
    public let heartbeatIntervalMilliseconds: Int
    public let wasCompressed: Bool
    public let rawByteCount: Int
    public let inflatedByteCount: Int
}

// MARK: - Live Discord Gateway v10 Worker

/// Pure Embedded Swift Discord Gateway v10 WebSocket client built over ``WebSocketConnection``,
/// persistent `ByteCodecs.ZlibStream` (`compress=zlib-stream`), and `Sync.Mutex` queues.
public final class DiscordGatewayClient: Sendable {
    private struct QueueState: Sendable {
        var outbound: [GatewayCommand] = []
        var inbound: [GatewayEvent] = []
        var running: Bool = false
        var generation: UInt64 = 0
    }

    private let queues = Sync.Mutex(QueueState())

    public init() {}

    /// Performs a live TLS 1.3 + RFC 6455 WebSocket + `ZlibStream` probe against Discord's
    /// production Gateway edge and returns the parsed Op 10 `HELLO` diagnostics.
    @export(interface)
    public static func probeGatewayHello(
        url: String = "wss://gateway.discord.gg/?v=10&encoding=json&compress=zlib-stream"
    ) throws(DiscoError) -> GatewayProbeResult {
        var ws: WebSocketConnection
        do {
            ws = try WebSocketConnection(url: url, userAgent: DiscordRESTClient.userAgentString)
        } catch {
            throw .webSocket(error)
        }
        let suiteHex = "0x\(String(ws.connectionInfo.cipherSuite.rawValue, radix: 16))"
        var zlib = ZlibStream()

        for _ in 0..<8 {
            let msg: WebSocketMessage?
            do {
                msg = try ws.receive(timeoutMilliseconds: 5000)
            } catch {
                ws.close(code: .normalClosure)
                throw .webSocket(error)
            }
            guard let msg else { continue }
            switch msg {
            case .binary(let raw):
                let inflated: [UInt8]?
                do {
                    inflated = try zlib.decompress(raw.span)
                } catch {
                    ws.close(code: .normalClosure)
                    throw .decompressionFailed
                }
                guard let jsonBytes = inflated else { continue }
                let hb = parseHelloHeartbeatInterval(jsonBytes.span)
                guard hb > 0 else {
                    ws.close(code: .normalClosure)
                    throw .invalidJSON
                }
                ws.close(code: .normalClosure)
                return GatewayProbeResult(
                    cipherSuiteHex: suiteHex,
                    heartbeatIntervalMilliseconds: hb,
                    wasCompressed: true,
                    rawByteCount: raw.count,
                    inflatedByteCount: jsonBytes.count
                )
            case .text(let s):
                let utf8 = [UInt8](s.utf8)
                let hb = parseHelloHeartbeatInterval(utf8.span)
                guard hb > 0 else {
                    ws.close(code: .normalClosure)
                    throw .invalidJSON
                }
                ws.close(code: .normalClosure)
                return GatewayProbeResult(
                    cipherSuiteHex: suiteHex,
                    heartbeatIntervalMilliseconds: hb,
                    wasCompressed: false,
                    rawByteCount: utf8.count,
                    inflatedByteCount: utf8.count
                )
            case .close(let code, let reason):
                ws.close(code: .normalClosure)
                throw .gatewayClosed(code: code, reason: reason)
            }
        }
        ws.close(code: .normalClosure)
        throw .invalidJSON
    }

    /// Starts the persistent Gateway loop on a background worker for `session`.
    public func start(session: DiscordSession) {
        guard session.isSignedIn else { return }
        let gen: UInt64 = queues.withLock { s in
            s.generation &+= 1
            s.running = true
            s.outbound.removeAll(keepingCapacity: true)
            s.inbound.removeAll(keepingCapacity: true)
            return s.generation
        }

        Task.detached {
            await self.runLoop(session: session, generation: gen)
        }
    }

    /// Enqueues an outbound Gateway command (presence update, lazy guild subscription, voice state).
    public func send(_ command: GatewayCommand) {
        queues.withLock { s in
            s.outbound.append(command)
        }
    }

    /// Requests clean disconnection and halts any reconnection loop.
    public func stop() {
        queues.withLock { s in
            s.generation &+= 1
            s.running = false
            s.outbound.append(.disconnect)
        }
    }

    /// Drains all newly received Gateway events for UI application.
    public func drainEvents() -> [GatewayEvent] {
        queues.withLock { s in
            guard !s.inbound.isEmpty else { return [] }
            let out = s.inbound
            s.inbound.removeAll(keepingCapacity: true)
            return out
        }
    }

    // MARK: - Private Gateway State Machine

    private func isActive(_ generation: UInt64) -> Bool {
        queues.withLock { $0.running && $0.generation == generation }
    }

    private func pushEvent(_ event: GatewayEvent, generation: UInt64) {
        queues.withLock { s in
            guard s.generation == generation else { return }
            s.inbound.append(event)
        }
    }

    private func popOutbound(generation: UInt64) -> [GatewayCommand] {
        queues.withLock { s in
            guard s.generation == generation, !s.outbound.isEmpty else { return [] }
            let out = s.outbound
            s.outbound.removeAll(keepingCapacity: true)
            return out
        }
    }

    private func runLoop(session: DiscordSession, generation: UInt64) async {
        var resumeURL = session.gatewayBaseURL
        var sessionID = ""
        var lastSequence: Int? = nil
        var attempt = 0

        while isActive(generation) {
            attempt &+= 1
            pushEvent(.stateChanged(attempt == 1 ? .connecting : .reconnecting(attempt: attempt)), generation: generation)

            let targetURL = (!sessionID.isEmpty && !resumeURL.isEmpty) ? ensureGatewayQuery(resumeURL) : session.gatewayBaseURL
            var ws: WebSocketConnection
            do {
                ws = try WebSocketConnection(url: targetURL, userAgent: DiscordRESTClient.userAgentString)
            } catch {
                pushEvent(.stateChanged(.error("Gateway connect failed: \(error)")), generation: generation)
                let delaySec = min(1 << min(attempt, 4), 16)
                _ = await Executors.sleep(seconds: Double(delaySec))
                continue
            }

            let cipherHex = "0x\(String(ws.connectionInfo.cipherSuite.rawValue, radix: 16))"
            pushEvent(.stateChanged(.handshaking(cipherHex: cipherHex)), generation: generation)

            var zlib = ZlibStream()
            var heartbeatIntervalSec: Double = 41.25
            var nextHeartbeatAt: Double = Clock.uptime + 41.25
            var lastHeartbeatSentAt: Double = 0
            var heartbeatAcked: Bool = true
            var didIdentify = false
            var shouldReconnect = true
            var fatalClose = false

            wsLoop: while isActive(generation) {
                // 1. Flush any queued outbound UI commands
                let cmds = popOutbound(generation: generation)
                for cmd in cmds {
                    switch cmd {
                    case .disconnect:
                        shouldReconnect = false
                    case .updatePresence(let status, let activityName):
                        let payload = Self.encodePresencePayload(status: status, activityName: activityName)
                        try? ws.sendText(payload)
                    case .subscribeGuild(let guildID, let channelID):
                        if session.authKind == .user {
                            let payload = Self.encodeLazySubscribePayload(guildID: guildID, channelID: channelID)
                            try? ws.sendText(payload)
                        }
                    case .updateVoiceState(let guildID, let channelID, let mute, let deaf):
                        let payload = Self.encodeVoiceStatePayload(guildID: guildID, channelID: channelID, selfMute: mute, selfDeaf: deaf)
                        try? ws.sendText(payload)
                    }
                }
                if !shouldReconnect || !isActive(generation) { break wsLoop }

                // 2. Heartbeat timer tick
                let now = Clock.uptime
                if didIdentify && now >= nextHeartbeatAt {
                    if !heartbeatAcked {
                        // Zombie connection — trigger Resume
                        break wsLoop
                    }
                    let hb = Self.encodeHeartbeatPayload(sequence: lastSequence)
                    do {
                        try ws.sendText(hb)
                        lastHeartbeatSentAt = now
                        heartbeatAcked = false
                        nextHeartbeatAt = now + heartbeatIntervalSec
                    } catch {
                        break wsLoop
                    }
                }

                // 3. Poll inbound WebSocket messages (80 ms responsiveness for outbound UI commands)
                let msg: WebSocketMessage?
                do {
                    msg = try ws.receive(timeoutMilliseconds: 80)
                } catch {
                    break wsLoop
                }
                guard let msg else { continue wsLoop }

                var jsonBytes: [UInt8] = []
                switch msg {
                case .binary(let raw):
                    do {
                        guard let inflated = try zlib.decompress(raw.span) else { continue wsLoop }
                        jsonBytes = inflated
                    } catch {
                        break wsLoop
                    }
                case .text(let s):
                    jsonBytes = [UInt8](s.utf8)
                case .close(let code, let reason):
                    if code == 4004 || code == 4010 || code == 4011 || code == 4012 || code == 4013 || code == 4014 {
                        fatalClose = true
                        shouldReconnect = false
                        pushEvent(.stateChanged(.error("Gateway closed (\(code)): \(reason)")), generation: generation)
                    } else if code == 4007 || code == 4009 {
                        sessionID = ""
                        lastSequence = nil
                    }
                    break wsLoop
                }

                // 4. Parse Gateway envelope { op, s, t, d }
                let env = Self.parseEnvelope(jsonBytes.span)
                if let seq = env.seq { lastSequence = seq }

                switch env.op {
                case 10: // HELLO
                    let hbMS = Self.parseHelloDataInterval(env.dataBytes.span)
                    heartbeatIntervalSec = max(5.0, Double(hbMS) / 1000.0)
                    nextHeartbeatAt = Clock.uptime + heartbeatIntervalSec * 0.5
                    heartbeatAcked = true
                    let authJSON: String
                    if !sessionID.isEmpty, let s = lastSequence {
                        authJSON = Self.encodeResumePayload(token: session.token, sessionID: sessionID, sequence: s)
                    } else {
                        authJSON = Self.encodeIdentifyPayload(session: session)
                    }
                    do {
                        try ws.sendText(authJSON)
                        didIdentify = true
                        attempt = 0
                    } catch {
                        break wsLoop
                    }

                case 1: // Server requests immediate heartbeat
                    let hb = Self.encodeHeartbeatPayload(sequence: lastSequence)
                    try? ws.sendText(hb)
                    lastHeartbeatSentAt = Clock.uptime

                case 11: // HEARTBEAT_ACK
                    heartbeatAcked = true
                    let rttMs = lastHeartbeatSentAt > 0 ? Int((Clock.uptime - lastHeartbeatSentAt) * 1000.0) : 0
                    pushEvent(.stateChanged(.connected(latencyMilliseconds: max(1, rttMs), cipherHex: cipherHex)), generation: generation)

                case 7: // RECONNECT
                    break wsLoop

                case 9: // INVALID_SESSION
                    let resumable = env.dataBytes.count >= 4 && env.dataBytes[0] == 0x74 // "true"
                    if !resumable {
                        sessionID = ""
                        lastSequence = nil
                    }
                    _ = await Executors.sleep(seconds: 1.5)
                    break wsLoop

                case 0: // DISPATCH
                    handleDispatch(
                        eventName: env.eventName,
                        data: env.dataBytes.span,
                        cipherHex: cipherHex,
                        sessionID: &sessionID,
                        resumeURL: &resumeURL,
                        generation: generation
                    )

                default:
                    continue wsLoop
                }
            }

            ws.close(code: shouldReconnect ? .goingAway : .normalClosure)
            if fatalClose || !shouldReconnect { break }
            _ = await Executors.sleep(seconds: 2.0)
        }

        if !isActive(generation) {
            pushEvent(.stateChanged(.offline), generation: generation)
        }
    }

    private func handleDispatch(
        eventName: String,
        data: Span<UInt8>,
        cipherHex: String,
        sessionID: inout String,
        resumeURL: inout String,
        generation: UInt64
    ) {
        switch eventName {
        case "READY":
            let snap = DiscordJSON.parseReadyPayload(data)
            if !snap.sessionID.isEmpty { sessionID = snap.sessionID }
            if !snap.resumeGatewayURL.isEmpty { resumeURL = snap.resumeGatewayURL }
            pushEvent(.ready(snap), generation: generation)
            pushEvent(.stateChanged(.connected(latencyMilliseconds: 0, cipherHex: cipherHex)), generation: generation)

        case "RESUMED":
            pushEvent(.resumed, generation: generation)
            pushEvent(.stateChanged(.connected(latencyMilliseconds: 0, cipherHex: cipherHex)), generation: generation)

        case "MESSAGE_CREATE":
            if let msg = DiscordJSON.parseMessage(data) {
                pushEvent(.messageCreate(msg), generation: generation)
            }

        case "MESSAGE_UPDATE":
            if let msg = DiscordJSON.parseMessage(data) {
                pushEvent(.messageUpdate(msg), generation: generation)
            }

        case "MESSAGE_DELETE":
            var r = JSONReader(data)
            var chID: ChannelID = .zero
            var msgID: MessageID = .zero
            r.forEachObjectField { key, reader in
                if spanEqualsASCII(key, "channel_id"), let sf = reader.readSnowflake() { chID = ChannelID(rawValue: sf) }
                else if spanEqualsASCII(key, "id"), let sf = reader.readSnowflake() { msgID = MessageID(rawValue: sf) }
                else { reader.skipValue() }
            }
            if chID.isValid && msgID.isValid {
                pushEvent(.messageDelete(channelID: chID, messageID: msgID), generation: generation)
            }

        case "TYPING_START":
            var r = JSONReader(data)
            var chID: ChannelID = .zero
            var uID: UserID = .zero
            var ts: Int64 = HTTPSClient.wallTimeSeconds()
            r.forEachObjectField { key, reader in
                if spanEqualsASCII(key, "channel_id"), let sf = reader.readSnowflake() { chID = ChannelID(rawValue: sf) }
                else if spanEqualsASCII(key, "user_id"), let sf = reader.readSnowflake() { uID = UserID(rawValue: sf) }
                else if spanEqualsASCII(key, "timestamp"), let t = reader.readInt() { ts = Int64(t) }
                else { reader.skipValue() }
            }
            if chID.isValid && uID.isValid {
                pushEvent(.typingStart(channelID: chID, userID: uID, timestampSeconds: ts), generation: generation)
            }

        case "PRESENCE_UPDATE":
            if let p = DiscordJSON.parsePresenceUpdate(data) {
                pushEvent(.presenceUpdate(userID: p.userID, status: p.status, activity: p.activity), generation: generation)
            }

        case "MESSAGE_REACTION_ADD", "MESSAGE_REACTION_REMOVE":
            var r = JSONReader(data)
            var chID: ChannelID = .zero
            var msgID: MessageID = .zero
            var uID: UserID = .zero
            var eName = ""
            var eID: EmojiID? = nil
            r.forEachObjectField { key, reader in
                if spanEqualsASCII(key, "channel_id"), let sf = reader.readSnowflake() { chID = ChannelID(rawValue: sf) }
                else if spanEqualsASCII(key, "message_id"), let sf = reader.readSnowflake() { msgID = MessageID(rawValue: sf) }
                else if spanEqualsASCII(key, "user_id"), let sf = reader.readSnowflake() { uID = UserID(rawValue: sf) }
                else if spanEqualsASCII(key, "emoji") {
                    reader.forEachObjectField { ek, er in
                        if spanEqualsASCII(ek, "name") { if !er.readNull() { eName = er.readString() ?? "" } }
                        else if spanEqualsASCII(ek, "id") { if !er.readNull(), let sf = er.readSnowflake() { eID = EmojiID(rawValue: sf) } }
                        else { er.skipValue() }
                    }
                } else {
                    reader.skipValue()
                }
            }
            if chID.isValid && msgID.isValid && !eName.isEmpty {
                if eventName == "MESSAGE_REACTION_ADD" {
                    pushEvent(.reactionAdd(channelID: chID, messageID: msgID, userID: uID, emojiName: eName, emojiID: eID), generation: generation)
                } else {
                    pushEvent(.reactionRemove(channelID: chID, messageID: msgID, userID: uID, emojiName: eName, emojiID: eID), generation: generation)
                }
            }

        case "VOICE_STATE_UPDATE":
            var r = JSONReader(data)
            if let vs = DiscordJSON.parseVoiceState(&r) {
                pushEvent(.voiceStateUpdate(vs), generation: generation)
            }

        case "CHANNEL_CREATE":
            var r = JSONReader(data)
            var users: [DiscordUser] = []
            if let ch = DiscordJSON.parseChannel(&r, usersOut: &users) {
                pushEvent(.channelCreate(ch), generation: generation)
            }

        case "CHANNEL_DELETE":
            var r = JSONReader(data)
            var chID: ChannelID = .zero
            r.forEachObjectField { key, reader in
                if spanEqualsASCII(key, "id"), let sf = reader.readSnowflake() { chID = ChannelID(rawValue: sf) }
                else { reader.skipValue() }
            }
            if chID.isValid { pushEvent(.channelDelete(chID), generation: generation) }

        case "GUILD_CREATE":
            var r = JSONReader(data)
            var chs: [DiscordChannel] = []
            var mems: [DiscordGuildMember] = []
            var vs: [DiscordVoiceState] = []
            var us: [DiscordUser] = []
            if let g = DiscordJSON.parseGuildObject(&r, channelsOut: &chs, membersOut: &mems, voiceOut: &vs, usersOut: &us) {
                pushEvent(.guildCreate(guild: g, channels: chs, members: mems, voiceStates: vs, users: us), generation: generation)
            }

        default:
            break
        }
    }

    // MARK: - Gateway JSON Payload Builders

    private func ensureGatewayQuery(_ base: String) -> String {
        if base.utf8Span.span.bytes.firstByte(where: { $0 .== 0x3F }) != nil {
            return base
        }
        return base.hasSuffix("/") ? "\(base)?v=10&encoding=json&compress=zlib-stream" : "\(base)/?v=10&encoding=json&compress=zlib-stream"
    }

    private static func parseEnvelope(_ json: Span<UInt8>) -> (op: Int, seq: Int?, eventName: String, dataBytes: [UInt8]) {
        var op = -1
        var seq: Int? = nil
        var eventName = ""
        var dataBytes: [UInt8] = []
        var reader = JSONReader(json)
        reader.forEachObjectField { key, r in
            if spanEqualsASCII(key, "op") {
                op = r.readInt() ?? -1
            } else if spanEqualsASCII(key, "s") {
                if !r.readNull() { seq = r.readInt() }
            } else if spanEqualsASCII(key, "t") {
                if !r.readNull() { eventName = r.readString() ?? "" }
            } else if spanEqualsASCII(key, "d") {
                let slice = r.captureRawValue()
                dataBytes = [UInt8](capacity: slice.bytes.count) { out in
                    for i in 0..<slice.bytes.count { out.append(slice.bytes[i]) }
                }
            } else {
                r.skipValue()
            }
        }
        return (op, seq, eventName, dataBytes)
    }

    private static func parseHelloHeartbeatInterval(_ envelope: Span<UInt8>) -> Int {
        var r = JSONReader(envelope)
        var op = -1
        var interval = 0
        r.forEachObjectField { key, reader in
            if spanEqualsASCII(key, "op") {
                op = reader.readInt() ?? -1
            } else if spanEqualsASCII(key, "d") {
                let dSlice = reader.captureRawValue()
                interval = parseHelloDataInterval(dSlice.bytes)
            } else {
                reader.skipValue()
            }
        }
        return op == 10 ? interval : 0
    }

    private static func parseHelloDataInterval(_ data: Span<UInt8>) -> Int {
        var r = JSONReader(data)
        var interval = 0
        r.forEachObjectField { key, reader in
            if spanEqualsASCII(key, "heartbeat_interval") {
                interval = reader.readInt() ?? 0
            } else {
                reader.skipValue()
            }
        }
        return interval
    }

    private static func encodeHeartbeatPayload(sequence: Int?) -> String {
        var w = JSONWriter(capacity: 32)
        w.object { j in
            j.field("op", int: 1, comma: false)
            if let s = sequence { j.field("d", int: s) } else { j.field("d", null: ()) }
        }
        return w.utf8String
    }

    private static func encodeIdentifyPayload(session: DiscordSession) -> String {
        var w = JSONWriter(capacity: 512)
        w.object { j in
            j.field("op", int: 2, comma: false)
            j.raw(",\"d\":")
            j.object { d in
                d.field("token", string: session.token, comma: false)
                if session.authKind == .user {
                    d.field("capabilities", int: 16381)
                } else {
                    // Guilds + GuildMessages + DirectMessages + MessageContent + Reactions + Typing + VoiceStates
                    d.field("intents", int: 37377)
                }
                d.raw(",\"properties\":")
                d.object { p in
                    p.field("os", string: "Mac OS X", comma: false)
                    p.field("browser", string: "DiscoTime")
                    p.field("device", string: "DiscoTime")
                }
                d.field("compress", bool: false)
                d.raw(",\"presence\":")
                d.object { pr in
                    pr.field("status", string: "online", comma: false)
                    pr.field("since", int: 0)
                    pr.raw(",\"activities\":[]")
                    pr.field("afk", bool: false)
                }
            }
        }
        return w.utf8String
    }

    private static func encodeResumePayload(token: String, sessionID: String, sequence: Int) -> String {
        var w = JSONWriter(capacity: 256)
        w.object { j in
            j.field("op", int: 6, comma: false)
            j.raw(",\"d\":")
            j.object { d in
                d.field("token", string: token, comma: false)
                d.field("session_id", string: sessionID)
                d.field("seq", int: sequence)
            }
        }
        return w.utf8String
    }

    private static func encodePresencePayload(status: PresenceStatus, activityName: String) -> String {
        var w = JSONWriter(capacity: 256)
        w.object { j in
            j.field("op", int: 3, comma: false)
            j.raw(",\"d\":")
            j.object { d in
                d.field("since", null: (), comma: false)
                d.field("status", string: status.apiValue)
                d.field("afk", bool: status == .idle)
                if activityName.isEmpty {
                    d.raw(",\"activities\":[]")
                } else {
                    d.raw(",\"activities\":[")
                    d.object { a in
                        a.field("name", string: "Custom Status", comma: false)
                        a.field("type", int: 4)
                        a.field("state", string: activityName)
                    }
                    d.raw("]")
                }
            }
        }
        return w.utf8String
    }

    private static func encodeLazySubscribePayload(guildID: GuildID, channelID: ChannelID) -> String {
        var w = JSONWriter(capacity: 256)
        w.object { j in
            j.field("op", int: 14, comma: false)
            j.raw(",\"d\":")
            j.object { d in
                d.field("guild_id", string: guildID.description, comma: false)
                d.field("typing", bool: true)
                d.field("threads", bool: true)
                d.field("activities", bool: true)
                d.raw(",\"channels\":{\"\(channelID.description)\":[[0,99]]}")
            }
        }
        return w.utf8String
    }

    private static func encodeVoiceStatePayload(guildID: GuildID, channelID: ChannelID?, selfMute: Bool, selfDeaf: Bool) -> String {
        var w = JSONWriter(capacity: 192)
        w.object { j in
            j.field("op", int: 4, comma: false)
            j.raw(",\"d\":")
            j.object { d in
                d.field("guild_id", string: guildID.description, comma: false)
                if let cid = channelID, cid.isValid {
                    d.field("channel_id", string: cid.description)
                } else {
                    d.field("channel_id", null: ())
                }
                d.field("self_mute", bool: selfMute)
                d.field("self_deaf", bool: selfDeaf)
            }
        }
        return w.utf8String
    }
}
