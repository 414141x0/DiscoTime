// Everything the app knows of Discord. It hears what happens, and answers what the interface asks.

/// The messages of a channel, as far as they are here.
public struct DiscordHistory: Sendable {
    /// The oldest comes first.
    public private(set) var messages: [DiscordMessage] = []
    /// Whether the newest are here, and new ones are added as they come.
    public package(set) var isCurrent = false
    public package(set) var hasOlder = true, isLoading = false
    /// Why there are none, for people.
    public package(set) var problem = ""

    func index(of id: MessageID) -> Int? {
        let i = place(of: id)
        return i < messages.count && messages[i].id == id ? i : nil
    }
    /// Where it is, or would be.
    private func place(of id: MessageID) -> Int {
        var low = 0, high = messages.count
        while low < high { let mid = (low + high) / 2; if messages[mid].id < id { low = mid + 1 } else { high = mid } }
        return low
    }
    mutating func put(_ m: DiscordMessage) {
        // It was on its way until now, under a number of our own.
        if !m.nonce.isEmpty { messages.removeAll { $0.sending != .done && $0.nonce == m.nonce } }
        let i = place(of: m.id)
        if i < messages.count, messages[i].id == m.id { messages[i] = m } else { messages.insert(m, at: i) }
    }
    mutating func change(_ id: MessageID, _ body: (inout DiscordMessage) -> Void) { if let i = index(of: id) { body(&messages[i]) } }
    mutating func remove(_ ids: [MessageID]) { let all = Set(ids); messages.removeAll { all.contains($0.id) } }
    /// Takes the newest messages. What was here before may be long ago, and nobody knows what was between.
    mutating func begin(with page: [DiscordMessage]) {
        // Some have come while the page was on its way.
        let last = page.last?.id ?? MessageID(0), mine = messages.filter { $0.sending != .done || $0.id > last }
        messages = page
        for m in mine where m.nonce.isEmpty || !page.contains(where: { $0.nonce == m.nonce }) { put(m) }
        isCurrent = true; hasOlder = page.count >= 50
    }
    mutating func add(older page: [DiscordMessage]) {
        let first = messages.first?.id
        messages = page.filter { m in first.map { m.id < $0 } ?? true } + messages
        hasOlder = page.count >= 50
    }
    /// Lets go of what somebody would have to scroll to.
    mutating func shorten() { if messages.count > 100 { messages.removeFirst(messages.count - 100); hasOlder = true } }
}

public struct DiscordWorkspace: Sendable {
    public private(set) var myID: UserID?
    /// In the order in which somebody has put them.
    public private(set) var guilds: [DiscordGuild] = [], folders: [DiscordGuildFolder] = []
    private var channels: [ChannelID: DiscordChannel] = [:], users: [UserID: DiscordUser] = [:]
    private var members: [GuildID: [UserID: DiscordGuildMember]] = [:], voices: [GuildID: [UserID: DiscordVoiceState]] = [:]
    private var histories: [ChannelID: DiscordHistory] = [:], typing: [ChannelID: [UserID: Double]] = [:]
    /// How often each channel with something new calls for somebody.
    private var unread: [ChannelID: Int] = [:]
    /// What somebody looks at. Nothing there is unread.
    public private(set) var openChannel: ChannelID?

    public init() {}

    /// The invented servers.
    public static func demo(at now: Double) -> Self {
        var w = Self()
        for e in DiscoDemo.events(at: now) {
            w.hear(e, now: now)
            // Nothing has to be loaded.
            if case .ready = e { for id in w.channels.keys { w.histories[id] = DiscordHistory(); w.histories[id]!.isCurrent = true; w.histories[id]!.hasOlder = false } }
        }
        return w
    }

    // MARK: What happens

    /// - Parameter now: In seconds since the beginning of 1970.
    public mutating func hear(_ event: GatewayEvent, now: Double) {
        switch event {
        case .connection: break
        case .ready(let r):
            // Everything is said anew. Only what was written stays, until it is loaded again.
            let old = histories, open = openChannel
            self = Self()
            openChannel = open
            histories = old
            for id in old.keys { histories[id]!.isCurrent = false; histories[id]!.isLoading = false }
            myID = r.me?.id; folders = r.folders
            learn(r.users + (r.me.map { [$0] } ?? []))
            for g in r.guilds { add(g) }
            for c in r.privateChannels { channels[c.id] = c }
        case .guild(let g): add(g)
        case .guildGone(let id):
            guilds.removeAll { $0.id == id }
            for c in channels.values where c.guildID == id { remove(c.id) }
            members[id] = nil; voices[id] = nil
        case .channel(let c, let people):
            learn(people)
            var c = c
            c.lastMessageID = c.lastMessageID ?? channels[c.id]?.lastMessageID
            channels[c.id] = c
        case .channelGone(let id): remove(id)
        case .message(let m): add(m)
        case .messageChanged(let change): histories[change.channelID]?.change(change.id) { change.apply(to: &$0) }
        case .messagesDeleted(let ids, let channel): histories[channel]?.remove(ids)
        case .typing(let user, let channel, _): if user != myID { typing[channel, default: [:]][user] = now }
        case .presence(let user, let status, let activity): users[user]?.presence = status; users[user]?.activity = activity
        case .reaction(let emoji, let isOn, let user, let message, let channel): react(emoji, isOn: isOn, isMine: user == myID, to: message, in: channel)
        case .voice(let state): if let g = state.guildID { voices[g, default: [:]][state.userID] = state.channelID == nil ? nil : state }
        }
    }
    private mutating func learn(_ people: [DiscordUser]) {
        for var u in people {
            // Whether somebody is there is said elsewhere.
            if let old = users[u.id] { u.presence = old.presence; u.activity = old.activity }
            users[u.id] = u
        }
    }
    private mutating func add(_ g: GuildContents) {
        if g.isUnavailable { return }
        let id = g.guild.id
        if let i = guilds.firstIndex(where: { $0.id == id }) { guilds[i] = g.guild } else { guilds.append(g.guild) }
        learn(g.users)
        for c in g.channels { channels[c.id] = c }
        for m in g.members { members[id, default: [:]][m.id] = m }
        voices[id] = Dictionary(g.voiceStates.map { ($0.userID, $0) }, uniquingKeysWith: { $1 })
    }
    private mutating func remove(_ id: ChannelID) {
        channels[id] = nil; histories[id] = nil; unread[id] = nil; typing[id] = nil
        if openChannel == id { openChannel = nil }
    }
    private mutating func add(_ m: DiscordMessage) {
        let c = m.channelID
        learn([m.author])
        if channels[c] == nil { if m.guildID == nil, m.author.id != myID { channels[c] = DiscordChannel(c, with: m.author.id) } else { return } }
        channels[c]!.lastMessageID = m.id
        typing[c]?[m.author.id] = nil
        if let h = histories[c], h.isCurrent || h.isLoading { histories[c]!.put(m) }
        if m.author.id == myID || c == openChannel { return }
        let roles = channels[c]!.guildID.flatMap { g in myID.flatMap { members[g]?[$0]?.roleIDs } } ?? []
        let calls = channels[c]!.kind.isDirect || m.mentionsEverybody || m.mentionedUsers.contains { $0 == myID } || m.mentionedRoles.contains { roles.contains($0) }
        unread[c, default: 0] += calls ? 1 : 0
    }

    // MARK: What somebody does

    package mutating func open(_ id: ChannelID?) {
        if let old = openChannel, old != id { histories[old]?.shorten() }
        openChannel = id
        if let id { unread[id] = nil }
    }
    package mutating func change(_ id: ChannelID, _ body: (inout DiscordHistory) -> Void) { body(&histories[id, default: DiscordHistory()]) }
    package mutating func begin(_ id: ChannelID, with page: [DiscordMessage]) { learn(page.map { $0.author }); change(id) { $0.begin(with: page) } }
    package mutating func add(older page: [DiscordMessage], to id: ChannelID) { learn(page.map { $0.author }); change(id) { $0.add(older: page) } }
    package mutating func put(_ m: DiscordMessage) { change(m.channelID) { $0.put(m) } }
    package mutating func change(_ m: MessageID, in id: ChannelID, _ body: (inout DiscordMessage) -> Void) { change(id) { $0.change(m, body) } }
    package mutating func remove(_ m: MessageID, in id: ChannelID) { change(id) { $0.remove([m]) } }
    package mutating func react(_ emoji: DiscordEmoji, isOn: Bool, isMine: Bool, to m: MessageID, in id: ChannelID) { histories[id]?.change(m) { $0.react(emoji, isOn: isOn, isMine: isMine) } }
    package mutating func set(_ status: PresenceStatus) { if let myID { users[myID]?.presence = status } }
    /// Forgets who has said long ago that they write something.
    package mutating func forgetTyping(before t: Double) { for (c, all) in typing { typing[c] = all.filter { $0.value >= t } } }

    // MARK: What there is

    public var me: DiscordUser? { myID.flatMap { users[$0] } }
    public func user(_ id: UserID) -> DiscordUser { users[id] ?? DiscordUser(unknown: id) }
    public func knows(_ id: UserID) -> Bool { users[id] != nil }
    public func guild(_ id: GuildID?) -> DiscordGuild? { guilds.first { $0.id == id } }
    public func channel(_ id: ChannelID?) -> DiscordChannel? { id.flatMap { channels[$0] } }
    public func history(_ id: ChannelID) -> DiscordHistory { histories[id] ?? DiscordHistory() }

    /// What somebody is called in a server.
    public func name(of id: UserID, in guild: GuildID?) -> String {
        let nickname = guild.flatMap { members[$0]?[id]?.nickname } ?? ""
        return nickname.isEmpty ? user(id).displayName : nickname
    }
    public func roles(of id: UserID, in guild: GuildID?) -> [DiscordRole] {
        guard let g = self.guild(guild), let mine = members[g.id]?[id]?.roleIDs else { return [] }
        return g.roles.filter { mine.contains($0.id) }.sorted { $0.position > $1.position }
    }
    /// The colour of somebody's highest role that has one.
    public func color(of id: UserID, in guild: GuildID?) -> UInt32? { roles(of: id, in: guild).first { $0.color != 0 }?.color }

    /// What a channel is called, or who is in a conversation.
    public func title(of c: DiscordChannel) -> String { c.name.isEmpty && c.kind.isDirect ? c.recipientIDs.map { user($0).displayName }.joined(separator: ", ") : c.name }

    /// What I may do.
    public func permissions(in c: DiscordChannel) -> PermissionSet {
        if c.kind.isDirect { return [.viewChannel, .sendMessages, .addReactions, .readMessageHistory, .pinMessages] }
        guard let myID, let g = guild(c.guildID) else { return [] }
        // A thread has no differences of its own.
        let place = c.kind.isThread ? channel(c.parentID) ?? c : c
        var p = g.permissions(of: myID, roles: members[g.id]?[myID]?.roleIDs ?? [], in: place)
        if c.kind.isThread { if p.contains(.sendMessagesInThreads) { p.insert(.sendMessages) } else { p.remove(.sendMessages) } }
        return p
    }

    public struct Section: Identifiable {
        public let category: DiscordChannel?, channels: [DiscordChannel]
        public var id: ChannelID? { category?.id }
    }
    /// The channels that I can see, as they are in Discord: those without a category come first, and voices are below texts.
    public func sections(of guild: GuildID) -> [Section] {
        let all = channels.values.filter { $0.guildID == guild }, seen = all.filter { $0.kind != .category && !$0.kind.isThread && permissions(in: $0).contains(.viewChannel) }
        func before(_ a: DiscordChannel, _ b: DiscordChannel) -> Bool { (a.kind.isVoice ? 1 : 0, a.position, a.id.rawValue) < (b.kind.isVoice ? 1 : 0, b.position, b.id.rawValue) }
        let categories = all.filter { $0.kind == .category }.sorted(by: before), known = Set(categories.map { $0.id })
        var result = [Section(category: nil, channels: seen.filter { c in c.parentID.map { !known.contains($0) } ?? true }.sorted(by: before))]
        result += categories.map { c in Section(category: c, channels: seen.filter { $0.parentID == c.id }.sorted(by: before)) }
        return result.filter { !$0.channels.isEmpty }
    }
    public func threads(of c: ChannelID) -> [DiscordChannel] { channels.values.filter { $0.kind.isThread && $0.parentID == c }.sorted { $0.id > $1.id } }
    /// The newest comes first.
    public var conversations: [DiscordChannel] { channels.values.filter { $0.kind.isDirect }.sorted { ($0.lastMessageID?.rawValue ?? 0, $0.id.rawValue) > ($1.lastMessageID?.rawValue ?? 0, $1.id.rawValue) } }
    /// Where somebody could begin in a server.
    public func firstChannel(of guild: GuildID) -> DiscordChannel? { sections(of: guild).lazy.flatMap { $0.channels }.first { $0.kind.hasMessages } }

    /// Who is in a voice channel.
    public func voices(in c: DiscordChannel) -> [DiscordVoiceState] {
        c.guildID.flatMap { voices[$0]?.values.filter { $0.channelID == c.id }.sorted { $0.userID < $1.userID } } ?? []
    }
    public struct Group: Identifiable {
        public let title: String, users: [UserID]
        public var id: String { title }
    }
    /// Who is there: by the highest role that is shown apart, then who else is online, then who isn't.
    public func groups(in c: DiscordChannel) -> [Group] {
        let guild = c.guildID, all = guild.map { members[$0].map { Array($0.keys) } ?? [] } ?? c.recipientIDs + (myID.map { [$0] } ?? [])
        func sorted(_ ids: [UserID]) -> [UserID] { ids.map { ($0, name(of: $0, in: guild).lowercased()) }.sorted { ($0.1, $0.0.rawValue) < ($1.1, $1.0.rawValue) }.map { $0.0 } }
        var here = all.filter { ![.offline, .invisible].contains(user($0).presence) }, groups: [Group] = []
        let away = Set(all).subtracting(here)
        for role in (self.guild(guild)?.roles ?? []).filter({ $0.isHoisted }).sorted(by: { $0.position > $1.position }) {
            let some = here.filter { members[guild!]?[$0]?.roleIDs.contains(role.id) == true }
            if some.isEmpty { continue }
            groups.append(Group(title: role.name, users: sorted(some)))
            here.removeAll { some.contains($0) }
        }
        if !here.isEmpty { groups.append(Group(title: "Online", users: sorted(here))) }
        if !away.isEmpty { groups.append(Group(title: "Offline", users: sorted(Array(away)))) }
        return groups
    }

    /// Who writes something now.
    public func typing(in c: DiscordChannel, now: Double) -> [String] {
        (typing[c.id] ?? [:]).filter { $0.value > now - 10 }.keys.sorted().map { name(of: $0, in: c.guildID) }
    }

    /// Whether there is something new, and how often it calls for me.
    public func news(in c: ChannelID) -> (isUnread: Bool, calls: Int) { unread[c].map { (true, $0) } ?? (false, 0) }
    /// The same for a server, or for all conversations.
    public func news(in guild: GuildID?) -> (isUnread: Bool, calls: Int) {
        unread.reduce((false, 0)) { sum, u in
            guard let c = channels[u.key], c.guildID == guild, guild == nil || permissions(in: c).contains(.viewChannel) else { return sum }
            return (true, sum.1 + u.value)
        }
    }

    /// Channels and conversations by a part of their name. The best come first.
    public func find(_ text: String) -> [DiscordChannel] {
        let words = text.lowercased().split(separator: " ")
        var found: [(DiscordChannel, Int, String)] = []
        for c in channels.values where c.kind.hasMessages && (c.kind.isDirect || permissions(in: c).contains(.viewChannel)) {
            let name = title(of: c).lowercased(), place = (guild(c.guildID)?.name ?? "").lowercased()
            if !words.allSatisfy({ has(name, $0) || has(place, $0) }) { continue }
            let begins = words.first.map { name.hasPrefix($0) } ?? false
            found.append((c, (unread[c.id] == nil ? 0 : -2) + (begins ? -4 : 0) + (words.first.map { has(name, $0) } ?? true ? 0 : 1), name))
        }
        return found.sorted { ($0.1, $0.2, $0.0.id.rawValue) < ($1.1, $1.2, $1.0.id.rawValue) }.map { $0.0 }
    }
}

/// Whether a text has another in it. Embedded Swift has no `contains` for that.
package func has(_ text: String, _ part: some StringProtocol) -> Bool {
    let t = Array(text.utf8), p = Array(part.utf8)
    if p.isEmpty { return true }
    return t.indices.contains { i in i + p.count <= t.count && t[i] == p[0] && t[i..<i + p.count].elementsEqual(p) }
}
