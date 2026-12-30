// ChannelSidebarView.swift — 252px Server Channel Tree (collapsible categories, # text, announcements,
// active threads, voice channels with live participants), Direct Messages list, and Bottom User Dock.

public import DiscoCore
import Loom
public import LoomViews
import VectorSymbols

/// Shared reusable circular user avatar with optional live presence badge.
struct DiscoAvatarView: View {
    let user: DiscordUser
    let store: DiscoStore
    var size: Float = 36
    var showPresence: Bool = true

    var body: AnyView {
        let asset = user.avatarURL.isEmpty ? nil : store.remoteAsset(for: user.avatarURL)
        let dotSize: Float = max(9, size * 0.30)

        return AnyView(ZStack(alignment: .bottomTrailing) {
            if let asset {
                Image(asset.firstFrame, label: user.displayName)
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .cornerRadius(size / 2)
            } else {
                ZStack {
                    Circle()
                        .fill(Color(user.fallbackColorHex))
                        .frame(width: size, height: size)
                    Text(user.initials)
                        .font(TextLook(size * 0.38, Typeface(weight: 700)))
                        .foregroundStyle(Color.white)
                }
                .frame(width: size, height: size)
            }

            if showPresence {
                Circle()
                    .fill(Color(user.presence.colorHex))
                    .frame(width: dotSize, height: dotSize)
                    .border(Color(0x1E1F22), width: 2, radius: dotSize / 2)
            }
        }
        .frame(width: size, height: size))
    }
}

/// 252px Channel & DM Navigation Sidebar paired with the classic bottom-left Voice & User Presence Dock.
struct ChannelSidebarView: View {
    let store: DiscoStore
    @Environment({ $0.colorScheme }) private var colorScheme

    var body: AnyView {
        let isDark = colorScheme == .dark
        let sidebarBg = isDark ? Color(0x1E1F22) : Color(0xF2F3F5)
        let dockBg = isDark ? Color(0x18191C) : Color(0xE8EAEE)

        return AnyView(VStack(spacing: 0) {
            if store.isShowingHomeDMs {
                dmHeader(isDark: isDark)
                Divider()
                dmListBody(isDark: isDark)
            } else if let guild = store.activeGuild {
                guildHeader(guild, isDark: isDark)
                Divider()
                guildChannelTree(guild: guild, isDark: isDark)
            } else {
                VStack(spacing: 8) {
                    Text("No Server Selected").font(.heading)
                    Button("Connect Live Discord") { store.showConnectSheet = true }
                        .buttonStyle(.prominent)
                }
                .padding(20)
                Spacer()
            }

            // Active Voice Connected Strip
            if let vcid = store.activeVoiceChannelID,
               let vgid = store.activeVoiceGuildID,
               let vch = (store.channelsByGuild[vgid] ?? []).first(where: { $0.id == vcid })
            {
                voiceConnectedBar(channel: vch, isDark: isDark)
            }

            Divider()
            userPresenceDock(bg: dockBg, isDark: isDark)
        }
        .frame(width: 256)
        .background(sidebarBg))
    }

    // MARK: - Guild Header & Channel Tree

    private func guildHeader(_ guild: DiscordGuild, isDark: Bool) -> AnyView {
        AnyView(HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(guild.name)
                    .font(TextLook(15, Typeface(weight: 700)))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Circle()
                        .fill(store.isLiveConnected ? Color(0x23A55A) : store.accentColor)
                        .frame(width: 7, height: 7)
                    Text(store.gatewayState.statusLabel)
                        .font(.caption)
                        .secondary()
                        .lineLimit(1)
                }
            }
            Spacer()
            Button("Switch", symbol: .search) {
                store.showQuickSwitcher = true
            }
            .titles(false)
            .buttonStyle(.borderless)
            .help("Quick Switcher (⌘K)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12))
    }

    private func guildChannelTree(guild: DiscordGuild, isDark: Bool) -> AnyView {
        let all = store.activeGuildChannels
        let categories = all.filter { $0.kind == .guildCategory }
        let uncategorized = all.filter { $0.kind != .guildCategory && $0.parentID == nil && !$0.kind.isThread }
        let threads = all.filter { $0.kind.isThread }
        let voiceStates = store.voiceStatesByGuild[guild.id] ?? []

        return AnyView(ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(uncategorized) { ch in
                    channelRowWithExtras(ch, threads: threads, voiceStates: voiceStates, isDark: isDark)
                }

                ForEach(categories) { cat in
                    let collapsed = store.collapsedCategoryIDs.contains(cat.id)
                    let children = all.filter { $0.parentID == cat.id && !$0.kind.isThread }

                    VStack(alignment: .leading, spacing: 2) {
                        Button(cat.name, action: { store.toggleCategory(cat.id) }) {
                            HStack(spacing: 4) {
                                Image(collapsed ? .chevronForward : .chevronDown)
                                    .symbolStyle(.symbol(10).bold)
                                Text(cat.name)
                                    .font(TextLook(11, Typeface(weight: 700)))
                                    .secondary()
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .padding(.top, 12)
                            .padding(.bottom, 4)
                        }
                        .buttonStyle(.bare)

                        if !collapsed {
                            ForEach(children) { ch in
                                channelRowWithExtras(ch, threads: threads, voiceStates: voiceStates, isDark: isDark)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        })
    }

    private func channelRowWithExtras(
        _ ch: DiscordChannel,
        threads: [DiscordChannel],
        voiceStates: [DiscordVoiceState],
        isDark: Bool
    ) -> AnyView {
        let active = !store.isShowingHomeDMs && store.selectedChannelID == ch.id
        let isVoiceActive = store.activeVoiceChannelID == ch.id
        let childThreads = threads.filter { $0.parentID == ch.id }
        let participants = ch.kind.isVoiceLike ? voiceStates.filter { $0.channelID == ch.id } : []

        return AnyView(VStack(alignment: .leading, spacing: 2) {
            Button(ch.name, action: {
                if ch.kind.isVoiceLike {
                    store.joinVoiceChannel(ch)
                } else {
                    store.selectChannel(ch.id)
                }
            }) {
                HStack(spacing: 8) {
                    channelIcon(ch.kind, active: active || isVoiceActive)
                    Text(ch.name)
                        .font(TextLook(14, Typeface(weight: (active || ch.unreadCount > 0) ? 650 : 450)))
                        .foregroundStyle(
                            (active || ch.unreadCount > 0 || isVoiceActive)
                                ? (isDark ? Color.white : Color(0x111214))
                                : (isDark ? Color(0x949BA4) : Color(0x5C5E66))
                        )
                        .lineLimit(1)

                    Spacer()

                    if ch.mentionCount > 0 {
                        Text("\(ch.mentionCount)")
                            .font(TextLook(10, Typeface(weight: 700)))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color(0xF23F43), radius: 7)
                    } else if ch.unreadCount > 0 {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 6, height: 6)
                    } else if !participants.isEmpty {
                        Text("\(participants.count)")
                            .font(.caption)
                            .monospacedDigit()
                            .secondary()
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    active ? (isDark ? Color(0x35373C) : Color(0xDFE2E8)) : Color.clear,
                    radius: 8
                )
            }
            .buttonStyle(.bare)

            // Active child threads indented under parent channel
            ForEach(childThreads) { th in
                let thActive = !store.isShowingHomeDMs && store.selectedChannelID == th.id
                Button(th.name, action: { store.selectChannel(th.id) }) {
                    HStack(spacing: 6) {
                        Text("└")
                            .font(.caption)
                            .secondary()
                        Image(.chat)
                            .symbolStyle(.symbol(12))
                            .foregroundStyle(thActive ? store.accentColor : Color(0x80848E))
                        Text(th.name)
                            .font(TextLook(13, Typeface(weight: thActive ? 600 : 450)))
                            .foregroundStyle(thActive ? (isDark ? Color.white : Color(0x111214)) : Color(0x949BA4))
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.leading, 22)
                    .padding(.trailing, 10)
                    .padding(.vertical, 5)
                    .background(thActive ? (isDark ? Color(0x35373C) : Color(0xDFE2E8)) : Color.clear, radius: 7)
                }
                .buttonStyle(.bare)
            }

            // Live voice participants nested under voice channels
            if !participants.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(participants) { vs in
                        if let u = store.users[vs.userID] {
                            Button(u.displayName, action: { store.inspectedUser = u }) {
                                HStack(spacing: 8) {
                                    DiscoAvatarView(user: u, store: store, size: 22, showPresence: false)
                                        .border(vs.isSpeaking ? Color(0x23A55A) : Color.clear, width: 2, radius: 11)
                                    Text(u.displayName)
                                        .font(TextLook(13, Typeface(weight: vs.isSpeaking ? 600 : 450)))
                                        .foregroundStyle(vs.isSpeaking ? Color(0x23A55A) : Color(0x949BA4))
                                        .lineLimit(1)
                                    Spacer()
                                    if vs.selfStream {
                                        Text("LIVE")
                                            .font(TextLook(9, Typeface(weight: 700)))
                                            .foregroundStyle(Color.white)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color(0xF23F43), radius: 4)
                                    }
                                    if vs.selfMute {
                                        Image(.speakerOff).symbolStyle(.symbol(12).color(Color(0xF23F43)))
                                    }
                                }
                                .padding(.leading, 28)
                                .padding(.trailing, 10)
                                .padding(.vertical, 3)
                            }
                            .buttonStyle(.bare)
                        }
                    }
                }
            }
        })
    }

    private func channelIcon(_ kind: DiscordChannelKind, active: Bool) -> AnyView {
        let tint = active ? Color(0xDBDEE1) : Color(0x80848E)
        switch kind {
        case .guildVoice, .guildStageVoice:
            return AnyView(Image(.speaker).symbolStyle(.symbol(14).color(tint)))
        case .guildAnnouncement:
            return AnyView(Image(.bell).symbolStyle(.symbol(14).color(tint)))
        case .guildForum, .guildMedia:
            return AnyView(Image(.grid).symbolStyle(.symbol(14).color(tint)))
        default:
            return AnyView(Text("#").font(TextLook(16, Typeface(weight: 600))).foregroundStyle(tint))
        }
    }

    // MARK: - Direct Messages View

    private func dmHeader(isDark: Bool) -> AnyView {
        AnyView(VStack(spacing: 8) {
            Button("Find or start a conversation", symbol: .search) {
                store.showQuickSwitcher = true
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10))
    }

    private func dmListBody(isDark: Bool) -> AnyView {
        let onlineFriends = store.users.values
            .filter { $0.id != store.currentUser.id && $0.presence != .offline }
            .sorted { $0.displayName < $1.displayName }

        return AnyView(ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if !onlineFriends.isEmpty {
                    Text("ONLINE NOW — \(onlineFriends.count)")
                        .font(TextLook(11, Typeface(weight: 700)))
                        .secondary()
                        .padding(.horizontal, 10)
                        .padding(.top, 8)

                    HStack(spacing: 8) {
                        ForEach(Array(onlineFriends.prefix(5))) { friend in
                            Button(friend.displayName, action: { store.openDM(with: friend) }) {
                                DiscoAvatarView(user: friend, store: store, size: 34)
                            }
                            .buttonStyle(.bare)
                            .help(friend.displayName)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 4)
                }

                Text("DIRECT MESSAGES")
                    .font(TextLook(11, Typeface(weight: 700)))
                    .secondary()
                    .padding(.horizontal, 10)
                    .padding(.top, 6)

                ForEach(store.privateChannels) { dm in
                    let active = store.isShowingHomeDMs && store.selectedChannelID == dm.id
                    let user = store.dmPrimaryUser(for: dm)
                    let title = store.dmTitle(for: dm)

                    Button(title, action: { store.selectChannel(dm.id) }) {
                        HStack(spacing: 10) {
                            if let user {
                                DiscoAvatarView(user: user, store: store, size: 32)
                            } else {
                                ZStack {
                                    Circle().fill(store.accentColor).frame(width: 32, height: 32)
                                    Image(.people).symbolStyle(.symbol(14).color(Color.white))
                                }
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(title)
                                    .font(TextLook(14, Typeface(weight: active ? 650 : 500)))
                                    .lineLimit(1)
                                if let line = user?.activity?.displayLine, !line.isEmpty {
                                    Text(line)
                                        .font(.caption)
                                        .secondary()
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            if dm.unreadCount > 0 {
                                Circle().fill(store.accentColor).frame(width: 7, height: 7)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(active ? (isDark ? Color(0x35373C) : Color(0xDFE2E8)) : Color.clear, radius: 8)
                    }
                    .buttonStyle(.bare)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        })
    }

    // MARK: - Voice Connected Strip & Bottom User Dock

    private func voiceConnectedBar(channel: DiscordChannel, isDark: Bool) -> AnyView {
        AnyView(HStack(spacing: 8) {
            Image(.waveform)
                .symbolStyle(.symbol(15).color(Color(0x23A55A)))
            VStack(alignment: .leading, spacing: 1) {
                Text("Voice Connected")
                    .font(TextLook(12, Typeface(weight: 700)))
                    .foregroundStyle(Color(0x23A55A))
                Text(channel.name)
                    .font(.caption)
                    .secondary()
                    .lineLimit(1)
            }
            Spacer()
            Button("Disconnect", symbol: .cross) {
                store.leaveVoiceChannel()
            }
            .titles(false)
            .buttonStyle(.borderless)
            .help("Disconnect from voice")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(isDark ? Color(0x14241B) : Color(0xDCEFE3)))
    }

    private func userPresenceDock(bg: Color, isDark: Bool) -> AnyView {
        let me = store.currentUser
        return AnyView(HStack(spacing: 8) {
            Menu(me.displayName) {
                Button("Online", symbol: .circleFilled) { store.setPresence(.online) }
                Button("Idle", symbol: .moon) { store.setPresence(.idle) }
                Button("Do Not Disturb", symbol: .minusCircle) { store.setPresence(.dnd) }
                Button("Invisible", symbol: .eyeOff) { store.setPresence(.invisible) }
                Divider()
                Button("Connect Live Discord", symbol: .bolt) { store.showConnectSheet = true }
                Button("View My Profile", symbol: .person) { store.inspectedUser = me }
            }
            .buttonStyle(.bare)
            .frame(width: 0, height: 0)

            Button(me.displayName, action: { store.inspectedUser = me }) {
                HStack(spacing: 8) {
                    DiscoAvatarView(user: me, store: store, size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(me.displayName)
                            .font(TextLook(13, Typeface(weight: 650)))
                            .lineLimit(1)
                        Text(me.presence.description)
                            .font(.caption)
                            .secondary()
                            .lineLimit(1)
                    }
                }
            }
            .buttonStyle(.bare)

            Spacer()

            Button(store.selfMuted ? "Unmute" : "Mute", symbol: .microphone) {
                store.toggleSelfMute()
            }
            .titles(false)
            .buttonStyle(.borderless)
            .foregroundStyle(store.selfMuted ? Color(0xF23F43) : (isDark ? Color(0xB5BAC1) : Color(0x4E5058)))
            .help(store.selfMuted ? "Unmute" : "Mute")

            Button(store.selfDeafened ? "Undeafen" : "Deafen", symbol: store.selfDeafened ? .speakerOff : .speaker) {
                store.toggleSelfDeaf()
            }
            .titles(false)
            .buttonStyle(.borderless)
            .foregroundStyle(store.selfDeafened ? Color(0xF23F43) : (isDark ? Color(0xB5BAC1) : Color(0x4E5058)))
            .help(store.selfDeafened ? "Undeafen" : "Deafen")

            Button("Settings", symbol: .gear) {
                store.showSettingsSheet = true
            }
            .titles(false)
            .buttonStyle(.borderless)
            .help("Appearance & Settings")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(bg))
    }
}
