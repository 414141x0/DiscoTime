// SideDrawersView.swift — Collapsible Right Member List (role-hoisted + presence),
// Pinned Messages Drawer, SIMD Search Drawer, Quick Switcher (⌘K), and User Profile Inspector.

public import DiscoCore
import Loom
public import LoomViews
import VectorSymbols

// MARK: - Right-Hand Contextual Drawer (Members / Pins / Search)

/// Right-hand contextual sidebar showing role-grouped Members, Pinned Messages, or live Search results.
struct DiscoRightDrawerView: View {
    let store: DiscoStore
    @Environment({ $0.colorScheme }) private var colorScheme

    var body: AnyView {
        let isDark = colorScheme == .dark
        let bg = isDark ? Color(0x1E1F22) : Color(0xF2F3F5)

        return AnyView(VStack(spacing: 0) {
            switch store.rightDrawer {
            case .none:
                EmptyView()
            case .members:
                membersDrawer(isDark: isDark)
            case .pins:
                pinsDrawer(isDark: isDark)
            case .search:
                searchDrawer(isDark: isDark)
            case .threads:
                threadsDrawer(isDark: isDark)
            }
        }
        .frame(width: 252)
        .background(bg))
    }

    // MARK: Members Drawer

    private func membersDrawer(isDark: Bool) -> AnyView {
        let guild = store.activeGuild
        let members: [DiscordGuildMember]
        if let g = guild {
            members = store.membersByGuild[g.id] ?? []
        } else {
            members = []
        }

        // Partition members into hoisted roles (online/idle/dnd) and Offline
        var onlineUsers: [(user: DiscordUser, roleName: String, roleColor: UInt32)] = []
        var offlineUsers: [DiscordUser] = []

        if let g = guild {
            for m in members {
                guard let u = store.users[m.userID] else { continue }
                if u.presence == .offline {
                    offlineUsers.append(u)
                } else {
                    var bestRole = "ONLINE"
                    var bestPos = -1
                    var bestColor: UInt32 = 0
                    for rid in m.roleIDs {
                        if let r = g.roles.first(where: { $0.id == rid }) {
                            if r.color != 0 && r.position >= bestPos { bestColor = r.color }
                            if r.isHoisted && r.position >= bestPos {
                                bestPos = r.position
                                bestRole = r.name.string
                            }
                        }
                    }
                    onlineUsers.append((u, bestRole, bestColor))
                }
            }
        } else if let dm = store.activeChannel {
            for uid in dm.recipientIDs {
                if let u = store.users[uid] {
                    if u.presence == .offline { offlineUsers.append(u) }
                    else { onlineUsers.append((u, "PARTICIPANTS", 0)) }
                }
            }
            onlineUsers.append((store.currentUser, "PARTICIPANTS", 0))
        }

        // Distinct role group headers in order
        var groupNames: [String] = []
        for item in onlineUsers {
            if !groupNames.contains(item.roleName) { groupNames.append(item.roleName) }
        }

        return AnyView(VStack(spacing: 0) {
            HStack {
                Text("Members")
                    .font(TextLook(14, Typeface(weight: 700)))
                Spacer()
                Text("\(onlineUsers.count + offlineUsers.count)")
                    .font(.caption)
                    .monospacedDigit()
                    .secondary()
                Button("Close", symbol: .cross) { store.rightDrawer = .none }
                    .titles(false)
                    .buttonStyle(.borderless)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(groupNames, id: \.self) { group in
                        let bucket = onlineUsers.filter { $0.roleName == group }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(group) — \(bucket.count)")
                                .font(TextLook(11, Typeface(weight: 700)))
                                .secondary()
                                .padding(.horizontal, 10)
                                .padding(.top, 6)

                            ForEach(0..<bucket.count, id: \.self) { idx in
                                let entry = bucket[idx]
                                memberRow(user: entry.user, roleColorHex: entry.roleColor, dimmed: false, isDark: isDark)
                            }
                        }
                    }

                    if !offlineUsers.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("OFFLINE — \(offlineUsers.count)")
                                .font(TextLook(11, Typeface(weight: 700)))
                                .secondary()
                                .padding(.horizontal, 10)
                                .padding(.top, 6)

                            ForEach(offlineUsers) { u in
                                memberRow(user: u, roleColorHex: 0, dimmed: true, isDark: isDark)
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
        })
    }

    private func memberRow(user: DiscordUser, roleColorHex: UInt32, dimmed: Bool, isDark: Bool) -> AnyView {
        let nameColor: Color = roleColorHex != 0
            ? Color(roleColorHex)
            : (dimmed ? Color(0x80848E) : (isDark ? Color(0xDBDEE1) : Color(0x313338)))

        return AnyView(Button(user.displayName, action: { store.inspectedUser = user }) {
            HStack(spacing: 10) {
                DiscoAvatarView(user: user, store: store, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(user.displayName)
                            .font(TextLook(13.5, Typeface(weight: 600)))
                            .foregroundStyle(nameColor)
                            .lineLimit(1)
                        if user.isBot {
                            Text("APP")
                                .font(TextLook(9, Typeface(weight: 700)))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color(0x5865F2), radius: 3)
                        }
                    }
                    if let line = user.activity?.displayLine, !line.isEmpty, !dimmed {
                        Text(line)
                            .font(.caption)
                            .secondary()
                            .lineLimit(1)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
        }
        .buttonStyle(.bare))
    }

    // MARK: Pinned Messages Drawer

    private func pinsDrawer(isDark: Bool) -> AnyView {
        let pins = store.pinnedMessages
        return AnyView(VStack(spacing: 0) {
            HStack {
                Image(.pin).symbolStyle(.symbol(14).color(Color(0xF0B232)))
                Text("Pinned Messages").font(TextLook(14, Typeface(weight: 700)))
                Spacer()
                Button("Close", symbol: .cross) { store.rightDrawer = .none }
                    .titles(false)
                    .buttonStyle(.borderless)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            Divider()

            if pins.isEmpty {
                VStack(spacing: 8) {
                    Image(.pin).symbolStyle(.symbol(26).color(Color(0x80848E)))
                    Text("No pinned messages yet").font(.body).secondary()
                }
                .padding(24)
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(pins) { msg in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    DiscoAvatarView(user: msg.author, store: store, size: 22, showPresence: false)
                                    Text(msg.author.displayName).font(TextLook(13, Typeface(weight: 650)))
                                    Spacer()
                                    Text(msg.shortClockLabel).font(.caption).secondary()
                                }
                                Text(msg.content)
                                    .font(TextLook(13))
                                    .lineLimit(5)
                                HStack {
                                    Button("Copy", symbol: .copy) {
                                        store.copyToClipboard(msg.content, feedback: "Copied pinned message")
                                    }
                                    .buttonStyle(.borderless)
                                    .font(.caption)
                                    Spacer()
                                    Button("Unpin") { store.togglePin(msg) }
                                        .buttonStyle(.borderless)
                                        .font(.caption)
                                }
                            }
                            .padding(10)
                            .background(isDark ? Color(0x2B2D31) : Color(0xFFFFFF), radius: 10)
                            .border(Color(0x80848E).opacity(0.20), width: 1, radius: 10)
                        }
                    }
                    .padding(10)
                }
            }
        })
    }

    // MARK: SIMD Search Drawer

    private func searchDrawer(isDark: Bool) -> AnyView {
        let query = store.searchQuery
        let qSpan = query.utf8Span.span
        var hits: [DiscordMessage] = []
        if !query.isEmpty {
            let scopeChannelIDs: [ChannelID]
            if let gid = store.selectedGuildID, !store.isShowingHomeDMs {
                scopeChannelIDs = (store.channelsByGuild[gid] ?? []).map { $0.id }
            } else if let cid = store.selectedChannelID {
                scopeChannelIDs = [cid]
            } else {
                scopeChannelIDs = []
            }
            for cid in scopeChannelIDs {
                for m in store.messagesByChannel[cid] ?? [] {
                    if spanContainsCaseInsensitiveASCII(m.content.utf8Span.span, qSpan)
                        || spanContainsCaseInsensitiveASCII(m.author.displayName.utf8Span.span, qSpan)
                    {
                        hits.append(m)
                    }
                }
            }
        }

        return AnyView(VStack(spacing: 0) {
            HStack {
                Text("Search").font(TextLook(14, Typeface(weight: 700)))
                Spacer()
                Button("Close", symbol: .cross) { store.rightDrawer = .none }
                    .titles(false)
                    .buttonStyle(.borderless)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            Divider()

            SearchField("Search messages…", text: store.$searchQuery)
                .padding(10)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if query.isEmpty {
                        Text("Type a keyword or username to filter messages across this server.")
                            .font(.caption)
                            .secondary()
                            .padding(12)
                    } else if hits.isEmpty {
                        Text("No matches for \"\(query)\".")
                            .font(.caption)
                            .secondary()
                            .padding(12)
                    } else {
                        Text("\(hits.count) results")
                            .font(.caption)
                            .fontWeight(650)
                            .secondary()
                            .padding(.horizontal, 4)

                        ForEach(hits) { msg in
                            Button(msg.author.displayName, action: { store.selectChannel(msg.channelID) }) {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(msg.author.displayName).font(TextLook(12.5, Typeface(weight: 650)))
                                        Spacer()
                                        Text(msg.shortClockLabel).font(.caption).secondary()
                                    }
                                    Text(msg.content).font(.caption).lineLimit(3)
                                }
                                .padding(10)
                                .background(isDark ? Color(0x2B2D31) : Color(0xFFFFFF), radius: 8)
                            }
                            .buttonStyle(.bare)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
        })
    }

    private func threadsDrawer(isDark: Bool) -> AnyView {
        let threads = store.activeGuildChannels.filter { $0.kind.isThread }
        return AnyView(VStack(spacing: 0) {
            HStack {
                Text("Threads").font(TextLook(14, Typeface(weight: 700)))
                Spacer()
                Button("Close", symbol: .cross) { store.rightDrawer = .none }
                    .titles(false)
                    .buttonStyle(.borderless)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(threads) { th in
                        Button(th.name) { store.selectChannel(th.id) }
                            .buttonStyle(.borderless)
                    }
                }
                .padding(12)
            }
        })
    }
}

// MARK: - Quick Switcher Sheet (⌘K)

struct QuickSwitcherSheetView: View {
    let store: DiscoStore

    private struct SwitchItem: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let symbol: Symbol
        let action: () -> Void
    }

    var body: AnyView {
        let q = store.quickSwitcherQuery
        let qSpan = q.utf8Span.span

        var items: [SwitchItem] = []
        for g in store.guilds {
            for ch in store.channelsByGuild[g.id] ?? [] where ch.kind != .guildCategory {
                if q.isEmpty
                    || spanContainsCaseInsensitiveASCII(ch.name.utf8Span.span, qSpan)
                    || spanContainsCaseInsensitiveASCII(g.name.utf8Span.span, qSpan)
                {
                    let sym: Symbol = ch.kind.isVoiceLike ? .speaker : (ch.kind.isThread ? .chat : .tag)
                    items.append(SwitchItem(
                        id: "ch-\(ch.id.description)",
                        title: ch.kind.isVoiceLike ? ch.name : "#\(ch.name)",
                        subtitle: g.name,
                        symbol: sym,
                        action: {
                            store.isShowingHomeDMs = false
                            store.selectedGuildID = g.id
                            if ch.kind.isVoiceLike { store.joinVoiceChannel(ch) }
                            else { store.selectChannel(ch.id) }
                            store.showQuickSwitcher = false
                            store.quickSwitcherQuery = ""
                        }
                    ))
                }
            }
        }
        for dm in store.privateChannels {
            let title = store.dmTitle(for: dm)
            if q.isEmpty || spanContainsCaseInsensitiveASCII(title.utf8Span.span, qSpan) {
                items.append(SwitchItem(
                    id: "dm-\(dm.id.description)",
                    title: "@\(title)",
                    subtitle: "Direct Message",
                    symbol: .person,
                    action: {
                        store.isShowingHomeDMs = true
                        store.selectChannel(dm.id)
                        store.showQuickSwitcher = false
                        store.quickSwitcherQuery = ""
                    }
                ))
            }
        }

        return AnyView(VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Quick Switcher").font(.heading)
                Spacer()
                Button("Close") { store.showQuickSwitcher = false }
                    .buttonStyle(.borderless)
            }

            SearchField("Where would you like to go?", text: store.$quickSwitcherQuery)

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(Array(items.prefix(14))) { item in
                        Button(item.title, action: item.action) {
                            HStack(spacing: 10) {
                                Image(item.symbol).symbolStyle(.symbol(14).color(store.accentColor))
                                Text(item.title).font(TextLook(14, Typeface(weight: 600)))
                                Spacer()
                                Text(item.subtitle).font(.caption).secondary()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                        }
                        .buttonStyle(.bare)
                    }
                }
            }
            .frame(height: 280)
        }
        .frame(width: 460))
    }
}

// MARK: - User Profile Inspector Sheet

struct UserProfileSheetView: View {
    let user: DiscordUser
    let store: DiscoStore

    var body: AnyView {
        let roleBadges: [DiscordRole]
        if let guild = store.activeGuild,
           let member = (store.membersByGuild[guild.id] ?? []).first(where: { $0.userID == user.id })
        {
            roleBadges = guild.roles.filter { member.roleIDs.contains($0.id) }
        } else {
            roleBadges = []
        }

        return AnyView(VStack(alignment: .leading, spacing: 14) {
            // Accent Banner Strip
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(user.fallbackColorHex))
                .frame(height: 68)

            HStack(alignment: .center, spacing: 12) {
                DiscoAvatarView(user: user, store: store, size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(user.displayName).font(.heading).fontWeight(700)
                        if user.isBot {
                            Text("APP")
                                .font(TextLook(10, Typeface(weight: 700)))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color(0x5865F2), radius: 4)
                        }
                    }
                    Text("\(user.handle) • \(user.presence.description)")
                        .font(.caption)
                        .secondary()
                }
                Spacer()
                Button("Done") { store.inspectedUser = nil }
                    .buttonStyle(.borderless)
            }

            if !user.bio.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("ABOUT ME").font(TextLook(11, Typeface(weight: 700))).secondary()
                    Text(user.bio).font(.body)
                }
            }

            if let act = user.activity, !act.displayLine.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("ACTIVITY").font(TextLook(11, Typeface(weight: 700))).secondary()
                    Text(act.displayLine).font(.body)
                }
            }

            if !roleBadges.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("ROLES").font(TextLook(11, Typeface(weight: 700))).secondary()
                    Flow(spacing: 6) {
                        ForEach(roleBadges) { r in
                            HStack(spacing: 5) {
                                Circle().fill(Color(r.color == 0 ? 0x80848E : r.color)).frame(width: 8, height: 8)
                                Text(r.name.string).font(.caption).fontWeight(600)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .glass(.hollow, radius: 10)
                        }
                    }
                }
            }

            Divider()

            HStack {
                if user.id != store.currentUser.id {
                    Button("Send Direct Message", symbol: .chat) {
                        store.openDM(with: user)
                    }
                    .buttonStyle(.prominent)
                }
                Button("Copy User ID", symbol: .copy) {
                    store.copyToClipboard(user.id.description, feedback: "Copied Snowflake ID")
                }
                .buttonStyle(.borderless)
                Spacer()
            }
        }
        .frame(width: 400))
    }
}
