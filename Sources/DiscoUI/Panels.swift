// What is beside the messages, and what comes over them.

import DiscoCore
import LocaleKit
import Loom
import LoomSystem
import LoomViews
import VectorSymbols

struct DrawerView: View {
    let store: DiscoStore
    @Environment({ $0.isNarrow }) private var isNarrow
    @Environment({ $0.colorScheme }) private var scheme
    private var grounds: Grounds { Grounds(isDark: scheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(store.drawer == .members ? "People" : store.drawer == .pins ? "Pinned Messages" : "Search").font(.heading)
                Spacer()
                Button("Close", symbol: .cross) { store.show(store.drawer, isOver: isNarrow) }.titles(false).buttonStyle(.borderless)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            Divider()
            switch store.drawer {
            case .members: people
            case .pins: messages(store.pins, nothing: store.isLoadingPins ? "Loading…" : store.pinsProblem.isEmpty ? "Nothing is pinned here." : store.pinsProblem)
            case .search:
                SearchField("Search", text: store.$search).padding(10)
                messages(store.found, nothing: store.search.isEmpty ? "Finds messages that are loaded here." : "No loaded message has that in it.")
            case .none: EmptyView()
            }
        }
    }
    private var people: some View {
        ScrollView("People") {
            VStack(alignment: .leading, spacing: 2) {
                if let c = store.channel {
                    ForEach(store.workspace.groups(in: c)) { g in
                        Text("\(g.title) — \(g.users.count)").font(TextLook(11, Typeface(weight: 700))).foregroundStyle(grounds.quiet).padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 4)
                        // A server can have very many, and nobody reads them all.
                        ForEach(g.users.prefix(200), id: { $0 }) { person($0, c) }
                        if g.users.count > 200 { Text("and \(g.users.count - 200) more").font(.caption).secondary().padding(8) }
                    }
                }
            }
            .padding(8)
        }
    }
    private func person(_ id: UserID, _ c: DiscordChannel) -> some View {
        let u = store.workspace.user(id), name = store.workspace.name(of: id, in: c.guildID), isAway = [.offline, .invisible].contains(u.presence)
        return Button(name, action: { store.profile = id }) {
            HStack(spacing: 9) {
                Avatar(user: u, store: store, size: 30, showsPresence: true, ground: grounds.side)
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).lineLimit(1)
                    if let a = u.activity { Text(a.displayLine).font(.caption).foregroundStyle(grounds.quiet).lineLimit(1) }
                }
                Spacer()
            }
            .opacity(isAway ? 0.6 : 1).padding(.horizontal, 8).padding(.vertical, 4)
        }
        .buttonStyle(.bare)
    }
    private func messages(_ all: [DiscordMessage], nothing: String) -> some View {
        ScrollView("Found") {
            VStack(alignment: .leading, spacing: 10) {
                if all.isEmpty { Text(nothing).foregroundStyle(grounds.quiet) }
                ForEach(all) { m in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(m.author.displayName).font(TextLook(12, Typeface(weight: 650)))
                            Spacer()
                            Text(Zone.current.moment(at: m.seconds), format: .short.time(.short)).font(.caption).foregroundStyle(grounds.quiet)
                        }
                        Text(m.content.isEmpty ? m.attachments.first?.filename ?? "Something else than text" : DiscordMarkdown().inline(m.content).string).lineLimit(6)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10).background(grounds.raised, radius: 10)
                }
            }
            .padding(10)
        }
    }
}

struct SwitcherSheet: View {
    let store: DiscoStore
    @State private var text = ""

    var body: some View {
        let found = store.workspace.find(text).prefix(12)
        VStack(alignment: .leading, spacing: 10) {
            TextField("Channel or person", text: $text).onSubmit { if let c = found.first { store.open(c.id) } }
            ForEach(found) { c in
                Button(store.workspace.title(of: c), action: { store.open(c.id) }) {
                    HStack {
                        Text((c.kind.isDirect ? "" : "# ") + store.workspace.title(of: c)).fontWeight(c.id == found.first?.id ? 650 : 450).lineLimit(1)
                        Spacer()
                        Text(store.workspace.guild(c.guildID)?.name ?? "Direct Messages").font(.caption).secondary().lineLimit(1)
                        Calls(count: store.workspace.news(in: c.id).calls)
                    }
                    .padding(6)
                }
                .buttonStyle(.bare)
            }
            if found.isEmpty { Text("Nothing is called that.").secondary() }
        }
        .frame(maxWidth: 460)
    }
}

struct SignInSheet: View {
    let store: DiscoStore
    @State private var token = ""
    @State private var kind = DiscordAuthKind.bot
    @Environment({ $0.colorScheme }) private var scheme
    private var grounds: Grounds { Grounds(isDark: scheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Sign in as", selection: $kind, options: DiscordAuthKind.allCases)
            if kind == .bot {
                Text("Make a bot in Discord's Developer Portal, switch on Message Content Intent, invite it to your server, and paste its token here.")
                Link("Open the Developer Portal", destination: "https://discord.com/developers/applications")
            } else {
                Label("Discord may ban your account for this.", symbol: .warning).foregroundStyle(grounds.alert)
                Text("Its terms allow personal accounts only in its own apps. DiscoTime says that it is DiscoTime, so Discord can see it.")
            }
            SecureField("Token", text: $token).onSubmit { store.signIn(DiscordSession(token: token, authKind: kind)) }
            Text("Whoever has the token can do everything that you can. DiscoTime sends it only to Discord, and forgets it when you quit.").font(.caption).secondary()
            if !store.signInProblem.isEmpty { Text(store.signInProblem).foregroundStyle(grounds.alert) }
            HStack {
                Spacer()
                if store.isSigningIn { ProgressView() }
                Button("Cancel") { store.stopSigningIn(); store.showsSignIn = false }
                Button("Sign In") { store.signIn(DiscordSession(token: token, authKind: kind)) }.buttonStyle(.prominent).disabled(token.isEmpty || store.isSigningIn)
            }
        }
        .frame(maxWidth: 460)
    }
}

struct SettingsSheet: View {
    let store: DiscoStore
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Colour", selection: store.$theme, options: DiscoTheme.allCases)
            Toggle("Smaller rows", isOn: store.$isCompact)
            Toggle("Play moving pictures", isOn: store.$playsAnimations)
            HStack { Spacer(); Button("Done") { store.showsSettings = false }.buttonStyle(.prominent) }
        }
        .frame(maxWidth: 420)
    }
}

struct ProfileSheet: View {
    let id: UserID, store: DiscoStore
    var body: some View {
        let u = store.workspace.user(id), roles = store.workspace.roles(of: id, in: store.guildID)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Avatar(user: u, store: store, size: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text(u.displayName).font(.title).lineLimit(1)
                    Text(u.handle).secondary()
                    Text(u.activity.map { "\(u.presence.description). \($0.displayLine)" } ?? u.presence.description).font(.caption).secondary()
                }
            }
            if !u.bio.isEmpty { Text(u.bio).textSelection() }
            if !roles.isEmpty {
                Flow(spacing: 6) {
                    ForEach(roles) { r in
                        HStack(spacing: 5) {
                            Circle().fill(r.color == 0 ? Color(0x80848E) : Color(r.color)).frame(width: 9, height: 9)
                            Text(r.name).font(.caption)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 3).glass(.hollow, radius: 8)
                    }
                }
            }
            LabeledContent("On Discord since") { Text(Zone.current.moment(at: id.seconds).day, format: .long).secondary() }
            HStack {
                Button("Copy Number", symbol: .copy) { store.copy(id.description, "Copied the number") }
                Spacer()
                if id != store.workspace.myID { Button("Message", symbol: .chat) { store.write(to: id) }.buttonStyle(.prominent) }
            }
        }
        .frame(maxWidth: 440)
    }
}
