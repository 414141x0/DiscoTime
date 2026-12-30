// What the app knows, and what can be done with it.

public import DiscoCore
import Executors
public import Loom
import LoomFlow
import LoomMedia
import LoomSystem
public import LoomViews
import Parallel
import VectorSymbols
import _Concurrency

/// What is beside the messages.
public enum DiscoDrawer: Hashable, Sendable { case none, members, pins, search }

public enum DiscoTheme: String, CaseIterable, Hashable, Sendable, CustomStringConvertible {
    case blurple = "Blurple", mint = "Mint", ocean = "Ocean", berry = "Berry", amber = "Amber"

    public var description: String { rawValue }
    var hex: UInt32 {
        switch self {
        case .blurple: 0x5865F2
        case .mint: 0x1F8F4E
        case .ocean: 0x0A78B5
        case .berry: 0xC2367F
        case .amber: 0xA8620A
        }
    }
}

/// What the app knows, and what can be done with it.
///
/// What somebody does is seen at once, and is taken back if Discord doesn't want it. Nothing that was written is lost: what couldn't be sent stays
/// where it is, with a button to send it again.
public final class DiscoStore {
    @Shared public private(set) var workspace: DiscordWorkspace
    @Shared public private(set) var session = DiscordSession()
    @Shared public private(set) var connection = GatewayState.offline

    // Where somebody is
    /// Nothing among the conversations.
    @Shared public private(set) var guildID: GuildID?
    @Shared public private(set) var channelID: ChannelID?
    /// Where there is no room for both, whether the messages are seen and not the channels.
    @Shared public var showsMessages = false
    @Shared public private(set) var drawer = DiscoDrawer.members
    /// Whether that is seen over the messages, where there is no room beside them.
    @Shared public var isDrawerOver = false
    @Shared public private(set) var closed: Set<UInt64> = []

    // What is written
    @Shared private var drafts: [ChannelID: String] = [:]
    @Shared public private(set) var replyTo: DiscordMessage?
    @Shared public private(set) var editing: DiscordMessage?

    // What is on screen
    @Shared public var toasts: [Toast] = []
    @Shared public var showsSignIn = false
    @Shared public var showsSettings = false
    @Shared public var showsSwitcher = false
    @Shared public private(set) var isSigningIn = false
    @Shared public private(set) var signInProblem = ""
    @Shared public var profile: UserID?
    /// What is deleted if somebody says so.
    @Shared public var deleting: DiscordMessage?
    @Shared public private(set) var pins: [DiscordMessage] = []
    @Shared public private(set) var pinsProblem = ""
    @Shared public private(set) var isLoadingPins = false
    @Shared public var search = ""
    @Shared private var opened: [MessageID: Set<Int>] = [:]
    @Shared public private(set) var lightbox: [DiscordAttachment] = []
    @Shared public private(set) var lightboxIndex = 0

    // What somebody likes
    @Shared public var theme = DiscoTheme.blurple
    @Shared public var isCompact = false
    @Shared public var playsAnimations = true

    let media: RemoteMedia
    var services: Services?
    private let transport: DiscordClient.Transport, listens: Bool, limits = DiscordLimits(), gateway = DiscordGateway()
    private var listening: Task<Void, Never>?, doing: Task<Void, Never>?, signingIn: Task<Void, Never>?
    private var saidTyping: (ChannelID, Double)?

    /// - Parameters:
    ///   - transport: How Discord is asked. Tests give their own.
    ///   - listens: Whether it connects to Discord to hear what happens. Tests say that themselves.
    public init(transport: @escaping DiscordClient.Transport = DiscordClient.net, listens: Bool = true) {
        self.transport = transport; self.listens = listens
        // While something is loaded, its thread can do nothing else, so some are left for others.
        media = RemoteMedia(atOnce: min(6, max(Parallel.fastCores, 3))) { url, most in await Self.download(url, maxBytes: most, transport) }
        workspace = .demo(at: Clock.now)
        select(workspace.guilds.first?.id)
    }

    public var isDemo: Bool { !session.isSignedIn }
    public var accent: Color { Color(theme.hex) }
    public var channel: DiscordChannel? { workspace.channel(channelID) }
    public var guild: DiscordGuild? { workspace.guild(guildID) }
    func may(_ what: PermissionSet) -> Bool { channel.map { workspace.permissions(in: $0).contains(what) } ?? false }

    // MARK: Asking

    @concurrent private static func ask<Answer: Sendable>(_ client: DiscordClient, _ question: @Sendable (DiscordClient) async throws(DiscoError) -> Answer) async -> Result<Answer, DiscoError> {
        do { return .success(try await question(client)) } catch { return .failure(error) }
    }
    /// - Returns: Nothing if somebody else has signed in meanwhile.
    private func ask<Answer: Sendable>(_ question: @escaping @Sendable (DiscordClient) async throws(DiscoError) -> Answer) async -> Result<Answer, DiscoError>? {
        let asked = session, answer = await Self.ask(DiscordClient(asked, limits: limits, transport: transport), question)
        return asked == session ? answer : nil
    }
    @concurrent private static func download(_ url: String, maxBytes: Int, _ transport: @escaping DiscordClient.Transport) async -> [UInt8]? {
        url.hasPrefix("https://") ? try? DiscordClient(DiscordSession(), limits: DiscordLimits(), transport: transport).download(url, maxBytes: maxBytes) : nil
    }
    /// What is done at Discord is done in the order in which somebody has done it.
    private func then(_ work: @escaping () async -> Void) {
        let before = doing
        doing = Task { await before?.value; await work() }
    }

    // MARK: Who

    public func signIn(_ new: DiscordSession) {
        signingIn?.cancel()
        let new = DiscordSession(token: String(new.token.filter { !$0.isWhitespace }), authKind: new.authKind)
        if !new.isSignedIn { return signInProblem = "Paste a token first." }
        isSigningIn = true; signInProblem = ""
        signingIn = Task {
            let answer = await Self.ask(DiscordClient(new, limits: limits, transport: transport)) { c throws(DiscoError) in try await c.me() }
            if Task.isCancelled { return }
            isSigningIn = false
            switch answer {
            case .success(let me):
                enter(new, DiscordWorkspace())
                showsSignIn = false
                toast("Welcome, \(me.displayName)", .checkCircle)
                if listens { listening = Task { await gateway.run(new) { [self] in await hear($0) } } }
            case .failure(let why): signInProblem = why.message
            }
        }
    }
    public func stopSigningIn() { signingIn?.cancel(); isSigningIn = false; signInProblem = "" }
    /// Back to the demo.
    public func signOut() {
        enter(DiscordSession(), .demo(at: Clock.now))
        select(workspace.guilds.first?.id)
    }
    private func enter(_ new: DiscordSession, _ world: DiscordWorkspace) {
        listening?.cancel(); listening = nil
        media.pause()
        session = new; workspace = world; connection = .offline
        guildID = nil; channelID = nil; showsMessages = false; drafts = [:]; isDrawerOver = false; replyTo = nil; editing = nil; opened = [:]; pins = []; lightbox = []; profile = nil
    }

    // MARK: What happens

    package func hear(_ events: [GatewayEvent]) {
        var w = workspace, isNew = false, hasTyping = false
        for e in events {
            switch e {
            case .connection(let state):
                connection = state
                if case .refused(let why) = state { signInProblem = why; showsSignIn = true }
            case .ready: isNew = true
            case .typing: hasTyping = true
            default: break
            }
            w.hear(e, now: Clock.now)
        }
        workspace = w
        if channelID == nil || w.channel(channelID) == nil {
            // Servers come one after the other.
            if let id = guildID ?? w.guilds.first?.id { select(id, showing: false) } else if isNew { select(nil, showing: false) }
        } else if let channelID, !w.history(channelID).isCurrent { load(channelID) }
        if hasTyping { Task { if await Executors.sleep(seconds: 10.5) { workspace.forgetTyping(before: Clock.now - 10) } } }
    }

    // MARK: Going somewhere

    /// Goes to a server, or to the conversations.
    public func select(_ guild: GuildID?, showing: Bool = false) {
        guildID = guild
        let first = guild == nil ? workspace.conversations.first : workspace.firstChannel(of: guild!)
        if let first { open(first.id, showing: showing) } else { channelID = nil }
    }
    public func open(_ id: ChannelID, showing: Bool = true) {
        guard let c = workspace.channel(id) else { return toast("You can't see that channel.", .warning) }
        if c.kind.isVoice { return toast("DiscoTime can show who is in a voice channel, but it can't join.", .info) }
        if !c.kind.hasMessages { return }
        media.pause()
        guildID = c.guildID; channelID = id; replyTo = nil; editing = nil; showsMessages = showing || showsMessages; showsSwitcher = false; isDrawerOver = false; search = ""
        workspace.open(id)
        if !workspace.history(id).isCurrent { load(id) }
        if drawer == .pins { loadPins() }
    }
    public func toggle(_ id: UInt64) { if closed.remove(id) == nil { closed.insert(id) } }

    /// Loads the newest messages, or those before what there is.
    public func load(_ id: ChannelID, older: Bool = false) {
        let h = workspace.history(id)
        if h.isLoading || isDemo || older && (!h.hasOlder || h.messages.isEmpty) { return }
        workspace.change(id) { $0.isLoading = true; $0.problem = "" }
        let first = older ? h.messages.first { $0.sending == .done }?.id : nil
        Task {
            guard let answer = await ask({ c throws(DiscoError) in try await c.messages(in: id, before: first) }) else { return }
            var w = workspace
            w.change(id) { $0.isLoading = false }
            switch answer {
            case .success(let page): if older { w.add(older: page, to: id) } else { w.begin(id, with: page) }
            case .failure(let why): w.change(id) { $0.problem = why.message }
            }
            workspace = w
        }
    }
    /// Shows something beside the messages, or nothing more if it is there already.
    /// - Parameter isOver: Whether there is no room beside them.
    public func show(_ d: DiscoDrawer, isOver: Bool = false) {
        if isOver { isDrawerOver.toggle(); drawer = d } else { drawer = drawer == d ? .none : d }
        if drawer == .pins { loadPins() }
    }
    private func loadPins() {
        guard let id = channelID else { return }
        pins = []; pinsProblem = ""
        if isDemo { pins = workspace.history(id).messages.filter { $0.isPinned }; return }
        isLoadingPins = true
        Task {
            guard let answer = await ask({ c throws(DiscoError) in try await c.pins(in: id) }), id == channelID else { return }
            isLoadingPins = false
            switch answer {
            case .success(let all): pins = all
            case .failure(let why): pinsProblem = why.message
            }
        }
    }
    /// The messages here that have a text in them.
    public var found: [DiscordMessage] {
        guard let id = channelID, !search.isEmpty else { return [] }
        let text = search.lowercased()
        return workspace.history(id).messages.filter { has($0.content.lowercased(), text) || has($0.author.displayName.lowercased(), text) }.reversed()
    }
    /// Begins a conversation with somebody, or goes to it.
    public func write(to user: UserID) {
        profile = nil
        if let c = workspace.conversations.first(where: { $0.kind == .direct && $0.recipientIDs == [user] }) { return open(c.id) }
        if isDemo { return toast("The demo has only the conversations that are there.", .info) }
        Task {
            switch await ask({ c throws(DiscoError) in try await c.conversation(with: user) }) {
            case .success((let c, let people)): workspace.hear(.channel(c, people), now: Clock.now); open(c.id)
            case .failure(let why): toast(why.message, .warning)
            case nil: break
            }
        }
    }

    // MARK: Writing

    /// Discord takes no more.
    public static let longest = 2000

    public var draft: String { channelID.flatMap { drafts[$0] } ?? "" }
    public func write(_ text: String) {
        guard let id = channelID else { return }
        drafts[id] = text.isEmpty ? nil : text
        // The others see it for ten seconds.
        if text.isEmpty || editing != nil || isDemo || saidTyping.map({ $0.0 == id && Clock.now - $0.1 < 8 }) == true { return }
        saidTyping = (id, Clock.now)
        // Nobody misses it if it doesn't arrive.
        Task { _ = await ask { c throws(DiscoError) in try await c.typing(in: id) } }
    }
    /// Sends what is written, or changes the message that is edited.
    public func send() {
        let text = draft.trimmed
        guard let c = channel, !text.isEmpty, text.unicodeScalars.count <= Self.longest else { return }
        if let m = editing {
            stopWriting()
            return m.content == text ? () : edit(m, to: text)
        }
        guard may(.sendMessages), let me = workspace.me else { return }
        let m = DiscordMessage(text, in: c, by: me, replyTo: replyTo, at: Clock.now)
        drafts[c.id] = nil; replyTo = nil
        send(m)
    }
    private func send(_ m: DiscordMessage) {
        var m = m
        // Here, it is the newest even if the clocks don't agree.
        if let last = workspace.history(m.channelID).messages.last?.id, last >= m.id { m.id = MessageID(last.rawValue + 1) }
        let id = m.id, channel = m.channelID, isDemo = isDemo
        m.sending = isDemo ? .done : .waiting
        workspace.put(m)
        if isDemo { return }
        then { [self, m] in
            switch await ask({ c throws(DiscoError) in try await c.send(m) }) {
            case .success(let new): workspace.put(new)
            case .failure(let why): workspace.change(id, in: channel) { $0.sending = .failed(why.message) }
            case nil: break
            }
        }
    }
    /// Sends what couldn't be sent once more.
    public func retry(_ m: DiscordMessage) { workspace.remove(m.id, in: m.channelID); send(m) }
    public func discard(_ m: DiscordMessage) { workspace.remove(m.id, in: m.channelID) }

    public func reply(to m: DiscordMessage) { if editing != nil { stopWriting() }; replyTo = m }
    public func edit(_ m: DiscordMessage) { replyTo = nil; editing = m; drafts[m.channelID] = m.content }
    /// No answer and no change any more.
    public func stopWriting() {
        if let m = editing { drafts[m.channelID] = nil }
        replyTo = nil; editing = nil
    }
    private func edit(_ m: DiscordMessage, to text: String) {
        let id = m.id, channel = m.channelID, old = m.content
        workspace.change(id, in: channel) { $0.content = text }
        if isDemo { return }
        then { [self] in
            switch await ask({ c throws(DiscoError) in try await c.edit(id, in: channel, to: text) }) {
            case .success(let new): workspace.put(new)
            case .failure(let why):
                workspace.change(id, in: channel) { $0.content = old }
                toast(why.message, .warning)
            case nil: break
            }
        }
    }
    public func delete(_ m: DiscordMessage) {
        let id = m.id, channel = m.channelID
        if isDemo { return workspace.remove(id, in: channel) }
        // It is pale until it is gone.
        workspace.change(id, in: channel) { $0.sending = .waiting }
        then { [self] in
            switch await ask({ c throws(DiscoError) in try await c.delete(id, in: channel) }) {
            case .success: workspace.remove(id, in: channel)
            case .failure(let why):
                workspace.change(id, in: channel) { $0.sending = .done }
                toast(why.message, .warning)
            case nil: break
            }
        }
    }
    public func pin(_ m: DiscordMessage) {
        let id = m.id, channel = m.channelID, isOn = !m.isPinned
        workspace.change(id, in: channel) { $0.isPinned = isOn }
        pins.removeAll { $0.id == id }
        if isDemo { if drawer == .pins { loadPins() }; return }
        then { [self] in
            if case .failure(let why) = await ask({ c throws(DiscoError) in try await c.pin(id, in: channel, isOn) }) {
                workspace.change(id, in: channel) { $0.isPinned = !isOn }
                toast(why.message, .warning)
            }
            if drawer == .pins, channelID == channel { loadPins() }
        }
    }
    /// Reacts to a message, or takes that back.
    public func react(_ emoji: DiscordEmoji, to m: DiscordMessage) {
        let id = m.id, channel = m.channelID, isOn = !(m.reactions.first { $0.emoji == emoji }?.isMine ?? false)
        workspace.react(emoji, isOn: isOn, isMine: true, to: id, in: channel)
        if isDemo { return }
        then { [self] in
            if case .failure(let why) = await ask({ c throws(DiscoError) in try await c.react(emoji, to: id, in: channel, isOn) }) {
                workspace.react(emoji, isOn: !isOn, isMine: true, to: id, in: channel)
                toast(why.message, .warning)
            }
        }
    }
    public func set(_ status: PresenceStatus) {
        workspace.set(status)
        if !isDemo { gateway.send(.presence(status)) }
    }

    // MARK: Looking

    func isOpen(_ m: MessageID) -> Set<Int> { opened[m] ?? [] }
    /// Follows a link in a message, or opens what is hidden in it.
    func open(_ link: String, in m: MessageID) {
        let parts = link.split(separator: ":", maxSplits: 1)
        guard parts.count == 2 else { return }
        switch parts[0] {
        case "user": if let n = UInt64(parts[1]) { if workspace.knows(UserID(n)) { profile = UserID(n) } else { toast("Nothing is known about them.", .info) } }
        case "channel": if let n = UInt64(parts[1]) { open(ChannelID(n)) }
        case "spoiler": if let n = Int(parts[1]) { opened[m, default: []].insert(n) }
        case "https", "http":
            // A message or channel of Discord is here, too.
            let path = link.split(separator: "/")
            if path.count >= 5, path[1] == "discord.com", path[2] == "channels", let n = UInt64(path[4]), workspace.channel(ChannelID(n)) != nil { return open(ChannelID(n)) }
            services?.open(link)
        default: break
        }
    }
    public func show(_ all: [DiscordAttachment], at i: Int) { if !all.isEmpty { lightbox = all; showInLightbox(i) } }
    public func showInLightbox(_ i: Int) {
        lightboxIndex = min(max(i, 0), lightbox.count - 1)
        let a = lightbox[lightboxIndex]
        media.pause()
        if a.isImage { _ = media.photo(a.url, isNext: true) } else { play(a) }
    }
    public func closeLightbox() { lightbox = []; media.pause() }
    func play(_ a: DiscordAttachment) { if let c = media.clip(a.url) { media.play(c, loops: false, isMuted: false) } }
    public func save(_ a: DiscordAttachment) {
        Task {
            guard let data = await Self.download(a.url, maxBytes: 512 << 20, transport) else { return toast("It couldn't be loaded.", .warning) }
            if let name = Files.saveToDownloads(data, as: a.filename) { toast("\(name) is in Downloads", .checkCircle) } else { toast("It couldn't be saved.", .warning) }
        }
    }
    public func copy(_ text: String, _ message: String) { services?.copy(text); toast(message, .copy) }
    func toast(_ text: String, _ symbol: Symbol) { toasts = toasts.suffix(4) + [Toast(text, symbol: symbol)] }
}

extension String {
    /// Without spaces and lines around it.
    fileprivate var trimmed: String {
        var s = self[...]
        while s.first?.isWhitespace == true { s.removeFirst() }
        while s.last?.isWhitespace == true { s.removeLast() }
        return String(s)
    }
}
