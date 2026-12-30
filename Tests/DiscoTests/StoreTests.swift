@testable import DiscoCore
@testable import DiscoUI
import FontLayout
import Foundation
import Loom
import LoomViews
import Synchronization
import Testing
import TLS
import TLSCore
import TLSTypes

private let arial = FontCascade(try! TextFont(data: Array(Data(contentsOf: URL(filePath: "/System/Library/Fonts/Supplemental/Arial.ttf")))))

/// A Discord that lives in a test.
final class Server: Sendable {
    struct Answer { var body = "", status = 200, headers: [HTTPHeader] = [] }
    private let answers = Mutex<[String: [Answer]]>([:]), log = Mutex<[DiscordRequest]>([])

    /// - Parameter all: One after the other. The last one stays.
    func say(_ all: Answer..., to what: String) { answers.withLock { $0[what] = all } }
    var requests: [DiscordRequest] { log.withLock { $0 } }
    func asked(_ what: String) -> [DiscordRequest] { requests.filter { Self.name($0) == what } }
    private static func name(_ r: DiscordRequest) -> String { "\(r.method) \(r.url.replacing("https://discord.com/api/v10", with: "").prefix { $0 != "?" })" }

    func answer(_ r: DiscordRequest) throws(TLSError) -> HTTPSResponse {
        log.withLock { $0.append(r) }
        let a = answers.withLock { all -> Answer? in
            guard let some = all[Self.name(r)] else { return nil }
            if some.count > 1 { all[Self.name(r)]!.removeFirst() }
            return some[0]
        }
        guard let a else { throw .connectFailed }
        return HTTPSResponse(statusCode: a.status, body: Array(a.body.utf8), cipherSuite: .aes128GCMSHA256, headers: a.headers)
    }
}

private func post(_ id: Int, _ text: String, by: Int = 2, more: String = "") -> String {
    #"{"id":"\#(id)","channel_id":"20","guild_id":"10","content":"\#(text)","author":{"id":"\#(by)","username":"u\#(by)"}\#(more)}"#
}

@Suite struct Asking {
    let server = Server()
    var client: DiscordClient { DiscordClient(DiscordSession(token: "t", authKind: .bot), limits: DiscordLimits()) { [server] r throws(TLSError) in try server.answer(r) } }

    @Test func `asks again after as long as Discord wants, also if that is a part of a second`() async throws {
        server.say(.init(body: #"{"message":"You are being rate limited.","retry_after":0.12,"global":false}"#, status: 429), .init(body: #"{"id":"1","username":"me"}"#), to: "GET /users/@me")
        let start = ContinuousClock.now
        #expect(try await client.me().username == "me")
        #expect(ContinuousClock.now - start >= .milliseconds(120) && server.requests.count == 2)
        #expect(server.requests[0].authorization == "Bot t")
    }
    @Test func `waits before Discord has to say so`() async throws {
        let c = client, page = Server.Answer(body: "[]", headers: [HTTPHeader(name: "x-ratelimit-bucket", value: "b"), HTTPHeader(name: "x-ratelimit-remaining", value: "0"), HTTPHeader(name: "x-ratelimit-reset-after", value: "0.2")])
        server.say(page, to: "GET /channels/20/messages")
        server.say(page, to: "GET /channels/21/messages")
        let start = ContinuousClock.now
        _ = try await c.messages(in: ChannelID(20))
        // Another channel has its own limit.
        _ = try await c.messages(in: ChannelID(21))
        #expect(ContinuousClock.now - start < .milliseconds(150))
        _ = try await c.messages(in: ChannelID(20))
        #expect(ContinuousClock.now - start >= .milliseconds(190))
    }
    @Test func `says why not`() async {
        server.say(.init(body: #"{"message":"Missing Access","code":50001}"#, status: 403), to: "GET /channels/20/messages")
        await #expect(throws: DiscoError.refused(status: 403, reason: "Missing Access")) { try await client.messages(in: ChannelID(20)) }
        await #expect(throws: DiscoError.unreachable(.connectFailed)) { try await client.me() }
        server.say(.init(body: "<html>"), to: "GET /users/@me")
        await #expect(throws: DiscoError.unreadable) { try await client.me() }
    }
    @Test func `an emoji in an address`() async throws {
        server.say(.init(status: 204), to: "PUT /channels/20/messages/1/reactions/%F0%9F%91%8D/@me")
        try await client.react(DiscordEmoji("👍"), to: MessageID(1), in: ChannelID(20), true)
    }
    @Test func `a picture's server isn't told who asks`() throws {
        _ = try? client.download("https://cdn.example/a.png", maxBytes: 10)
        #expect(server.requests[0].authorization.isEmpty && server.requests[0].maxBytes == 10)
    }
}

@MainActor @Suite struct StoreTests {
    let server = Server(), store: DiscoStore

    init() {
        store = DiscoStore(transport: { [server] r throws(TLSError) in try server.answer(r) }, listens: false)
        server.say(.init(body: #"{"id":"1","username":"me"}"#), to: "GET /users/@me")
        server.say(.init(body: "[\(post(200, "second")),\(post(100, "first"))]"), to: "GET /channels/20/messages")
        server.say(.init(status: 204), to: "POST /channels/20/typing")
    }
    private func wait(_ what: String, for isSo: () -> Bool) async {
        for _ in 0..<400 { if isSo() { return }; try? await Task.sleep(for: .milliseconds(5)) }
        Issue.record("It didn't happen: \(what)")
    }
    private func event(_ name: String, _ d: String) {
        var t = GatewayTalk(DiscordSession(token: "t")), events: [GatewayEvent] = [], say: [String] = []
        _ = t.hear(#"{"op":0,"s":1,"t":"\#(name)","d":\#(d)}"#.utf8Span.span, now: 0, dice: 0, events: &events, say: &say)
        store.hear(events)
    }
    private func signIn() async {
        store.signIn(DiscordSession(token: " t\n", authKind: .bot))
        await wait("signing in") { !store.isDemo }
        event("READY", #"{"session_id":"s","user":{"id":"1","username":"me"},"guilds":[{"id":"10","unavailable":true}]}"#)
        event("GUILD_CREATE", #"{"id":"10","name":"Home","owner_id":"3","roles":[{"id":"10","permissions":"68672"}],"channels":[{"id":"20","type":0,"name":"general"},{"id":"21","type":0,"name":"other"}],"members":[{"user":{"id":"1","username":"me"},"roles":[]}]}"#)
        await wait("loading") { texts == ["first", "second"] }
    }
    private var messages: [DiscordMessage] { store.workspace.history(ChannelID(20)).messages }
    private var texts: [String] { messages.map(\.content) }

    @Test func `signing in, and what is new`() async {
        await signIn()
        #expect(store.session.token == "t" && store.guild?.name == "Home" && store.channel?.name == "general")
        event("MESSAGE_CREATE", post(300, "third"))
        event("MESSAGE_UPDATE", #"{"id":"300","channel_id":"20","embeds":[{"title":"x"}]}"#)
        event("MESSAGE_DELETE", #"{"id":"100","channel_id":"20"}"#)
        #expect(texts == ["second", "third"] && messages[1].embeds.count == 1)
        #expect(store.workspace.news(in: ChannelID(20)) == (false, 0))
        event("MESSAGE_CREATE", #"{"id":"301","channel_id":"21","guild_id":"10","content":"<@1>","author":{"id":"2","username":"u2"},"mentions":[{"id":"1","username":"me"}]}"#)
        #expect(store.workspace.news(in: ChannelID(21)) == (true, 1) && store.workspace.news(in: GuildID(10)) == (true, 1))
        // The demo knows nothing of it.
        store.signOut()
        #expect(store.isDemo && store.workspace.guild(GuildID(10)) == nil && !store.workspace.guilds.isEmpty)
    }
    @Test func `a wrong token`() async {
        server.say(.init(body: #"{"message":"401: Unauthorized"}"#, status: 401), to: "GET /users/@me")
        store.signIn(DiscordSession(token: "wrong", authKind: .bot))
        await wait("the answer") { !store.isSigningIn }
        #expect(store.isDemo && store.signInProblem == "Discord doesn't know this token.")
    }
    @Test func `what is sent is there once`() async {
        await signIn()
        store.write("  hello\n")
        #expect(store.draft == "  hello\n")
        store.send()
        #expect(store.draft.isEmpty && texts.last == "hello" && messages.last?.sending == .waiting)
        // It fails, since the server knows nothing of it.
        await wait("failing") { if case .failed = messages.last?.sending { true } else { false } }
        #expect(texts.last == "hello")

        let nonce = messages.last!.nonce
        server.say(.init(body: post(400, "hello", by: 1, more: #","nonce":"\#(nonce)""#)), to: "POST /channels/20/messages")
        store.retry(messages.last!)
        await wait("sending") { messages.last?.id == MessageID(400) }
        event("MESSAGE_CREATE", post(400, "hello", by: 1, more: #","nonce":"\#(nonce)""#))
        #expect(texts == ["first", "second", "hello"] && messages.last?.sending == .done)
        #expect(String(decoding: server.asked("POST /channels/20/messages").last!.body, as: UTF8.self).contains(#""enforce_nonce":true"#))
    }
    @Test func `what Discord doesn't want is taken back`() async {
        await signIn()
        event("MESSAGE_CREATE", post(300, "mine", by: 1))
        let m = messages.last!
        store.react(DiscordEmoji("👍"), to: m)
        store.edit(m); store.write("changed"); store.send()
        store.pin(m)
        store.delete(messages.last!)
        #expect(messages.last!.sending == .waiting && messages.last!.reactions.count == 1 && texts.last == "changed")
        await wait("everything back") { texts == ["first", "second", "mine"] && messages.last!.reactions.isEmpty && !messages.last!.isPinned && messages.last!.sending == .done && store.toasts.count >= 4 }
    }
    @Test func `older messages`() async {
        let page = (1...50).reversed().map { post($0 + 100, "m\($0)") }.joined(separator: ",")
        server.say(.init(body: "[\(page)]"), .init(body: "[\(post(7, "oldest"))]"), to: "GET /channels/20/messages")
        store.signIn(DiscordSession(token: "t"))
        await wait("signing in") { !store.isDemo }
        event("GUILD_CREATE", #"{"id":"10","roles":[],"channels":[{"id":"20","type":0}]}"#)
        event("READY", #"{"user":{"id":"1","username":"me"},"guilds":[{"id":"10","owner_id":"1","channels":[{"id":"20","type":0,"name":"general"}]}]}"#)
        await wait("loading") { messages.count == 50 }
        store.load(ChannelID(20), older: true)
        await wait("older ones") { messages.count == 51 }
        #expect(server.requests.last?.url.hasSuffix("limit=50&before=101") == true && texts.first == "oldest" && !store.workspace.history(ChannelID(20)).hasOlder)
    }
    @Test(arguments: [1280, 390] as [Float]) func `the demo on screen`(width: Float) async {
        var ui = UI(fonts: { _ in arial }) { [store] in $0.show { DiscoRootView(store: store) } }, time = 0.0
        func labels() -> [String] {
            for _ in 0..<20 { time += 0.05; _ = ui.update(width: width, height: 820, scale: 2, time: time) }
            return ui.outline().elements.map(\.label)
        }
        #expect(labels().contains { $0.contains("bindings") })
        store.open(store.workspace.find("general").first!.id)
        var all = labels()
        #expect(all.contains { $0.contains("Rain until six") } && all.contains { $0.contains("let sheets") } && !all.contains { $0.contains("it curls across") })
        store.write("Hello from the test"); store.send()
        all = labels()
        #expect(all.contains { $0.contains("Hello from the test") })
        store.show(.pins, isOver: width < 600)
        #expect(labels().contains { $0.contains("Nothing is pinned here") })
        store.show(.pins, isOver: width < 600)
        #expect(!labels().contains { $0.contains("Nothing is pinned here") })
        store.profile = UserID(9002)
        #expect(labels().contains { $0.contains("Noor Haddad") })
        store.profile = nil
        store.showsSignIn = true
        #expect(labels().contains { $0.contains("Developer Portal") })
        store.showsSignIn = false; store.showsSettings = true; _ = labels()
        store.showsSettings = false; store.showsSwitcher = true
        #expect(labels().contains { $0.contains("Friday dinner") })
        store.open(store.workspace.find("rules").first!.id)
        #expect(labels().contains { $0.contains("You may read here") })
    }
}
