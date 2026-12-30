// The connection over which Discord tells what happens.

import ByteCodecs
import Executors
import JSON
import LoomSystem
import Synchronization
import TLS
import _Concurrency

/// What happens.
public enum GatewayEvent: Sendable {
    case connection(GatewayState)
    case ready(GatewayReady)
    case guild(GuildContents), guildGone(GuildID)
    case message(DiscordMessage), messageChanged(MessageChange), messagesDeleted([MessageID], ChannelID)
    case typing(UserID, ChannelID, GuildID?)
    case presence(UserID, PresenceStatus, DiscordActivity?)
    case reaction(DiscordEmoji, isOn: Bool, by: UserID, MessageID, ChannelID)
    case voice(DiscordVoiceState)
    case channel(DiscordChannel, [DiscordUser]), channelGone(ChannelID)
}

public enum GatewayState: Equatable, Sendable {
    case offline, connecting
    /// - Parameter milliseconds: How long an answer takes. Nothing until there is one.
    case online(milliseconds: Int?)
    /// It tries again.
    case lost
    /// It doesn't. Why, for people.
    case refused(String)
}

/// What Discord says first.
public struct GatewayReady: Sendable {
    public private(set) var me: DiscordUser?, users: [DiscordUser] = [], guilds: [GuildContents] = [], folders: [DiscordGuildFolder] = [], privateChannels: [DiscordChannel] = []
    var session = "", url = ""

    init(_ json: inout JSONReader) {
        json.object { key, json in
            switch key {
            case "session_id": json.read(&session)
            case "resume_gateway_url": json.read(&url)
            case "user": me = DiscordUser(&json)
            case "users": users += json.compactMap { DiscordUser(&$0) }
            case "guilds": guilds = json.compactMap { GuildContents(&$0) }
            case "private_channels": privateChannels = json.compactMap { DiscordChannel(&$0, users: &users) }
            case "user_settings": json.object { key, json in if key == "guild_folders" { folders = json.compactMap { DiscordGuildFolder(&$0) } } }
            default: break
            }
        }
    }
}

/// What the app tells Discord over the same connection.
public enum GatewayCommand: Equatable, Sendable {
    case presence(PresenceStatus)

    var json: String {
        switch self {
        case .presence(let status):
            message(3) { $0.field("since", JSONNull()); $0.field("activities", [Int]()); $0.field("status", status.name); $0.field("afk", status == .idle) }
        }
    }
}
private func message(_ op: Int, _ data: (inout JSONWriter) -> Void) -> String {
    var w = JSONWriter()
    w.object { $0.field("op", op); $0.field("d") { $0.object(data) } }
    return w.string
}

/// What to say when, and what it means that Discord says something. It knows nothing of nets and threads, only of time.
struct GatewayTalk {
    enum Step: Equatable { case go, reconnect(after: Double), stop(String) }
    static let start = "wss://gateway.discord.gg"

    let session: DiscordSession
    private var id = "", resumeURL = "", last: Int?, tries = 0
    /// Whether Discord hears commands now.
    private(set) var isOnline = false
    // Of this connection
    private var interval = 0.0, nextBeat = Double.infinity, saidAt: Double?, delay: Int?

    init(_ session: DiscordSession) { self.session = session }

    var url: String { (id.isEmpty || !resumeURL.hasPrefix("wss://") ? Self.start : resumeURL) + "/?v=10&encoding=json&compress=zlib-stream" }

    /// A new connection has begun. The one before knows nothing of it.
    mutating func begin() { isOnline = false; nextBeat = .infinity; saidAt = nil; delay = nil }

    /// - Parameters:
    ///   - now: Seconds that only go forward.
    ///   - dice: From 0 to 1. All apps that have lost their connection at once shouldn't come back at once.
    mutating func hear(_ json: Span<UInt8>, now: Double, dice: Double, events: inout [GatewayEvent], say: inout [String]) -> Step {
        // What it is about can come after what it says, so that is read a second time.
        var r = JSONReader(json), op = -1, name = "", count: Int?
        r.object { key, json in
            switch key {
            case "op": json.read(&op)
            case "s": count = json.integer()
            case "t": json.read(&name)
            default: break
            }
        }
        if let count { last = count }
        switch op {
        case 10:
            interval = 41.25
            Self.data(json) { $0.object { key, json in if key == "heartbeat_interval", let ms = json.double(), ms.isFinite { interval = min(max(ms / 1000, 1), 600) } } }
            nextBeat = now + interval * dice
            say.append(id.isEmpty || last == nil ? identify : resume)
        case 1: beat(now, &say)
        case 11:
            if let then = saidAt {
                saidAt = nil
                let ms = Int((now - then) * 1000)
                if delay == nil || abs(ms - delay!) > 10 { delay = ms; events.append(.connection(.online(milliseconds: ms))) }
            }
        case 7: return .reconnect(after: 0)
        case 9:
            var canResume = false
            Self.data(json) { $0.read(&canResume) }
            if !canResume { forget() }
            tries += 1
            return .reconnect(after: 1 + 4 * dice)
        case 0:
            Self.data(json) { data in
                if name == "READY" {
                    let ready = GatewayReady(&data)
                    id = ready.session; resumeURL = ready.url
                    events.append(.ready(ready))
                } else if name != "RESUMED" {
                    if let e = Self.event(name, &data) { events.append(e) }
                    return
                }
                tries = 0; isOnline = true
                events.append(.connection(.online(milliseconds: delay)))
            }
        default: break
        }
        return .go
    }
    /// Is to be called again and again.
    mutating func tick(_ now: Double, say: inout [String]) -> Step {
        if now < nextBeat { return .go }
        // Nobody has answered the last time. The other side is gone, and the net hasn't noticed.
        if saidAt != nil { return lost(dice: 0) }
        beat(now, &say)
        return .go
    }
    /// The connection has ended, and nobody knows why.
    mutating func lost(dice: Double) -> Step {
        tries += 1
        return .reconnect(after: tries == 1 ? 0 : min(Double(1 << min(tries, 6)), 60) * (0.5 + dice / 2))
    }
    /// Discord has ended the connection, and says why.
    mutating func closed(_ code: UInt16, dice: Double) -> Step {
        switch code {
        case 4004:
            return .stop(session.authKind == .bot ? "Discord doesn't take this token any more. It may have been replaced by a new one."
                : "Discord has ended this session. It does that when you sign out, when your password changes, and when it notices an app that isn't its own. Look whether it has written to you.")
        case 4014: return .stop("The bot may not read messages yet. Switch on Message Content Intent under Bot in Discord's Developer Portal, and sign in again.")
        case 4010...4013: return .stop("Discord refuses the connection (\(code)).")
        case 1000, 1001, 4003, 4007, 4009: forget()
        default: break
        }
        return lost(dice: dice)
    }

    private mutating func forget() { id = ""; resumeURL = ""; last = nil }
    private mutating func beat(_ now: Double, _ say: inout [String]) {
        var w = JSONWriter()
        w.object { $0.field("op", 1); if let last { $0.field("d", last) } else { $0.field("d", JSONNull()) } }
        say.append(w.string)
        saidAt = now; nextBeat = now + interval
    }
    private var identify: String {
        message(2) {
            $0.field("token", session.token)
            // Servers, their voices, messages, reactions and who writes; the same in conversations; and what messages say.
            if session.authKind == .bot { $0.field("intents", 1 << 0 | 1 << 7 | 1 << 9 | 1 << 10 | 1 << 11 | 1 << 12 | 1 << 13 | 1 << 14 | 1 << 15) }
            $0.field("properties") { $0.object { $0.field("os", "macOS"); $0.field("browser", "DiscoTime"); $0.field("device", "DiscoTime") } }
        }
    }
    private var resume: String { message(6) { $0.field("token", session.token); $0.field("session_id", id); $0.field("seq", last) } }

    /// Reads `d`.
    private static func data(_ json: Span<UInt8>, _ read: (inout JSONReader) -> Void) {
        var r = JSONReader(json)
        r.object { if $0 == "d" { read(&$1) } }
    }
    private static func event(_ name: String, _ json: inout JSONReader) -> GatewayEvent? {
        switch name {
        case "GUILD_CREATE": return GuildContents(&json).map { .guild($0) }
        case "MESSAGE_CREATE": return DiscordMessage(&json).map { .message($0) }
        case "MESSAGE_UPDATE": return MessageChange(json.raw()).map { .messageChanged($0) }
        case "VOICE_STATE_UPDATE": return DiscordVoiceState(&json).map { .voice($0) }
        case "CHANNEL_CREATE", "CHANNEL_UPDATE", "THREAD_CREATE", "THREAD_UPDATE":
            var users: [DiscordUser] = []
            return DiscordChannel(&json, users: &users).map { .channel($0, users) }
        default: break
        }
        // The others are only a few numbers.
        var id: UInt64?, channel: ChannelID?, message: MessageID?, user: UserID?, guild: GuildID?, ids: [MessageID] = []
        var emoji: DiscordEmoji?, status = "", activity: DiscordActivity?, isUnavailable = false
        json.object { key, json in
            switch key {
            case "id": id = json.integer()
            case "ids": ids = json.compactMap { $0.id() }
            case "channel_id": json.read(&channel)
            case "message_id": json.read(&message)
            case "user_id": json.read(&user)
            case "guild_id": json.read(&guild)
            case "user": json.object { if $0 == "id" { $1.read(&user) } }
            case "emoji": emoji = DiscordEmoji(&json)
            case "status": json.read(&status)
            case "activities": activity = json.compactMap { DiscordActivity(&$0) }.first
            case "unavailable": json.read(&isUnavailable)
            default: break
            }
        }
        switch name {
        // Discord can't reach it itself, and it comes back.
        case "GUILD_DELETE": return isUnavailable ? nil : id.map { .guildGone(GuildID($0)) }
        case "CHANNEL_DELETE", "THREAD_DELETE": return id.map { .channelGone(ChannelID($0)) }
        case "MESSAGE_DELETE": if let id, let channel { return .messagesDeleted([MessageID(id)], channel) }
        case "MESSAGE_DELETE_BULK": if let channel { return .messagesDeleted(ids, channel) }
        case "TYPING_START": if let user, let channel { return .typing(user, channel, guild) }
        case "PRESENCE_UPDATE": if let user { return .presence(user, PresenceStatus(status), activity) }
        case "MESSAGE_REACTION_ADD", "MESSAGE_REACTION_REMOVE":
            if let emoji, let user, let message, let channel { return .reaction(emoji, isOn: name.hasSuffix("ADD"), by: user, message, channel) }
        default: break
        }
        return nil
    }
}

/// Stays connected to Discord, and tells what happens.
public final class DiscordGateway: Sendable {
    private let waiting = Mutex<[GatewayCommand]>([])

    public init() {}

    /// Says something as soon as there is a connection.
    public func send(_ command: GatewayCommand) { waiting.withLock { $0.append(command) } }

    /// Runs until its task is cancelled, or Discord doesn't want this session. While it is connected, it needs a thread of its own.
    /// - Parameter tell: Is told what happens, in the order in which it does.
    @concurrent public func run(_ session: DiscordSession, tell: @Sendable ([GatewayEvent]) async -> Void) async {
        var talk = GatewayTalk(session), isFirst = true
        while !Task.isCancelled {
            await tell([.connection(isFirst ? .connecting : .lost)])
            isFirst = false
            let step = await connect(&talk, tell)
            switch step {
            case .go: break
            case .reconnect(let seconds): if seconds > 0 { _ = await Executors.sleep(seconds: seconds) }
            case .stop(let why): await tell([.connection(.refused(why))]); return
            }
        }
    }

    private func connect(_ talk: inout GatewayTalk, _ tell: @Sendable ([GatewayEvent]) async -> Void) async -> GatewayTalk.Step {
        talk.begin()
        guard var socket = try? WebSocketConnection(url: talk.url, userAgent: talk.session.userAgent) else { return talk.lost(dice: .random(in: 0...1)) }
        // What Discord packs goes on from one message to the next.
        var zlib = ZlibStream(), step = GatewayTalk.Step.go
        while step == .go && !Task.isCancelled {
            var say: [String] = [], events: [GatewayEvent] = []
            step = talk.tick(Clock.uptime, say: &say)
            if step == .go {
                do throws(WebSocketError) {
                    // Commands wait at most this long.
                    switch try socket.receive(timeoutMilliseconds: 100) {
                    case .binary(let packed):
                        let text: [UInt8]?
                        do { text = try zlib.decompress(packed.span) } catch { step = talk.lost(dice: 0); break }
                        // It may come in several parts.
                        if let text { step = talk.hear(text.span, now: Clock.uptime, dice: .random(in: 0...1), events: &events, say: &say) }
                    case .text(let text): step = talk.hear(text.utf8Span.span, now: Clock.uptime, dice: .random(in: 0...1), events: &events, say: &say)
                    case .close(let code, _): step = talk.closed(code, dice: .random(in: 0...1))
                    case nil: break
                    }
                    if talk.isOnline { say += waiting.withLock { let all = $0; $0 = []; return all }.map { $0.json } }
                    for s in say { try socket.sendText(s) }
                } catch { step = talk.lost(dice: .random(in: 0...1)) }
            }
            if !events.isEmpty { await tell(events) }
        }
        // 1000 and 1001 would end the session, which is to go on. Only who leaves says so.
        socket.close(code: Task.isCancelled ? .normalClosure : .internalError)
        return step
    }
}
