import Foundation
@testable import DiscoCore
import JSON
import LocaleKit
import Loom
import Synchronization
import Testing

func read<T>(_ json: String, _ body: (inout JSONReader) -> T?) -> T? { var r = JSONReader(json.utf8Span.span); return body(&r) }
func message(_ json: String) -> DiscordMessage? { read(json) { DiscordMessage(&$0) } }

@Suite struct Reading {
    @Test func `a message with everything`() throws {
        let m = try #require(message(#"""
        {"id":"175928847299117063","channel_id":"41771983423143937","guild_id":"41771983423143936","type":19,"content":"Hi \u00e9","pinned":true,"edited_timestamp":null,
         "author":{"id":"80351110224678912","username":"nelly","global_name":null,"discriminator":"1337","avatar":"8342729096ea3675442027381ff50dfe","accent_color":16711680},
         "mentions":[{"id":"5","username":"a"}],"mention_roles":["7"],"mention_everyone":false,
         "attachments":[{"id":"1","filename":"a.PNG","url":"https://cdn/a","size":2621440,"width":800,"height":400},{"filename":"no id"}],
         "embeds":[{"title":"T","color":123,"fields":[{"name":"n","value":"v","inline":true}],"image":{"url":"https://elsewhere/","proxy_url":"https://proxy/"}},{}],
         "reactions":[{"count":2,"me":true,"emoji":{"id":null,"name":"🔥"}},{"count":1,"me":false,"emoji":{"id":"41771983429993937","name":"LUL"}}],
         "referenced_message":{"id":"3","author":{"id":"4","username":"b"},"content":"before"},"something_new":{"a":[1,2,{"b":null}]}}
        """#))
        #expect(m.id.seconds == 1462015105.796)
        #expect(m.content == "Hi é" && m.isPinned && !m.isEdited && !m.isNotice)
        #expect(m.author.displayName == "nelly" && m.author.handle == "nelly#1337" && m.author.colorHex == 0xFF0000)
        #expect(m.author.avatarURL == "https://cdn.discordapp.com/avatars/80351110224678912/8342729096ea3675442027381ff50dfe.png?size=128")
        #expect(m.attachments.count == 1 && m.attachments[0].isImage && m.attachments[0].aspectRatio == 2 && m.attachments[0].formattedSize == "2.5 MB")
        // The server of whoever has made the embed isn't asked.
        #expect(m.embeds.count == 1 && m.embeds[0].imageURL == "https://proxy/" && m.embeds[0].fields == [.init(name: "n", value: "v")])
        #expect(m.reactions.map { $0.emoji.text } == ["🔥", ":LUL:"] && m.reactions[0].isMine)
        #expect(m.replyTo?.author == "b" && m.replyTo?.text == "before")
        #expect(m.mentionedUsers == [UserID(5)] && m.mentionedRoles == [RoleID(7)])
    }
    @Test func `numbers that don't fit, and nothing where something is expected`() throws {
        let u = try #require(read(#"{"id":"1","username":"a","accent_color":99999999999,"avatar":null,"bot":null}"#) { DiscordUser(&$0) })
        #expect(u.avatarURL.isEmpty && !u.isBot)
        #expect(read(#"{"id":"1","color":-5,"name":"r","permissions":"18446744073709551615"}"#) { DiscordRole(&$0) }?.permissions == .all)
        #expect(read(#"{"name":"f","color":null,"guild_ids":["1"]}"#) { DiscordGuildFolder(&$0) }?.color == 0x5865F2)
        #expect(message(#"{"content":"no number"}"#) == nil)
        #expect(message(#"{"id":"1","author":[],"embeds":{},"reactions":null}"#) != nil)
    }
    @Test func `an address can't be changed by a name in it`() {
        #expect(read(#"{"id":"1","avatar":"../../x?y"}"#) { DiscordUser(&$0) }?.avatarURL == "")
    }
    @Test func `long names of other scripts are whole`() {
        let name = String(repeating: "あ", count: 32)
        #expect(read(#"{"id":"1","global_name":"\#(name)"}"#) { DiscordUser(&$0) }?.displayName == name)
    }
    @Test func `a channel of a kind that nobody knows is left out`() {
        var users: [DiscordUser] = []
        #expect(read(#"{"id":"1","type":99}"#) { DiscordChannel(&$0, users: &users) } == nil)
    }
    @Test func `only what has changed is changed`() throws {
        var m = try #require(message(#"{"id":"9","content":"stays","author":{"id":"1","username":"a"},"reactions":[{"count":1,"me":false,"emoji":{"name":"x"}}]}"#))
        // Discord sends this when it has found out what is behind an address.
        let json = #"{"id":"9","channel_id":"2","embeds":[{"title":"Page"}]}"#, new = MessageChange(json.utf8Span.span), change = try #require(new)
        change.apply(to: &m)
        #expect(m.content == "stays" && m.author.username == "a" && m.reactions.count == 1 && m.embeds.count == 1)
    }
    @Test func `what comes from the net can be broken anywhere`() {
        let json = Array(#"{"id":"1","content":"a\u00e9😀","author":{"id":"2","username":"b"},"attachments":[{"id":"1","url":"u"}],"embeds":[{"fields":[{"name":"n"}]}]}"#.utf8)
        for i in json.indices {
            var a = JSONReader(json.span.extracting(..<i))
            _ = DiscordMessage(&a)
            for b in [0, 0x22, 0x7B, 0x5D, 0xFF] as [UInt8] {
                var all = json
                all[i] = b
                var r = JSONReader(all.span)
                _ = DiscordMessage(&r)
            }
        }
    }
}

@Suite struct Markdown {
    let markdown = { var m = DiscordMarkdown(); m.user = { $0 == UserID(1) ? "Robin" : nil }; m.channel = { $0 == ChannelID(2) ? "general" : nil }; m.now = 1000; return m }()
    func spans(_ s: String) -> [String] {
        let t = markdown.inline(s), bytes = Array(t.string.utf8)
        return t.spans.indices.map { i in
            let s = t.spans[i], end = i + 1 < t.spans.count ? t.spans[i + 1].start : bytes.count
            return String(decoding: bytes[s.start..<end], as: UTF8.self) + "|\(s.traits.rawValue)" + (s.link.map { "|" + $0 } ?? "")
        }
    }
    @Test func `marks`() {
        #expect(spans("a **b *c* d** e") == ["a |0", "b |1", "c|3", " d|1", " e|0"])
        #expect(spans("__u__ ~~s~~ `x*y*`") == ["u|4", " |0", "s|8", " |0", "x*y*|16"])
        #expect(spans("***both***") == ["both|3"])
        #expect(spans("snake_case_name 2 * 3 * 4 \\*no\\* **open") == ["snake_case_name 2 * 3 * 4 *no* **open|0"])
    }
    @Test func `links, people and places`() {
        #expect(spans("<@1> in <#2>") == ["@Robin|1|user:1", " in |0", "#general|1|channel:2"])
        #expect(spans("(see https://a.b/c_d_e).") == ["(see |0", "https://a.b/c_d_e|0|https://a.b/c_d_e", ").|0"])
        #expect(spans("[text](https://a.b)") == ["text|0|https://a.b"])
        #expect(markdown.inline("<:LUL:123> <a:b:4> <@&5>").string == ":LUL: :b: @role")
        #expect(markdown.inline("<t:1000000000:t>").string != "<t:1000000000:t>")
    }
    @Test func `nobody is led to where they don't want to go`() {
        #expect(!spans("[https://bank.com](https://evil.com)").contains { $0.hasPrefix("https://bank.com") && $0.hasSuffix("evil.com") })
        #expect(spans("[a](user:1)") == ["[a](user:1)|0"] && spans("[a](javascript:x)") == ["[a](javascript:x)|0"])
    }
    @Test func `hidden parts open one by one`() {
        var m = markdown
        #expect(!m.inline("||first|| ||second||").string.contains("first"))
        m.opened = [1]
        let s = m.inline("||first|| ||second||").string
        #expect(!s.contains("first") && s.contains("second"))
    }
    @Test func `blocks`() {
        let b = markdown.blocks("# Big\ntext\n```swift\nlet a = 1\n\nb\n```\n> q1\n> q2\n- one\n- two\n>>> all\nthe rest")
        #expect(b == [.heading(level: 1, "Big"), .text("text"), .code(language: "swift", "let a = 1\n\nb"), .quote("q1\nq2"), .text("• one\n• two"), .quote("all\nthe rest")])
        #expect(markdown.blocks("```open\nnever closed") == [.text("```open\nnever closed")])
        #expect(markdown.blocks("").isEmpty)
    }
    @Test(.timeLimit(.minutes(1))) func `the worst texts don't take long`() {
        for s in ["[", "*", "**", "||", "<", "`", "_a", "> ", "~~", "[a](", "***a", "||a||", "\\"] { _ = markdown.blocks(String(repeating: s, count: 4000 / s.count)) }
    }
}

@Suite struct Permissions {
    let guild = read(#"{"id":"1","owner_id":"9","roles":[{"id":"1","permissions":"1024"},{"id":"2","permissions":"2048"},{"id":"3","permissions":"8"}]}"#) { GuildContents(&$0) }!.guild
    func may(_ user: UInt64, _ roles: [UInt64], _ rules: String) -> PermissionSet {
        var users: [DiscordUser] = []
        let c = read(#"{"id":"5","type":0,"permission_overwrites":[\#(rules)]}"#) { DiscordChannel(&$0, users: &users) }!
        return guild.permissions(of: UserID(user), roles: roles.map { RoleID($0) }, in: c)
    }
    @Test func `roles, then the channel, then the person`() {
        #expect(may(7, [], "") == .viewChannel)
        #expect(may(7, [2], "") == [.viewChannel, .sendMessages])
        #expect(may(7, [2], #"{"id":"1","type":0,"deny":"2048","allow":"0"}"#) == .viewChannel)
        #expect(may(7, [2], #"{"id":"1","type":0,"deny":"2048"},{"id":"2","type":0,"allow":"2048"}"#) == [.viewChannel, .sendMessages])
        #expect(may(7, [2], #"{"id":"7","type":1,"deny":"2048"}"#) == .viewChannel)
        #expect(may(7, [2], #"{"id":"1","type":0,"deny":"1024"}"#) == [])
        // Neither whom it belongs to nor who may do everything can be kept out.
        #expect(may(9, [], #"{"id":"1","type":0,"deny":"1024"}"#) == .all && may(7, [3], #"{"id":"1","type":0,"deny":"1024"}"#) == .all)
    }
}

@Suite struct Gateway {
    /// Says something to a connection, and returns what it answers.
    func hear(_ t: inout GatewayTalk, _ json: String, at now: Double = 0) -> (GatewayTalk.Step, [String], [GatewayEvent]) {
        var events: [GatewayEvent] = [], say: [String] = []
        let step = t.hear(json.utf8Span.span, now: now, dice: 0.5, events: &events, say: &say)
        return (step, say, events)
    }
    let hello = #"{"op":10,"d":{"heartbeat_interval":10000}}"#, ready = #"{"d":{"session_id":"abc","resume_gateway_url":"wss://other","user":{"id":"1","username":"me"},"guilds":[]},"t":"READY","s":1,"op":0}"#

    @Test func `begins, keeps the beat, and goes on where it was`() {
        var t = GatewayTalk(DiscordSession(token: "secret", authKind: .bot))
        t.begin()
        #expect(t.url.hasPrefix("wss://gateway.discord.gg/?v=10"))
        let (_, first, _) = hear(&t, hello)
        #expect(first.count == 1 && first[0].hasPrefix(#"{"op":2,"d":{"token":"secret","intents":65153"#))
        let (_, _, events) = hear(&t, ready)
        guard case .ready(let r) = events[0], case .connection(.online(nil)) = events[1] else { Issue.record("not ready"); return }
        #expect(r.me?.username == "me" && t.isOnline)

        var say: [String] = []
        #expect(t.tick(4.9, say: &say) == .go && say.isEmpty)
        #expect(t.tick(5, say: &say) == .go && say == [#"{"op":1,"d":1}"#])
        guard case .connection(.online(let ms)) = hear(&t, #"{"op":11}"#, at: 5.04).2.first else { Issue.record("no answer"); return }
        #expect(ms == 40)
        // The next one isn't answered.
        say = []
        #expect(t.tick(15, say: &say) == .go && t.tick(25, say: &say) == .reconnect(after: 0))

        t.begin()
        #expect(t.url.hasPrefix("wss://other/?v=10"))
        #expect(hear(&t, hello).1 == [#"{"op":6,"d":{"token":"secret","session_id":"abc","seq":1}}"#])
    }
    @Test func `waits longer each time until it is let in`() {
        var t = GatewayTalk(DiscordSession(token: "x")), last = -1.0
        for _ in 0..<5 {
            t.begin()
            _ = hear(&t, hello)
            guard case .reconnect(let s) = t.closed(4000, dice: 1) else { Issue.record("gave up"); return }
            #expect(s > last)
            last = s
        }
        #expect(last == 32)
        _ = hear(&t, ready)
        #expect(t.lost(dice: 1) == .reconnect(after: 0))
    }
    @Test func `gives up only when nothing else helps`() {
        for code in [4004, 4010, 4011, 4012, 4013, 4014] as [UInt16] {
            var t = GatewayTalk(DiscordSession(token: "x"))
            guard case .stop(let why) = t.closed(code, dice: 0) else { Issue.record("\(code) goes on"); continue }
            #expect(!why.isEmpty)
        }
        for code in [1000, 1001, 1006, 4000, 4007, 4008, 4009] as [UInt16] {
            var t = GatewayTalk(DiscordSession(token: "x"))
            if case .stop = t.closed(code, dice: 0) { Issue.record("\(code) gives up") }
        }
    }
    @Test func `a session that is over isn't gone on with`() {
        var t = GatewayTalk(DiscordSession(token: "x"))
        _ = hear(&t, hello); _ = hear(&t, ready)
        guard case .reconnect = hear(&t, #"{"op":9,"d":true}"#).0 else { Issue.record("stays"); return }
        #expect(t.url.hasPrefix("wss://other"))
        _ = hear(&t, #"{"op":9,"d":false}"#)
        #expect(t.url.hasPrefix(GatewayTalk.start))
    }
    @Test func `what happens`() {
        var t = GatewayTalk(DiscordSession(token: "x"))
        func event(_ name: String, _ d: String) -> GatewayEvent? { hear(&t, #"{"op":0,"s":5,"t":"\#(name)","d":\#(d)}"#).2.first }
        guard case .messagesDeleted(let ids, ChannelID(7))? = event("MESSAGE_DELETE_BULK", #"{"ids":["1","2"],"channel_id":"7"}"#) else { Issue.record(); return }
        #expect(ids.count == 2)
        guard case .reaction(let e, false, UserID(3), MessageID(4), ChannelID(7))? = event("MESSAGE_REACTION_REMOVE", #"{"user_id":"3","message_id":"4","channel_id":"7","emoji":{"name":"x"}}"#) else { Issue.record(); return }
        #expect(e.name == "x")
        #expect(event("GUILD_DELETE", #"{"id":"1","unavailable":true}"#) == nil && event("GUILD_DELETE", #"{"id":"1"}"#) != nil && event("SOMETHING_NEW", "{}") == nil)
    }
}

@Suite struct Workspace {
    @Test func `the demo`() throws {
        let w = DiscordWorkspace.demo(at: 1_800_000_000)
        #expect(w.guilds.map { $0.name } == ["Paper Studio", "Night Walks"] && w.me?.displayName == "Robin")
        #expect(w.sections(of: w.guilds[0].id).map { $0.channels.map { $0.name } } == [["news", "general", "bindings"], ["Workbench"]])
        #expect(w.conversations.map { w.title(of: $0) } == ["Noor Haddad", "Friday dinner"])
        let general = try #require(w.find("gen").first), rules = try #require(w.find("rules").first)
        #expect(w.permissions(in: general) == .all && !w.permissions(in: rules).contains(.sendMessages))
        #expect(w.groups(in: general).map { $0.title } == ["Makers", "Helpers", "Online", "Offline"])
        #expect(w.voices(in: w.sections(of: w.guilds[0].id)[1].channels[0]).count == 2)
        #expect(w.history(general.id).messages.count == 6 && w.news(in: general.id).calls == 1)
    }
    @Test func `messages come in any order, and twice`() {
        var h = DiscordHistory()
        for id in [5, 2, 9, 5, 7] { h.put(message(#"{"id":"\#(id)","content":"\#(id)"}"#)!) }
        #expect(h.messages.map { $0.id.rawValue } == [2, 5, 7, 9])
        h.remove([MessageID(5), MessageID(100)])
        #expect(h.index(of: MessageID(7)) == 1 && h.index(of: MessageID(5)) == nil)
    }
    @Test func `somebody writes to a bot that has never heard of them`() {
        var w = DiscordWorkspace()
        w.hear(.message(message(#"{"id":"5","channel_id":"8","content":"hello?","author":{"id":"2","username":"stranger"}}"#)!), now: 0)
        #expect(w.conversations.map { w.title(of: $0) } == ["stranger"] && w.news(in: nil) == (true, 1))
    }
    @Test func `reactions count each of us once`() {
        var m = message(#"{"id":"5","reactions":[{"count":1,"me":false,"emoji":{"name":"a"}}]}"#)!
        let a = DiscordEmoji("a")
        // Once at once, and once more when Discord says so.
        m.react(a, isOn: true, isMine: true); m.react(a, isOn: true, isMine: true)
        #expect(m.reactions[0].count == 2)
        m.react(a, isOn: false, isMine: true); m.react(a, isOn: false, isMine: true); m.react(a, isOn: false, isMine: false)
        #expect(m.reactions.isEmpty)
    }
}

/// Says hello to the real Discord with a token that nobody has. `DISCO_LIVE=1 swift test --filter Live`
@Suite(.enabled(if: ProcessInfo.processInfo.environment["DISCO_LIVE"] != nil)) struct Live {
    @Test(.timeLimit(.minutes(1))) func `a wrong token is refused, and it doesn't try again`() async {
        let heard = Mutex<[GatewayState]>([])
        await DiscordGateway().run(DiscordSession(token: "nobody", authKind: .bot)) { events in
            for case .connection(let s) in events { heard.withLock { $0.append(s) } }
        }
        let all = heard.withLock { $0 }
        #expect(all.count == 2 && all.first == .connecting)
        if case .refused = all.last {} else { Issue.record("\(all)") }
    }
    @Test func `asking`() async {
        await #expect(throws: DiscoError.refused(status: 401, reason: "401: Unauthorized")) { try await DiscordClient(DiscordSession(token: "nobody"), limits: DiscordLimits()).me() }
    }
}
