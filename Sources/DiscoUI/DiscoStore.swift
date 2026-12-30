// DiscoStore.swift — Main-actor reactive @Shared store driving live Discord Gateway v10,
// rate-limited REST operations, multi-core CDN media decoding, LoomMedia video playback,
// themes, drawers, quick switcher, and optimistic chat interactions.

public import DiscoCore
public import Loom
import LoomFlow
public import LoomMedia
import LoomSystem
public import LoomViews
import TLS
public import VectorSymbols
import _Concurrency

// MARK: - Appearance & Drawer Enums

/// Live accent theme presets synchronized directly with `Loom.UI.setAccent`.
public enum DiscoThemePreset: Int, CaseIterable, Hashable, Sendable, CustomStringConvertible {
    case blurple = 0
    case midnight = 1
    case emerald = 2
    case rose = 3
    case amber = 4
    case cyan = 5

    public var description: String {
        switch self {
        case .blurple: "Blurple"
        case .midnight: "Indigo"
        case .emerald: "Emerald"
        case .rose: "Nitro Rose"
        case .amber: "Amber"
        case .cyan: "Cyber Cyan"
        }
    }

    public var accentHex: UInt32 {
        switch self {
        case .blurple: 0x5865F2
        case .midnight: 0x4752C4
        case .emerald: 0x23A55A
        case .rose: 0xEB459E
        case .amber: 0xF0B232
        case .cyan: 0x00A8FC
        }
    }
}

/// Message timeline spacing density.
public enum DiscoMessageDensity: Int, CaseIterable, Hashable, Sendable, CustomStringConvertible {
    case cozy = 0
    case compact = 1

    public var description: String {
        switch self {
        case .cozy: "Cozy"
        case .compact: "Compact"
        }
    }

    public var rowSpacing: Float {
        self == .cozy ? 10 : 4
    }

    public var avatarSize: Float {
        self == .cozy ? 38 : 26
    }
}

/// Active right-hand inspector drawer in wide layouts.
public enum DiscoRightDrawer: Equatable, Hashable, Sendable {
    case none
    case members
    case pins
    case search
    case threads
}

/// Main-actor reactive store powering ``DiscoRootView`` across macOS, iPadOS, and iOS.
public final class DiscoStore {
    // MARK: Session & Live Gateway
    @Shared public var session: DiscordSession = DiscordSession()
    @Shared public var gatewayState: GatewayConnectionState = .offline
    @Shared public var isLiveConnected: Bool = false
    @Shared public var probeSummary: String = ""
    @Shared public var isProbingGateway: Bool = false
    @Shared public var isConnectingLive: Bool = false
    @Shared public var authFeedback: String = ""

    // MARK: Navigation & Workspace State
    @Shared public var currentUser: DiscordUser
    @Shared public var isShowingHomeDMs: Bool = false
    @Shared public var selectedGuildID: GuildID? = nil
    @Shared public var selectedChannelID: ChannelID? = nil
    @Shared public var collapsedCategoryIDs: [ChannelID] = []
    @Shared public var collapsedFolderIDs: [String] = []
    @Shared public var rightDrawer: DiscoRightDrawer = .members

    // MARK: Normalized Domain Collections
    @Shared public var users: [UserID: DiscordUser] = [:]
    @Shared public var guilds: [DiscordGuild] = []
    @Shared public var guildFolders: [DiscordGuildFolder] = []
    @Shared public var channelsByGuild: [GuildID: [DiscordChannel]] = [:]
    @Shared public var membersByGuild: [GuildID: [DiscordGuildMember]] = [:]
    @Shared public var voiceStatesByGuild: [GuildID: [DiscordVoiceState]] = [:]
    @Shared public var privateChannels: [DiscordChannel] = []
    @Shared public var messagesByChannel: [ChannelID: [DiscordMessage]] = [:]
    @Shared public var pinnedMessages: [DiscordMessage] = []
    @Shared public var typingEntries: [TypingEntry] = []

    // MARK: Active Voice & Presence Controls
    @Shared public var activeVoiceGuildID: GuildID? = nil
    @Shared public var activeVoiceChannelID: ChannelID? = nil
    @Shared public var selfMuted: Bool = false
    @Shared public var selfDeafened: Bool = false

    // MARK: Chat Composer, Replies, Edits & Spoilers
    @Shared public var composerText: String = ""
    @Shared public var replyTarget: DiscordMessage? = nil
    @Shared public var editingMessage: DiscordMessage? = nil
    @Shared public var revealedSpoilerIDs: [String] = []
    @Shared public var isLoadingMessages: Bool = false

    // MARK: Search, Quick Switcher, Profile, Lightbox & Sheets
    @Shared public var searchQuery: String = ""
    @Shared public var quickSwitcherQuery: String = ""
    @Shared public var showQuickSwitcher: Bool = false
    @Shared public var showConnectSheet: Bool = false
    @Shared public var showSettingsSheet: Bool = false
    @Shared public var inspectedUser: DiscordUser? = nil
    @Shared public var lightboxAttachment: DiscordAttachment? = nil
    @Shared public var showLightbox: Bool = false
    @Shared public var toasts: [Toast] = []

    // MARK: Theme & Media Preferences
    @Shared public var themePreset: DiscoThemePreset = .blurple
    @Shared public var density: DiscoMessageDensity = .cozy
    @Shared public var autoPlayGIFs: Bool = true

    // MARK: Reactivity Triggers
    @Shared public var mediaVersion: Int = 0
    @Shared public var videoVersion: Int = 0
    @Shared public var workSeq: Int = 0
    @Shared public var mediaSeq: Int = 0
    @Shared public var videoSeq: Int = 0
    @Shared public var gatewayPollTick: Int = 0

    /// Set to `false` in headless deterministic tests so background async loops don't race teardown.
    public var runsBackgroundTasks: Bool = true

    private enum PendingWork: Sendable {
        case probeGateway
        case connectLive(token: String, authKind: DiscordAuthKind)
        case loadMessages(channelID: ChannelID, before: MessageID?)
        case loadPins(channelID: ChannelID)
        case sendMessage(channelID: ChannelID, content: String, replyTo: MessageID?, tempID: MessageID)
        case editMessage(channelID: ChannelID, messageID: MessageID, content: String)
        case deleteMessage(channelID: ChannelID, messageID: MessageID)
        case togglePin(channelID: ChannelID, messageID: MessageID, pinned: Bool)
        case toggleReaction(channelID: ChannelID, messageID: MessageID, reaction: DiscordReaction, add: Bool)
        case triggerTyping(channelID: ChannelID)
        case saveAttachment(DiscordAttachment)
    }

    private let rest = DiscordRESTClient()
    private let gateway = DiscordGatewayClient()
    private let mediaCache = DiscoMediaCache()
    private var pendingWork: [PendingWork] = []
    private var pendingMediaURLs: [String] = []
    private var inflightMediaURLs: Set<String> = []
    private var pendingVideoURLs: [String] = []
    private var videoPlayers: [String: Player] = [:]
    private var loadingVideoURLs: Set<String> = []
    private var services: Services? = nil
    private var lastTypingSentAt: Double = 0
    private var localNonceCounter: UInt64 = 9000_0000_0000_0001

    @export(interface)
    public init(runsBackgroundTasks: Bool = true) {
        self.runsBackgroundTasks = runsBackgroundTasks
        let seed = DiscoShowcaseWorkspace.makeSeed()
        self._currentUser = Shared(wrappedValue: seed.currentUser)
        loadSeed(seed)
    }

    public func loadShowcaseWorkspace() {
        gateway.stop()
        session = DiscordSession()
        isLiveConnected = false
        gatewayState = .offline
        loadSeed(DiscoShowcaseWorkspace.makeSeed())
        showToast("Switched to Showcase Workspace", symbol: .wand)
    }

    private func loadSeed(_ seed: DiscoShowcaseWorkspace.Seed) {
        currentUser = seed.currentUser
        users = seed.users
        guilds = seed.guilds
        guildFolders = seed.guildFolders
        channelsByGuild = seed.channelsByGuild
        membersByGuild = seed.membersByGuild
        voiceStatesByGuild = seed.voiceStatesByGuild
        privateChannels = seed.privateChannels
        messagesByChannel = seed.messagesByChannel
        isShowingHomeDMs = false
        selectedGuildID = seed.guilds.first?.id
        if let gid = selectedGuildID,
           let ch = (seed.channelsByGuild[gid] ?? []).first(where: { $0.kind == .guildText })
        {
            selectedChannelID = ch.id
            refreshLocalPins(for: ch.id)
        }
    }

    // MARK: - Computed Helpers

    public var accentColor: Color { Color(themePreset.accentHex) }

    public var activeGuild: DiscordGuild? {
        guard !isShowingHomeDMs, let gid = selectedGuildID else { return nil }
        return guilds.first(where: { $0.id == gid })
    }

    public var activeGuildChannels: [DiscordChannel] {
        guard let gid = selectedGuildID else { return [] }
        return (channelsByGuild[gid] ?? []).sorted { a, b in
            if a.position != b.position { return a.position < b.position }
            return a.id < b.id
        }
    }

    public var activeChannel: DiscordChannel? {
        guard let cid = selectedChannelID else { return nil }
        if isShowingHomeDMs {
            return privateChannels.first(where: { $0.id == cid })
        }
        if let gid = selectedGuildID,
           let ch = (channelsByGuild[gid] ?? []).first(where: { $0.id == cid })
        {
            return ch
        }
        return privateChannels.first(where: { $0.id == cid })
    }

    @export(interface)
    public var activeMessages: [DiscordMessage] {
        guard let cid = selectedChannelID else { return [] }
        return messagesByChannel[cid] ?? []
    }

    public var activeChannelTypingUsers: [String] {
        guard let cid = selectedChannelID else { return [] }
        let now = HTTPSClient.wallTimeSeconds()
        var names: [String] = []
        for entry in typingEntries where entry.channelID == cid && entry.expiresAtSeconds > now && entry.userID != currentUser.id {
            if !names.contains(entry.displayName) { names.append(entry.displayName) }
        }
        return names
    }

    public var totalDMMentions: Int {
        privateChannels.reduce(0) { $0 &+ $1.unreadCount &+ $1.mentionCount }
    }

    public func guildUnreadSummary(_ guildID: GuildID) -> (unread: Bool, mentions: Int) {
        let chs = channelsByGuild[guildID] ?? []
        var unread = false
        var mentions = 0
        for c in chs {
            if c.unreadCount > 0 { unread = true }
            mentions &+= c.mentionCount
        }
        return (unread, mentions)
    }

    public func dmTitle(for channel: DiscordChannel) -> String {
        if !channel.name.isEmpty { return channel.name }
        let others = channel.recipientIDs.filter { $0 != currentUser.id }
        if let first = others.first, let u = users[first] {
            return others.count > 1 ? "\(u.displayName) +\(others.count &- 1)" : u.displayName
        }
        return "Direct Message"
    }

    public func dmPrimaryUser(for channel: DiscordChannel) -> DiscordUser? {
        let others = channel.recipientIDs.filter { $0 != currentUser.id }
        if let first = others.first { return users[first] }
        return nil
    }

    public func memberDisplayName(userID: UserID, guildID: GuildID?) -> String {
        if let gid = guildID,
           let m = (membersByGuild[gid] ?? []).first(where: { $0.userID == userID }),
           !m.nickname.isEmpty
        {
            return m.nickname.string
        }
        return users[userID]?.displayName ?? "User"
    }

    public func memberRoleColorHex(userID: UserID, guildID: GuildID?) -> UInt32 {
        guard let gid = guildID,
              let guild = guilds.first(where: { $0.id == gid }),
              let member = (membersByGuild[gid] ?? []).first(where: { $0.userID == userID })
        else { return 0 }
        var bestPos = -1
        var bestColor: UInt32 = 0
        for rid in member.roleIDs {
            if let role = guild.roles.first(where: { $0.id == rid }), role.color != 0, role.position >= bestPos {
                bestPos = role.position
                bestColor = role.color
            }
        }
        return bestColor
    }

    public func mentionResolver(for guildID: GuildID?) -> DiscordMentionResolver {
        let userMap = users
        let chList = guildID.flatMap { channelsByGuild[$0] } ?? privateChannels
        let roles = guildID.flatMap { gid in guilds.first(where: { $0.id == gid })?.roles } ?? []
        return DiscordMentionResolver(
            resolveUser: { uid in userMap[uid]?.displayName },
            resolveChannel: { cid in chList.first(where: { $0.id == cid })?.name },
            resolveRole: { rid in
                roles.first(where: { $0.id == rid }).map { ($0.name.string, $0.color) }
            }
        )
    }

    // MARK: - Services, Toasts & Clipboard

    public func bindServices(_ srv: Services) {
        self.services = srv
    }

    public func openExternalURL(_ url: String) {
        guard !url.isEmpty else { return }
        if let s = services {
            s.open(url)
        } else {
            _ = HTTPSClient.openBrowser(url: url)
        }
    }

    public func copyToClipboard(_ text: String, feedback: String = "Copied to clipboard") {
        services?.copy(text)
        showToast(feedback, symbol: .copy)
    }

    public func showToast(_ title: String, symbol: Symbol = .checkCircle) {
        var next = toasts
        if next.count >= 3 { next.removeFirst() }
        next.append(Toast(title, symbol: symbol))
        toasts = next
    }

    // MARK: - Navigation Actions

    @export(interface)
    public func selectHomeDMs() {
        isShowingHomeDMs = true
        if let first = privateChannels.first {
            selectChannel(first.id)
        }
    }

    @export(interface)
    public func selectGuild(_ guildID: GuildID) {
        isShowingHomeDMs = false
        selectedGuildID = guildID
        let channels = activeGuildChannels
        if let target = channels.first(where: { $0.kind == .guildText }) ?? channels.first(where: { $0.kind.isTextLike }) {
            selectChannel(target.id)
        } else {
            selectedChannelID = nil
        }
    }

    @export(interface)
    public func selectChannel(_ channelID: ChannelID) {
        selectedChannelID = channelID
        replyTarget = nil
        editingMessage = nil
        clearChannelUnread(channelID)
        refreshLocalPins(for: channelID)

        if isLiveConnected {
            if let gid = selectedGuildID, !isShowingHomeDMs {
                gateway.send(.subscribeGuild(guildID: gid, channelID: channelID))
            }
            if (messagesByChannel[channelID] ?? []).isEmpty {
                enqueue(.loadMessages(channelID: channelID, before: nil))
            }
            if rightDrawer == .pins {
                enqueue(.loadPins(channelID: channelID))
            }
        }
    }

    public func toggleCategory(_ categoryID: ChannelID) {
        if let idx = collapsedCategoryIDs.firstIndex(of: categoryID) {
            collapsedCategoryIDs.remove(at: idx)
        } else {
            collapsedCategoryIDs.append(categoryID)
        }
    }

    public func toggleFolder(_ folderID: String) {
        if let idx = collapsedFolderIDs.firstIndex(of: folderID) {
            collapsedFolderIDs.remove(at: idx)
        } else {
            collapsedFolderIDs.append(folderID)
        }
    }

    @export(interface)
    public func toggleDrawer(_ drawer: DiscoRightDrawer) {
        rightDrawer = (rightDrawer == drawer) ? .none : drawer
        if rightDrawer == .pins, let cid = selectedChannelID {
            refreshLocalPins(for: cid)
            if isLiveConnected { enqueue(.loadPins(channelID: cid)) }
        }
    }

    public func toggleSpoiler(_ id: String) {
        if let idx = revealedSpoilerIDs.firstIndex(of: id) {
            revealedSpoilerIDs.remove(at: idx)
        } else {
            revealedSpoilerIDs.append(id)
        }
    }

    public func isSpoilerRevealed(_ id: String) -> Bool {
        revealedSpoilerIDs.contains(id)
    }

    // MARK: - Voice & Presence Controls

    public func joinVoiceChannel(_ channel: DiscordChannel) {
        guard let gid = channel.guildID else { return }
        // Remove previous local voice state
        if let prevGid = activeVoiceGuildID {
            var states = voiceStatesByGuild[prevGid] ?? []
            states.removeAll { $0.userID == currentUser.id }
            voiceStatesByGuild[prevGid] = states
        }
        activeVoiceGuildID = gid
        activeVoiceChannelID = channel.id
        var states = voiceStatesByGuild[gid] ?? []
        states.removeAll { $0.userID == currentUser.id }
        states.append(DiscordVoiceState(
            userID: currentUser.id,
            channelID: channel.id,
            guildID: gid,
            selfMute: selfMuted,
            selfDeaf: selfDeafened,
            isSpeaking: !selfMuted
        ))
        voiceStatesByGuild[gid] = states
        if isLiveConnected {
            gateway.send(.updateVoiceState(guildID: gid, channelID: channel.id, selfMute: selfMuted, selfDeaf: selfDeafened))
        }
        showToast("Joined \(channel.name)", symbol: .waveform)
    }

    public func leaveVoiceChannel() {
        guard let gid = activeVoiceGuildID else { return }
        var states = voiceStatesByGuild[gid] ?? []
        states.removeAll { $0.userID == currentUser.id }
        voiceStatesByGuild[gid] = states
        activeVoiceGuildID = nil
        activeVoiceChannelID = nil
        if isLiveConnected {
            gateway.send(.updateVoiceState(guildID: gid, channelID: nil, selfMute: false, selfDeaf: false))
        }
        showToast("Disconnected from voice", symbol: .speakerOff)
    }

    public func toggleSelfMute() {
        selfMuted.toggle()
        syncLocalVoiceFlags()
    }

    public func toggleSelfDeaf() {
        selfDeafened.toggle()
        if selfDeafened { selfMuted = true }
        syncLocalVoiceFlags()
    }

    private func syncLocalVoiceFlags() {
        guard let gid = activeVoiceGuildID, let cid = activeVoiceChannelID else { return }
        var states = voiceStatesByGuild[gid] ?? []
        if let idx = states.firstIndex(where: { $0.userID == currentUser.id }) {
            states[idx].selfMute = selfMuted
            states[idx].selfDeaf = selfDeafened
            states[idx].isSpeaking = !selfMuted
            voiceStatesByGuild[gid] = states
        }
        if isLiveConnected {
            gateway.send(.updateVoiceState(guildID: gid, channelID: cid, selfMute: selfMuted, selfDeaf: selfDeafened))
        }
    }

    public func setPresence(_ status: PresenceStatus) {
        currentUser.presence = status
        users[currentUser.id] = currentUser
        if isLiveConnected {
            gateway.send(.updatePresence(status: status, activityName: currentUser.activity?.state ?? ""))
        }
        showToast("Status: \(status.description)", symbol: .circleFilled)
    }

    // MARK: - Chat Mutations (Optimistic + Live REST)

    @export(interface)
    public func submitComposer() {
        let trimmed = trimWhitespace(composerText)
        guard !trimmed.isEmpty, let cid = selectedChannelID else { return }

        if let editing = editingMessage {
            composerText = ""
            editingMessage = nil
            applyLocalMessageEdit(channelID: cid, messageID: editing.id, newContent: trimmed)
            if isLiveConnected {
                enqueue(.editMessage(channelID: cid, messageID: editing.id, content: trimmed))
            } else {
                showToast("Message edited", symbol: .pencil)
            }
            return
        }

        let reply = replyTarget
        composerText = ""
        replyTarget = nil

        localNonceCounter &+= 1
        let tempID = MessageID(localNonceCounter)
        let ref: DiscordMessageReference? = reply.map { r in
            DiscordMessageReference(
                messageID: r.id,
                channelID: r.channelID,
                guildID: r.guildID,
                previewAuthorName: r.author.displayName,
                previewExcerpt: r.content
            )
        }
        let optimistic = DiscordMessage(
            id: tempID,
            channelID: cid,
            guildID: isShowingHomeDMs ? nil : selectedGuildID,
            author: currentUser,
            content: trimmed,
            timestampText: formatCurrentClockISO(),
            isPending: isLiveConnected,
            replyTo: ref
        )
        var list = messagesByChannel[cid] ?? []
        list.append(optimistic)
        messagesByChannel[cid] = list

        if isLiveConnected {
            enqueue(.sendMessage(channelID: cid, content: trimmed, replyTo: reply?.id, tempID: tempID))
        }
    }

    public func notifyTypingIfNeeded() {
        guard isLiveConnected, let cid = selectedChannelID else { return }
        let now = Clock.uptime
        guard now - lastTypingSentAt >= 7.0 else { return }
        lastTypingSentAt = now
        enqueue(.triggerTyping(channelID: cid))
    }

    public func toggleReaction(on message: DiscordMessage, emoji: String, emojiID: EmojiID? = nil) {
        let cid = message.channelID
        guard var list = messagesByChannel[cid],
              let idx = list.firstIndex(where: { $0.id == message.id })
        else { return }

        var msg = list[idx]
        var adding = true
        if let rIdx = msg.reactions.firstIndex(where: { $0.emojiName == emoji && $0.emojiID == emojiID }) {
            if msg.reactions[rIdx].me {
                adding = false
                msg.reactions[rIdx].me = false
                msg.reactions[rIdx].count &-= 1
                if msg.reactions[rIdx].count <= 0 {
                    msg.reactions.remove(at: rIdx)
                }
            } else {
                msg.reactions[rIdx].me = true
                msg.reactions[rIdx].count &+= 1
            }
        } else {
            msg.reactions.append(DiscordReaction(emojiID: emojiID, emojiName: emoji, count: 1, me: true))
        }
        list[idx] = msg
        messagesByChannel[cid] = list

        if isLiveConnected {
            let rx = DiscordReaction(emojiID: emojiID, emojiName: emoji, count: 1, me: adding)
            enqueue(.toggleReaction(channelID: cid, messageID: message.id, reaction: rx, add: adding))
        }
    }

    public func togglePin(_ message: DiscordMessage) {
        let cid = message.channelID
        let nextPin = !message.isPinned
        if var list = messagesByChannel[cid], let idx = list.firstIndex(where: { $0.id == message.id }) {
            list[idx].isPinned = nextPin
            messagesByChannel[cid] = list
            refreshLocalPins(for: cid)
        }
        if isLiveConnected {
            enqueue(.togglePin(channelID: cid, messageID: message.id, pinned: nextPin))
        } else {
            showToast(nextPin ? "Pinned message" : "Unpinned message", symbol: .pin)
        }
    }

    public func deleteMessage(_ message: DiscordMessage) {
        let cid = message.channelID
        if var list = messagesByChannel[cid] {
            list.removeAll { $0.id == message.id }
            messagesByChannel[cid] = list
            refreshLocalPins(for: cid)
        }
        if isLiveConnected {
            enqueue(.deleteMessage(channelID: cid, messageID: message.id))
        } else {
            showToast("Deleted message", symbol: .trash)
        }
    }

    public func startEditing(_ message: DiscordMessage) {
        editingMessage = message
        replyTarget = nil
        composerText = message.content
    }

    public func startReply(_ message: DiscordMessage) {
        replyTarget = message
        editingMessage = nil
    }

    public func openDM(with user: DiscordUser) {
        inspectedUser = nil
        isShowingHomeDMs = true
        if let existing = privateChannels.first(where: { $0.recipientIDs.contains(user.id) }) {
            selectChannel(existing.id)
            return
        }
        localNonceCounter &+= 1
        let dm = DiscordChannel(
            id: ChannelID(localNonceCounter),
            kind: .directMessage,
            name: user.displayName,
            recipientIDs: [user.id]
        )
        privateChannels.insert(dm, at: 0)
        selectChannel(dm.id)
    }

    // MARK: - Live Discord Gateway & REST Connection

    public func triggerGatewayProbe() {
        guard !isProbingGateway else { return }
        isProbingGateway = true
        probeSummary = "Probing wss://gateway.discord.gg over TLS 1.3 + ZlibStream…"
        enqueue(.probeGateway)
    }

    public func triggerConnectLive(token: String, authKind: DiscordAuthKind) {
        let cleaned = trimWhitespace(token)
        guard !cleaned.isEmpty else {
            authFeedback = "Paste a valid Discord User or Bot token to connect live."
            return
        }
        isConnectingLive = true
        authFeedback = "Authenticating with Discord API v10 over pure Embedded Swift TLS 1.3…"
        enqueue(.connectLive(token: cleaned, authKind: authKind))
    }

    public func disconnectLive() {
        gateway.stop()
        isLiveConnected = false
        gatewayState = .offline
        loadShowcaseWorkspace()
    }

    public func loadOlderMessages() {
        guard isLiveConnected, let cid = selectedChannelID, !isLoadingMessages else { return }
        let oldest = messagesByChannel[cid]?.first?.id
        enqueue(.loadMessages(channelID: cid, before: oldest))
    }

    // MARK: - Media & Lightbox Pipeline

    public func remoteAsset(for url: String) -> DecodedMediaAsset? {
        _ = mediaVersion
        guard !url.isEmpty else { return nil }
        if let cached = mediaCache.asset(for: url) { return cached }
        if !inflightMediaURLs.contains(url) && !pendingMediaURLs.contains(url) {
            pendingMediaURLs.append(url)
            mediaSeq &+= 1
        }
        return nil
    }

    public func videoPlayer(for url: String) -> Player? {
        _ = videoVersion
        return videoPlayers[url]
    }

    public func requestVideoPlayer(for url: String) {
        guard !url.isEmpty, videoPlayers[url] == nil, !loadingVideoURLs.contains(url), !pendingVideoURLs.contains(url) else { return }
        pendingVideoURLs.append(url)
        videoSeq &+= 1
    }

    public func processVideoQueue() async {
        while !pendingVideoURLs.isEmpty {
            let url = pendingVideoURLs.removeFirst()
            guard videoPlayers[url] == nil, !loadingVideoURLs.contains(url) else { continue }
            loadingVideoURLs.insert(url)
            let bytes = await Self.bgDownloadMedia(url: url, rest: rest, maxBytes: 16 * 1024 * 1024)
            loadingVideoURLs.remove(url)
            guard !bytes.isEmpty else { continue }
            let path = Files.temporaryFolder + "discotime-\(url.hashValue).mp4"
            if Files.write(bytes, to: path) {
                videoPlayers[url] = Player(path: path)
                videoVersion &+= 1
            }
        }
    }

    public func openLightbox(attachment: DiscordAttachment) {
        lightboxAttachment = attachment
        showLightbox = true
        if attachment.isVideo || attachment.isAudio {
            requestVideoPlayer(for: attachment.url)
        }
    }

    public func saveAttachment(_ attachment: DiscordAttachment) {
        enqueue(.saveAttachment(attachment))
    }

    // MARK: - Background Async Work Drivers (Called from DiscoRootView .task modifiers)

    public func processPendingWork() async {
        while !pendingWork.isEmpty {
            let item = pendingWork.removeFirst()
            await execute(item)
        }
    }

    public func processMediaQueue() async {
        guard !pendingMediaURLs.isEmpty else { return }
        let batch = Array(pendingMediaURLs.prefix(12))
        pendingMediaURLs.removeFirst(batch.count)
        for u in batch { inflightMediaURLs.insert(u) }

        let client = rest
        let downloaded = await DiscoMediaDecoder.downloadBatch(urls: batch, rest: client)

        var decodedAny = false
        for item in downloaded {
            inflightMediaURLs.remove(item.url)
            guard !item.bytes.isEmpty else { continue }
            if let asset = await DiscoMediaDecoder.decode(item.bytes) {
                mediaCache.insert(url: item.url, asset: asset, raw: item.bytes)
                decodedAny = true
            }
        }
        if decodedAny { mediaVersion &+= 1 }
        if !pendingMediaURLs.isEmpty { mediaSeq &+= 1 }
    }

    public func drainGatewayEvents() {
        let events = gateway.drainEvents()
        guard !events.isEmpty else { return }
        for ev in events {
            applyGatewayEvent(ev)
        }
    }

    // MARK: - Private Work Execution

    private func enqueue(_ work: PendingWork) {
        pendingWork.append(work)
        workSeq &+= 1
    }

    // MARK: - Background Concurrent Offloaders (Zero Main-Thread Blocking, Typed Throws)

    @concurrent
    private static func bgDownloadMedia(url: String, rest: DiscordRESTClient, maxBytes: Int) async -> [UInt8] {
        (try? rest.downloadMedia(url: url, maxBytes: maxBytes)) ?? []
    }

    @concurrent
    private static func bgProbeGateway() async -> Result<GatewayProbeResult, DiscoError> {
        do throws(DiscoError) {
            return .success(try DiscordGatewayClient.probeGatewayHello())
        } catch {
            return .failure(error)
        }
    }

    @concurrent
    private static func bgConnectLive(
        candidate: DiscordSession,
        rest: DiscordRESTClient
    ) async -> Result<(DiscordUser, [DiscordGuild], [DiscordChannel], [DiscordUser]), DiscoError> {
        do throws(DiscoError) {
            let me = try await rest.fetchMe(session: candidate)
            let gs = (try? await rest.fetchGuilds(session: candidate)) ?? []
            let dms = (try? await rest.fetchPrivateChannels(session: candidate)) ?? ([], [])
            return .success((me, gs, dms.0, dms.1))
        } catch {
            return .failure(error)
        }
    }

    @concurrent
    private static func bgSendMessage(
        channelID: ChannelID,
        content: String,
        replyTo: MessageID?,
        nonce: Snowflake,
        session: DiscordSession,
        rest: DiscordRESTClient
    ) async -> Result<DiscordMessage, DiscoError> {
        do throws(DiscoError) {
            return .success(try await rest.sendMessage(channelID: channelID, content: content, replyTo: replyTo, nonce: nonce, session: session))
        } catch {
            return .failure(error)
        }
    }

    @concurrent
    private static func bgFetchGuildChannels(guildID: GuildID, session: DiscordSession, rest: DiscordRESTClient) async -> [DiscordChannel] {
        (try? await rest.fetchGuildChannels(guildID: guildID, session: session)) ?? []
    }

    @concurrent
    private static func bgFetchMessages(channelID: ChannelID, before: MessageID?, session: DiscordSession, rest: DiscordRESTClient) async -> [DiscordMessage] {
        (try? await rest.fetchMessages(channelID: channelID, before: before, limit: 50, session: session)) ?? []
    }

    @concurrent
    private static func bgFetchPins(channelID: ChannelID, session: DiscordSession, rest: DiscordRESTClient) async -> [DiscordMessage] {
        (try? await rest.fetchPinnedMessages(channelID: channelID, session: session)) ?? []
    }

    @concurrent
    private static func bgFireAndForget(_ work: PendingWork, session: DiscordSession, rest: DiscordRESTClient) async {
        switch work {
        case .editMessage(let cid, let mid, let content):
            _ = try? await rest.editMessage(channelID: cid, messageID: mid, content: content, session: session)
        case .deleteMessage(let cid, let mid):
            try? await rest.deleteMessage(channelID: cid, messageID: mid, session: session)
        case .togglePin(let cid, let mid, let pinned):
            try? await rest.setPinned(channelID: cid, messageID: mid, pinned: pinned, session: session)
        case .toggleReaction(let cid, let mid, let rx, let add):
            try? await rest.setReaction(channelID: cid, messageID: mid, reaction: rx, add: add, session: session)
        case .triggerTyping(let cid):
            try? await rest.triggerTyping(channelID: cid, session: session)
        default:
            break
        }
    }

    @concurrent
    private static func bgSaveAttachment(_ att: DiscordAttachment, cached: [UInt8]?, rest: DiscordRESTClient) async -> String? {
        let data: [UInt8]
        if let cached, !cached.isEmpty {
            data = cached
        } else {
            data = (try? rest.downloadMedia(url: att.url)) ?? []
        }
        return DiscoFileSaver.saveToDownloads(bytes: data, suggestedFilename: att.filename)
    }

    private func execute(_ item: PendingWork) async {
        switch item {
        case .probeGateway:
            let result = await Self.bgProbeGateway()
            isProbingGateway = false
            switch result {
            case .success(let p):
                probeSummary = "Verified LIVE! TLS 1.3 \(p.cipherSuiteHex) • HELLO heartbeat \(p.heartbeatIntervalMilliseconds) ms • ZlibStream \(p.rawByteCount) B → \(p.inflatedByteCount) B"
                showToast("Discord Gateway TLS 1.3 Verified", symbol: .bolt)
            case .failure(let err):
                probeSummary = "Probe failed: \(err.summary)"
            }

        case .connectLive(let token, let authKind):
            let candidate = DiscordSession(token: token, authKind: authKind)
            let authRes = await Self.bgConnectLive(candidate: candidate, rest: rest)

            isConnectingLive = false
            switch authRes {
            case .failure(let err):
                authFeedback = err.summary
            case .success(let (me, gs, dms, dmUsers)):
                session = candidate
                isLiveConnected = true
                var liveMe = me
                liveMe.presence = .online
                currentUser = liveMe
                users = [liveMe.id: liveMe]
                for u in dmUsers { users[u.id] = u }
                guilds = gs
                guildFolders = []
                channelsByGuild = [:]
                membersByGuild = [:]
                voiceStatesByGuild = [:]
                privateChannels = dms
                messagesByChannel = [:]
                authFeedback = "Connected as \(liveMe.displayName) (\(liveMe.handle))"
                showConnectSheet = false
                showToast("Signed in as \(liveMe.displayName)", symbol: .checkCircle)

                gateway.start(session: candidate)

                if let firstGuild = gs.first {
                    isShowingHomeDMs = false
                    selectedGuildID = firstGuild.id
                    let fetchedChs = await Self.bgFetchGuildChannels(guildID: firstGuild.id, session: candidate, rest: rest)
                    if !fetchedChs.isEmpty {
                        channelsByGuild[firstGuild.id] = fetchedChs
                        if let textCh = fetchedChs.first(where: { $0.kind == .guildText }) ?? fetchedChs.first(where: { $0.kind.isTextLike }) {
                            selectChannel(textCh.id)
                        }
                    }
                } else if let firstDM = dms.first {
                    isShowingHomeDMs = true
                    selectChannel(firstDM.id)
                }
            }

        case .loadMessages(let cid, let before):
            isLoadingMessages = true
            let fetched = await Self.bgFetchMessages(channelID: cid, before: before, session: session, rest: rest)
            isLoadingMessages = false
            if !fetched.isEmpty {
                for m in fetched { users[m.author.id] = m.author }
                if before != nil {
                    var existing = messagesByChannel[cid] ?? []
                    let existingIDs = Set(existing.map { $0.id })
                    let older = fetched.filter { !existingIDs.contains($0.id) }
                    existing = older + existing
                    messagesByChannel[cid] = existing
                } else {
                    messagesByChannel[cid] = fetched
                }
                refreshLocalPins(for: cid)
            }

        case .loadPins(let cid):
            let pins = await Self.bgFetchPins(channelID: cid, session: session, rest: rest)
            if cid == selectedChannelID {
                pinnedMessages = pins
            }

        case .sendMessage(let cid, let content, let replyTo, let tempID):
            let res = await Self.bgSendMessage(
                channelID: cid,
                content: content,
                replyTo: replyTo,
                nonce: tempID.rawValue,
                session: session,
                rest: rest
            )
            switch res {
            case .success(let realMsg):
                var list = messagesByChannel[cid] ?? []
                list.removeAll { $0.id == tempID || $0.id == realMsg.id }
                list.append(realMsg)
                list.sort { $0.id < $1.id }
                messagesByChannel[cid] = list
            case .failure(let err):
                showToast(err.summary, symbol: .warning)
            }

        case .editMessage, .deleteMessage, .togglePin, .toggleReaction, .triggerTyping:
            await Self.bgFireAndForget(item, session: session, rest: rest)

        case .saveAttachment(let att):
            let cached = mediaCache.bytes(for: att.url)
            let savedPath = await Self.bgSaveAttachment(att, cached: cached, rest: rest)
            if savedPath != nil {
                showToast("Saved \(att.filename)", symbol: .download)
            } else {
                showToast("Could not save \(att.filename)", symbol: .warning)
            }
        }
    }

    private func applyGatewayEvent(_ event: GatewayEvent) {
        switch event {
        case .stateChanged(let st):
            gatewayState = st

        case .ready(let snap):
            if let me = snap.currentUser { currentUser = me }
            for (uid, u) in snap.users { users[uid] = u }
            if !snap.guilds.isEmpty { guilds = snap.guilds }
            if !snap.guildFolders.isEmpty { guildFolders = snap.guildFolders }
            for (gid, chs) in snap.channelsByGuild { channelsByGuild[gid] = chs }
            for (gid, mems) in snap.membersByGuild { membersByGuild[gid] = mems }
            for (gid, vs) in snap.voiceStatesByGuild { voiceStatesByGuild[gid] = vs }
            if !snap.privateChannels.isEmpty { privateChannels = snap.privateChannels }
            if selectedGuildID == nil, let first = guilds.first {
                selectGuild(first.id)
            } else if selectedChannelID == nil, let gid = selectedGuildID {
                selectGuild(gid)
            }

        case .resumed:
            showToast("Gateway resumed", symbol: .sync)

        case .guildCreate(let guild, let chs, let mems, let vs, let us):
            if let idx = guilds.firstIndex(where: { $0.id == guild.id }) {
                guilds[idx] = guild
            } else {
                guilds.append(guild)
            }
            channelsByGuild[guild.id] = chs
            membersByGuild[guild.id] = mems
            voiceStatesByGuild[guild.id] = vs
            for u in us { users[u.id] = u }

        case .messageCreate(let msg):
            users[msg.author.id] = msg.author
            var list = messagesByChannel[msg.channelID] ?? []
            if !list.contains(where: { $0.id == msg.id }) {
                list.append(msg)
                messagesByChannel[msg.channelID] = list
            }
            // Clear typing indicator for this author
            typingEntries.removeAll { $0.channelID == msg.channelID && $0.userID == msg.author.id }
            if msg.channelID != selectedChannelID {
                incrementUnread(channelID: msg.channelID)
            }

        case .messageUpdate(let msg):
            if var list = messagesByChannel[msg.channelID],
               let idx = list.firstIndex(where: { $0.id == msg.id })
            {
                list[idx].content = msg.content
                list[idx].editedTimestampText = msg.editedTimestampText
                list[idx].isPinned = msg.isPinned
                if !msg.embeds.isEmpty { list[idx].embeds = msg.embeds }
                messagesByChannel[msg.channelID] = list
            }

        case .messageDelete(let cid, let mid):
            if var list = messagesByChannel[cid] {
                list.removeAll { $0.id == mid }
                messagesByChannel[cid] = list
            }

        case .typingStart(let cid, let uid, let ts):
            let name = memberDisplayName(userID: uid, guildID: selectedGuildID)
            typingEntries.removeAll { $0.channelID == cid && $0.userID == uid }
            typingEntries.append(TypingEntry(channelID: cid, userID: uid, displayName: name, expiresAtSeconds: ts &+ 10))

        case .presenceUpdate(let uid, let status, let activity):
            if var u = users[uid] {
                u.presence = status
                u.activity = activity
                users[uid] = u
            }

        case .reactionAdd(let cid, let mid, let uid, let emojiName, let emojiID):
            guard var list = messagesByChannel[cid],
                  let idx = list.firstIndex(where: { $0.id == mid })
            else { return }
            let isMe = uid == currentUser.id
            if let rIdx = list[idx].reactions.firstIndex(where: { $0.emojiName == emojiName && $0.emojiID == emojiID }) {
                if !(isMe && list[idx].reactions[rIdx].me) {
                    list[idx].reactions[rIdx].count &+= 1
                }
                if isMe { list[idx].reactions[rIdx].me = true }
            } else {
                list[idx].reactions.append(DiscordReaction(emojiID: emojiID, emojiName: emojiName, count: 1, me: isMe))
            }
            messagesByChannel[cid] = list

        case .reactionRemove(let cid, let mid, let uid, let emojiName, let emojiID):
            guard var list = messagesByChannel[cid],
                  let idx = list.firstIndex(where: { $0.id == mid }),
                  let rIdx = list[idx].reactions.firstIndex(where: { $0.emojiName == emojiName && $0.emojiID == emojiID })
            else { return }
            let isMe = uid == currentUser.id
            if isMe { list[idx].reactions[rIdx].me = false }
            list[idx].reactions[rIdx].count = max(0, list[idx].reactions[rIdx].count &- 1)
            if list[idx].reactions[rIdx].count == 0 { list[idx].reactions.remove(at: rIdx) }
            messagesByChannel[cid] = list

        case .voiceStateUpdate(let vs):
            guard let gid = vs.guildID else { return }
            var states = voiceStatesByGuild[gid] ?? []
            states.removeAll { $0.userID == vs.userID }
            if vs.channelID.isValid { states.append(vs) }
            voiceStatesByGuild[gid] = states

        case .channelCreate(let ch):
            if let gid = ch.guildID {
                var list = channelsByGuild[gid] ?? []
                if !list.contains(where: { $0.id == ch.id }) { list.append(ch) }
                channelsByGuild[gid] = list
            } else if ch.kind.isDM {
                if !privateChannels.contains(where: { $0.id == ch.id }) { privateChannels.insert(ch, at: 0) }
            }

        case .channelDelete(let cid):
            for gid in Array(channelsByGuild.keys) {
                if var list = channelsByGuild[gid] {
                    list.removeAll { $0.id == cid }
                    channelsByGuild[gid] = list
                }
            }
            privateChannels.removeAll { $0.id == cid }
        }
    }

    // MARK: - Local State Helpers

    private func applyLocalMessageEdit(channelID: ChannelID, messageID: MessageID, newContent: String) {
        guard var list = messagesByChannel[channelID],
              let idx = list.firstIndex(where: { $0.id == messageID })
        else { return }
        list[idx].content = newContent
        list[idx].editedTimestampText = SmallUTF8(formatCurrentClockISO())
        messagesByChannel[channelID] = list
    }

    private func refreshLocalPins(for channelID: ChannelID) {
        pinnedMessages = (messagesByChannel[channelID] ?? []).filter { $0.isPinned }
    }

    private func clearChannelUnread(_ channelID: ChannelID) {
        if let gid = selectedGuildID, var list = channelsByGuild[gid],
           let idx = list.firstIndex(where: { $0.id == channelID })
        {
            list[idx].unreadCount = 0
            list[idx].mentionCount = 0
            channelsByGuild[gid] = list
        }
        if let idx = privateChannels.firstIndex(where: { $0.id == channelID }) {
            privateChannels[idx].unreadCount = 0
            privateChannels[idx].mentionCount = 0
        }
    }

    private func incrementUnread(channelID: ChannelID) {
        for gid in Array(channelsByGuild.keys) {
            if var list = channelsByGuild[gid], let idx = list.firstIndex(where: { $0.id == channelID }) {
                list[idx].unreadCount &+= 1
                channelsByGuild[gid] = list
                return
            }
        }
        if let idx = privateChannels.firstIndex(where: { $0.id == channelID }) {
            privateChannels[idx].unreadCount &+= 1
        }
    }

    private func trimWhitespace(_ s: String) -> String {
        let sp = s.utf8Span.span
        var lo = 0
        var hi = sp.count
        while lo < hi && (sp[lo] == 0x20 || sp[lo] == 0x0A || sp[lo] == 0x0D || sp[lo] == 0x09) { lo &+= 1 }
        while hi > lo && (sp[hi &- 1] == 0x20 || sp[hi &- 1] == 0x0A || sp[hi &- 1] == 0x0D || sp[hi &- 1] == 0x09) { hi &-= 1 }
        let bytes = [UInt8](capacity: hi &- lo) { out in
            for i in lo..<hi { out.append(sp[i]) }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func formatCurrentClockISO() -> String {
        let secs = HTTPSClient.wallTimeSeconds()
        let daySec = Int(((secs % 86400) + 86400) % 86400)
        let hh = daySec / 3600
        let mm = (daySec % 3600) / 60
        let hStr = hh < 10 ? "0\(hh)" : "\(hh)"
        let mStr = mm < 10 ? "0\(mm)" : "\(mm)"
        return "2026-12-30T\(hStr):\(mStr):00Z"
    }
}
