// The servers and channels, and who I am.

import DiscoCore
import Loom
import LoomMedia
import LoomViews
import VectorSymbols

/// Somebody's picture, or their first letters for as long as it isn't there.
struct Avatar: View {
    let user: DiscordUser, store: DiscoStore
    var size: Float = 36, showsPresence = false, ground = Color.clear

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if !user.avatarURL.isEmpty, let photo = store.media.photo(user.avatarURL)?.photo {
                MovingImage(photo, label: user.displayName, plays: false).frame(width: size, height: size).cornerRadius(size / 2)
            } else {
                ZStack {
                    Circle().fill(Color(user.colorHex)).frame(width: size, height: size)
                    Text(user.initials).font(TextLook(size * 0.38, Typeface(weight: 700))).foregroundStyle(Color.white)
                }
            }
            if showsPresence {
                Circle().fill(Color(user.presence.colorHex)).frame(width: size * 0.3, height: size * 0.3).padding(2).background(ground, radius: size * 0.15 + 2)
                    .accessibilityLabel(user.presence.description)
            }
        }
        .frame(width: size, height: size)
    }
}

/// How often something calls for me.
struct Calls: View {
    let count: Int
    var body: some View {
        if count > 0 {
            Text(count > 99 ? "99+" : "\(count)").font(TextLook(10, Typeface(weight: 700))).foregroundStyle(Color.white)
                .padding(.horizontal, 5).padding(.vertical, 1).background(Grounds.danger, radius: 8)
        }
    }
}

struct ServerRail: View {
    let store: DiscoStore
    @Environment({ $0.colorScheme }) private var scheme
    private var grounds: Grounds { Grounds(isDark: scheme == .dark) }

    var body: some View {
        let inFolders = Set(store.workspace.folders.flatMap { $0.guildIDs })
        VStack(spacing: 8) {
            place("Direct Messages", isHere: store.guildID == nil, news: store.workspace.news(in: nil), action: { store.select(nil) }) { isHere in
                tile(isHere, store.accent) { Image(.chat).symbolStyle(.symbol(19)) }
            }
            ScrollView("Servers") {
                VStack(spacing: 8) {
                    ForEach(store.workspace.guilds.filter { !inFolders.contains($0.id) }) { server($0) }
                    ForEach(store.workspace.folders) { folder($0) }
                }
                .padding(.vertical, 4)
            }
            Button("Go To", symbol: .search) { store.showsSwitcher = true }.titles(false).buttonStyle(.borderless).keyboardShortcut(.command("k")).help("Go To (⌘K)")
            Button("Settings", symbol: .gear) { store.showsSettings = true }.titles(false).buttonStyle(.borderless).keyboardShortcut(.command(",")).help("Settings (⌘,)")
        }
        .padding(.vertical, 12)
        .frame(width: 68)
        .background(grounds.rail)
    }
    private func tile(_ isHere: Bool, _ color: Color, @ViewBuilder _ what: () -> some View) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: isHere ? 14 : 22).fill(isHere ? color : grounds.raised).frame(width: 44, height: 44)
            what()
        }
        .foregroundStyle(isHere ? Color.white : grounds.strong)
        .animation(.snappy)
    }
    private func server(_ g: DiscordGuild) -> some View {
        place(g.name, isHere: store.guildID == g.id, news: store.workspace.news(in: g.id), action: { store.select(g.id) }) { isHere in
            if !g.iconURL.isEmpty, let photo = store.media.photo(g.iconURL)?.photo {
                MovingImage(photo, label: g.name, plays: isHere && store.playsAnimations).frame(width: 44, height: 44).cornerRadius(isHere ? 14 : 22)
            } else { tile(isHere, Color(g.colorHex)) { Text(g.acronym).font(TextLook(14, Typeface(weight: 700))) } }
        }
    }
    private func folder(_ f: DiscordGuildFolder) -> some View {
        let isClosed = store.closed.contains(f.id.rawValue), all = f.guildIDs.compactMap { store.workspace.guild($0) }
        return VStack(spacing: 6) {
            Button(f.name.isEmpty ? "Folder" : f.name, action: { store.toggle(f.id.rawValue) }) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14).fill(Color(f.color).opacity(0.25)).frame(width: 44, height: 36)
                    Image(.folder).symbolStyle(.symbol(17)).foregroundStyle(grounds.strong)
                }
            }
            .buttonStyle(.bare).help(f.name)
            if !isClosed { ForEach(all) { server($0) } }
        }
    }
    /// A place somebody can go to, with a mark at its side if there is something new.
    private func place(_ title: String, isHere: Bool, news: (isUnread: Bool, calls: Int), action: @escaping () -> Void, @ViewBuilder icon: (Bool) -> some View) -> some View {
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2).fill(isHere || news.isUnread ? grounds.strong : Color.clear).frame(width: 4, height: isHere ? 30 : 9).animation(.snappy)
            Spacer()
            Button(news.isUnread ? "\(title), unread" : title, action: action) {
                ZStack(alignment: .bottomTrailing) { icon(isHere); Calls(count: news.calls) }
            }
            .buttonStyle(.bare).help(title)
            Spacer()
        }
        .frame(width: 68)
    }
}

struct ChannelSidebar: View {
    let store: DiscoStore
    @Environment({ $0.colorScheme }) private var scheme
    private var grounds: Grounds { Grounds(isDark: scheme == .dark) }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.guild?.name ?? "Direct Messages").font(.heading).lineLimit(1)
                ConnectionLine(store: store)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 11)
            Divider()
            ScrollView("Channels") {
                VStack(alignment: .leading, spacing: 2) {
                    if let g = store.guildID { ForEach(store.workspace.sections(of: g)) { section($0) } } else {
                        ForEach(store.workspace.conversations) { conversation($0) }
                        if store.workspace.conversations.isEmpty {
                            Text(store.session.authKind == .bot && !store.isDemo ? "Bots see a conversation here when somebody writes to them." : "No conversations yet.").secondary().padding(10)
                        }
                    }
                }
                .padding(8)
            }
            Divider()
            mine
        }
        .background(grounds.side)
    }

    @ViewBuilder private func section(_ s: DiscordWorkspace.Section) -> some View {
        let isClosed = s.category.map { store.closed.contains($0.id.rawValue) } ?? false
        if let c = s.category {
            Button(c.name, action: { store.toggle(c.id.rawValue) }) {
                HStack(spacing: 5) {
                    Image(isClosed ? .chevronForward : .chevronDown).symbolStyle(.symbol(9).bold)
                    Text(c.name).font(TextLook(11, Typeface(weight: 700))).lineLimit(1)
                    Spacer()
                }
                .foregroundStyle(grounds.quiet).padding(.horizontal, 6).padding(.top, 12).padding(.bottom, 3)
            }
            .buttonStyle(.bare)
        }
        // What is new, and where somebody is, isn't hidden.
        ForEach(s.channels.filter { !isClosed || $0.id == store.channelID || store.workspace.news(in: $0.id).isUnread }) { c in
            row(c)
            ForEach(store.workspace.threads(of: c.id)) { t in row(t).padding(.leading, 18) }
            ForEach(store.workspace.voices(in: c), id: { $0.userID }) { voice($0, c) }
        }
    }
    private func symbol(_ k: DiscordChannel.Kind) -> Symbol {
        switch k {
        case .voice: .speaker
        case .stage: .microphone
        case .announcement: .bell
        case .forum, .media: .list
        case .thread, .privateThread, .announcementThread: .chat
        default: .chat
        }
    }
    private func row(_ c: DiscordChannel) -> some View {
        line(c, name: c.name) {
            if c.kind == .text { Text("#").font(TextLook(16, Typeface(weight: 500))).frame(width: 18) } else { Image(symbol(c.kind)).symbolStyle(.symbol(14)).frame(width: 18) }
        }
    }
    private func conversation(_ c: DiscordChannel) -> some View {
        line(c, name: store.workspace.title(of: c)) {
            if c.kind == .group { Image(.people).symbolStyle(.symbol(16)).frame(width: 28, height: 28) } else if let id = c.recipientIDs.first {
                Avatar(user: store.workspace.user(id), store: store, size: 28, showsPresence: true, ground: grounds.side)
            }
        }
    }
    private func line(_ c: DiscordChannel, name: String, @ViewBuilder icon: () -> some View) -> some View {
        let isHere = store.channelID == c.id, news = store.workspace.news(in: c.id)
        return Button(news.isUnread ? "\(name), unread" : name, action: { store.open(c.id) }) {
            HStack(spacing: 8) {
                icon()
                Text(name).font(TextLook(14, Typeface(weight: isHere || news.isUnread ? 650 : 450))).lineLimit(1)
                Spacer()
                Calls(count: news.calls)
            }
            .foregroundStyle(isHere || news.isUnread ? grounds.strong : grounds.quiet)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(isHere ? store.accent.opacity(0.2) : Color.clear, radius: 8)
        }
        .buttonStyle(.bare)
    }
    private func voice(_ v: DiscordVoiceState, _ c: DiscordChannel) -> some View {
        Button(store.workspace.name(of: v.userID, in: c.guildID), action: { store.profile = v.userID }) {
            HStack(spacing: 7) {
                Avatar(user: store.workspace.user(v.userID), store: store, size: 20)
                Text(store.workspace.name(of: v.userID, in: c.guildID)).lineLimit(1)
                Spacer()
                if v.isStreaming { Image(.window, label: "Shows their screen").symbolStyle(.symbol(12)) }
                if v.isDeafened { Image(.speakerOff, label: "Hears nothing").symbolStyle(.symbol(12)) } else if v.isMuted { Image(.minusCircle, label: "Muted").symbolStyle(.symbol(12)) }
            }
            .foregroundStyle(grounds.quiet).padding(.leading, 34).padding(.trailing, 8).padding(.vertical, 3)
        }
        .buttonStyle(.bare)
    }

    /// Who I am, or how to become somebody.
    @ViewBuilder private var mine: some View {
        if store.isDemo {
            VStack(alignment: .leading, spacing: 8) {
                Text("This is a demo. Nobody here is real.").font(.caption).foregroundStyle(grounds.quiet)
                Button("Sign In", symbol: .key) { store.showsSignIn = true }.buttonStyle(.prominent)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        } else if let me = store.workspace.me {
            HStack(spacing: 9) {
                Avatar(user: me, store: store, size: 32, showsPresence: true, ground: grounds.side)
                VStack(alignment: .leading, spacing: 1) {
                    Text(me.displayName).font(TextLook(13, Typeface(weight: 650))).lineLimit(1)
                    Text(me.handle).font(.caption).foregroundStyle(grounds.quiet).lineLimit(1)
                }
                Spacer()
                Menu("Status", symbol: .chevronUpDown) {
                    ForEach([PresenceStatus.online, .idle, .dnd, .invisible], id: { $0 }) { s in Button(s.description) { store.set(s) } }
                    Divider()
                    Button("Sign Out", role: .destructive) { store.signOut() }
                }
                .titles(false).buttonStyle(.borderless)
            }
            .padding(10)
        } else { ProgressView("Connecting…").padding(12) }
    }
}

/// How it is with the connection.
private struct ConnectionLine: View {
    let store: DiscoStore
    var body: some View {
        let (color, text): (UInt32, String) = switch store.connection {
        case .offline: (0x80848E, store.isDemo ? "Demo" : "Not connected")
        case .connecting: (0xF0B232, "Connecting…")
        case .online(let ms): (0x23A55A, ms.map { "Connected, \($0) ms" } ?? "Connected")
        case .lost: (0xF0B232, "Connecting again…")
        case .refused: (0xF23F43, "Not connected")
        }
        HStack(spacing: 6) {
            Circle().fill(Color(color)).frame(width: 7, height: 7)
            Text(text).font(.caption).secondary().lineLimit(1)
        }
    }
}
