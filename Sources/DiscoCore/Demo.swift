// A few servers that don't exist, to try the app before signing in. They are written as Discord would send them, so the demo reads what the app reads.

import JSON

public enum DiscoDemo {
    private static let people = [
        (1, "robin", "Robin", 0x5865F2, "online", "Trying DiscoTime"), (2, "noor", "Noor Haddad", 0x23A55A, "online", "Sharpening pencils"),
        (3, "jonas", "Jonas Weber", 0x0A84C6, "idle", ""), (4, "mika", "Mika Sato", 0xEB459E, "dnd", "Deadline on Friday"), (5, "wren", "Wren", 0xB9770E, "offline", ""),
    ]
    private static func user(_ n: Int, bot: Bool = false) -> String {
        if n == 9 { return #"{"id":"9009","username":"weather","global_name":"Weather","bot":true,"discriminator":"0412"}"# }
        let p = people[n - 1]
        return #"{"id":"\#(9000 + n)","username":"\#(p.1)","global_name":"\#(p.2)","accent_color":\#(p.3),"discriminator":"0"}"#
    }
    private static func channel(_ id: Int, _ kind: Int, _ name: String, in parent: Int? = nil, at place: Int, topic: String = "", rules: String = "") -> String {
        #"{"id":"\#(id)","type":\#(kind),"name":"\#(name)","position":\#(place),"parent_id":\#(parent.map { "\"\($0)\"" } ?? "null"),"topic":"\#(topic)","permission_overwrites":[\#(rules)]}"#
    }
    private static let everything = UInt64(1 << 6 | 1 << 10 | 1 << 11 | 1 << 16 | 1 << 38)

    /// What Discord would say at the start, and what happens after that.
    /// - Parameter now: In seconds since the beginning of 1970.
    static func events(at now: Double) -> [GatewayEvent] {
        let studio = #"""
        {"id":"1001","name":"Paper Studio","owner_id":"9001",
         "roles":[{"id":"1001","name":"@everyone","permissions":"\#(everything)"},{"id":"2001","name":"Makers","color":15485081,"position":2,"hoist":true,"permissions":"0"},{"id":"2002","name":"Helpers","color":2336090,"position":1,"hoist":true,"permissions":"0"}],
         "channels":[\#([
            channel(3001, 4, "Studio", at: 0), channel(3002, 5, "news", in: 3001, at: 1, topic: "What is new, and when we are closed"), channel(3003, 0, "general", in: 3001, at: 2, topic: "Everything about paper"),
            channel(3004, 0, "bindings", in: 3001, at: 3), channel(3005, 4, "Rooms", at: 4), channel(3006, 2, "Workbench", in: 3005, at: 5),
         ].joined(separator: ","))],
         "threads":[\#(channel(3007, 11, "Glue that stays soft", in: 3004, at: 0))],
         "members":[{"user_id":"9001","roles":["2001"]},{"user_id":"9002","roles":["2001"]},{"user_id":"9003","roles":["2002"]},{"user_id":"9004","roles":[],"nick":"Mika (away)"},{"user_id":"9005","roles":[]},{"user_id":"9009","roles":[]}],
         "voice_states":[{"user_id":"9002","channel_id":"3006"},{"user_id":"9003","channel_id":"3006","self_mute":true}]}
        """#
        let club = #"""
        {"id":"1002","name":"Night Walks","owner_id":"9004","roles":[{"id":"1002","name":"@everyone","permissions":"\#(everything)"}],
         "channels":[\#(channel(3101, 0, "routes", at: 0, topic: "Where we go next")),\#(channel(3102, 0, "rules", at: 1, topic: "Only Mika writes here", rules: #"{"id":"1002","type":0,"allow":"0","deny":"2048"}"#))],
         "members":[{"user_id":"9004","roles":[]},{"user_id":"9001","roles":[]},{"user_id":"9005","roles":[]}]}
        """#
        let ready = #"""
        {"user":\#(user(1)),"users":[\#((2...5).map { user($0) }.joined(separator: ",")),\#(user(9))],"guilds":[\#(studio),\#(club)],
         "private_channels":[{"id":"3201","type":1,"recipient_ids":["9002"]},{"id":"3202","type":3,"name":"Friday dinner","recipient_ids":["9003","9004"]}]}
        """#
        var r = JSONReader(ready.utf8Span.span)
        var all: [GatewayEvent] = [.ready(GatewayReady(&r))]
        for p in people {
            var a = JSONReader(#"{"type":4,"state":"\#(p.5)"}"#.utf8Span.span)
            all.append(.presence(UserID(UInt64(9000 + p.0)), PresenceStatus(p.4), DiscordActivity(&a)))
        }
        return all + messages(now)
    }

    private static func messages(_ now: Double) -> [GatewayEvent] {
        var all: [GatewayEvent] = []
        func say(_ by: Int, in channel: Int, _ minutes: Double, _ text: String, _ more: (inout JSONWriter) -> Void = { _ in }) {
            var w = JSONWriter()
            w.object {
                $0.field("id", MessageID(at: now - minutes * 60)); $0.field("channel_id", "\(channel)"); $0.field("content", text)
                $0.field("author") { $0.raw(user(by).utf8Span.span) }
                more(&$0)
            }
            var r = JSONReader(w.bytes.span)
            if let m = DiscordMessage(&r) { all.append(.message(m)) }
        }
        func react(_ w: inout JSONWriter, _ list: (String, Int, Bool)...) {
            w.field("reactions") { $0.array { w in for e in list { w.object { $0.field("count", e.1); $0.field("me", e.2); $0.field("emoji") { $0.object { $0.field("name", e.0) } } } } } }
        }
        say(1, in: 3002, 3000, "# Welcome to DiscoTime\nThis is a demo. Nobody here is real, and nothing you write leaves this computer.\n\nTo see your own servers, choose **Sign In** at the bottom left.") { react(&$0, ("👋", 4, false)); $0.field("pinned", true) }
        say(2, in: 3003, 190, "The new paper is here: 120 g, a bit rough, and it takes ink *very* well. <@9001> I have put ten sheets on your table.") {
            react(&$0, ("🎉", 3, true), ("📄", 1, false))
            $0.field("mentions") { $0.array { $0.object { $0.field("id", "9001"); $0.field("username", "robin") } } }
        }
        say(2, in: 3003, 189, "It folds best along the grain. If you don't know which way that is: ||wet a corner, it curls across the grain||")
        let question = "How many sheets go into a book of 96 pages if I fold each twice?"
        say(3, in: 3003, 95, question)
        say(1, in: 3003, 92, "Twelve. Each has eight pages then:\n```swift\nlet pages = 96, folds = 2\nlet sheets = pages / (2 << folds)\n```") {
            $0.field("referenced_message") { $0.object {
                $0.field("id", MessageID(at: now - 95 * 60)); $0.field("content", question); $0.field("author") { $0.raw(user(3).utf8Span.span) }
            } }
        }
        say(9, in: 3003, 60, "") {
            $0.field("embeds") { $0.array { $0.object {
                $0.field("title", "Rain until six"); $0.field("description", "Take care of what dries outside."); $0.field("color", 0x0A84C6)
                $0.field("fields") { $0.array { $0.object { $0.field("name", "Humidity"); $0.field("value", "81 %") }; $0.object { $0.field("name", "Wind"); $0.field("value", "Light") } } }
                $0.field("footer") { $0.object { $0.field("text", "Invented for this demo") } }
            } } }
        }
        say(4, in: 3003, 12, "> Rain until six\nThen I'll come to <#3004> with my notes instead. See you <t:\(Int(now) + 7200):R>!")
        say(3, in: 3004, 240, "Has anybody tried wheat paste for the spine?") { $0.field("thread") { $0.object { $0.field("id", "3007"); $0.field("name", "Glue that stays soft") } } }
        say(2, in: 3007, 200, "Yes. Two thin layers, and a night under a heavy book.")
        say(5, in: 3101, 700, "Saturday: along the canal to the old mill, about 7 km. Bring a light.") { react(&$0, ("🌙", 2, false)) }
        say(4, in: 3102, 9000, "1. Stay together.\n2. No dogs without a light.\n3. Whoever is last buys tea.")
        say(2, in: 3201, 30, "Are you coming to the workshop tomorrow?")
        say(4, in: 3202, 400, "I can bring bread.")
        return all
    }
}
