// What people write to each other.

import DiscoCore
import LocaleKit
import Loom
import LoomMedia
import LoomSystem
import LoomViews
import VectorSymbols

struct MessagesView: View {
    let store: DiscoStore
    @Environment({ $0.colorScheme }) private var scheme
    @Environment({ $0.isNarrow }) private var isNarrow
    private var grounds: Grounds { Grounds(isDark: scheme == .dark) }

    var body: some View {
        VStack(spacing: 0) {
            if let c = store.channel {
                header(c)
                Divider()
                list(c)
                typing(c)
                Composer(channel: c, store: store)
            } else {
                Spacer()
                Text(store.connection == .connecting ? "Connecting…" : "Nothing to read here.").secondary()
                Spacer()
            }
        }
        .background(grounds.main)
    }

    private func header(_ c: DiscordChannel) -> some View {
        HStack(spacing: 8) {
            if isNarrow { Button("Channels", symbol: .chevronBack) { store.showsMessages = false }.titles(false).buttonStyle(.borderless) }
            VStack(alignment: .leading, spacing: 1) {
                Text((c.kind == .text ? "# " : "") + store.workspace.title(of: c)).font(.heading).lineLimit(1)
                if !c.topic.isEmpty { Text(c.topic).font(.caption).foregroundStyle(grounds.quiet).lineLimit(1) }
            }
            Spacer()
            drawer("Search", .search, .search).keyboardShortcut(.command("f"))
            drawer("Pinned Messages", .pin, .pins)
            drawer("People", .people, .members)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
    private func drawer(_ title: String, _ symbol: Symbol, _ d: DiscoDrawer) -> some View {
        Button(title, symbol: symbol) { store.show(d, isOver: isNarrow) }.titles(false).buttonStyle(.borderless).foregroundStyle(store.drawer == d && !isNarrow ? store.accent : grounds.quiet).help(title)
    }

    /// A message, and what stands over it.
    private struct Row: Identifiable {
        let message: DiscordMessage, isFirst: Bool, day: Day?
        var id: MessageID { message.id }
    }
    private func rows(_ all: [DiscordMessage]) -> [Row] {
        let zone = Zone.current
        var last: DiscordMessage?, day: Day?
        return all.map { m in
            let today = zone.moment(at: m.seconds).day, isNewDay = today != day
            // Somebody who goes on within a few minutes isn't named again.
            let goesOn = last.map { $0.author.id == m.author.id && m.seconds - $0.seconds < 420 && !$0.isNotice } ?? false
            last = m; day = today
            return Row(message: m, isFirst: isNewDay || !goesOn || m.replyTo != nil || m.isNotice, day: isNewDay ? today : nil)
        }
    }
    @ViewBuilder private func list(_ c: DiscordChannel) -> some View {
        let h = store.workspace.history(c.id)
        if h.messages.isEmpty {
            VStack(spacing: 10) {
                Spacer()
                if h.isLoading { ProgressView() } else if !h.problem.isEmpty {
                    Text(h.problem)
                    Button("Try Again", symbol: .refresh) { store.load(c.id) }
                } else { Text("Nobody has written anything yet.").secondary() }
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).padding(20)
        } else {
            VStack(spacing: 0) {
                if h.hasOlder {
                    Button(h.isLoading ? "Loading…" : "Earlier Messages", symbol: .arrowUp) { store.load(c.id, older: true) }.buttonStyle(.borderless).disabled(h.isLoading).padding(4)
                }
                if !h.problem.isEmpty { Text(h.problem).font(.caption).foregroundStyle(grounds.alert).padding(4) }
                List(rows(h.messages), name: "Messages", rowHeight: 56) { r in
                    VStack(alignment: .leading, spacing: 0) {
                        if let d = r.day {
                            HStack(spacing: 10) {
                                line
                                Text(d, format: .long).font(.caption).foregroundStyle(grounds.quiet)
                                line
                            }
                            .padding(.vertical, 10)
                        }
                        MessageView(message: r.message, channel: c, isFirst: r.isFirst, store: store)
                    }
                }
                .staysAtEnd().listRowInsets(16, 0).id(c.id)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    private var line: some View { Rectangle().fill(grounds.quiet.opacity(0.25)).frame(maxWidth: .infinity, minHeight: 1, maxHeight: 1) }
    private func typing(_ c: DiscordChannel) -> some View {
        let all = store.workspace.typing(in: c, now: Clock.now)
        let text = switch all.count {
        case 0: ""
        case 1: "\(all[0]) is typing…"
        case 2: "\(all[0]) and \(all[1]) are typing…"
        default: "Several people are typing…"
        }
        return Text(text).font(.caption).foregroundStyle(grounds.quiet).lineLimit(1).frame(maxWidth: .infinity, minHeight: 18, alignment: .leading).padding(.horizontal, 18)
    }
}

let quickReactions = ["👍", "❤️", "😂", "🎉", "👀", "🙏"]

struct MessageView: View {
    let message: DiscordMessage, channel: DiscordChannel, isFirst: Bool, store: DiscoStore
    @State private var isHot = false
    @Environment({ $0.colorScheme }) private var scheme
    private var grounds: Grounds { Grounds(isDark: scheme == .dark) }

    private var isMine: Bool { message.author.id == store.workspace.myID }
    private var failure: String? { if case .failed(let why) = message.sending { why } else { nil } }
    private var name: String { store.workspace.name(of: message.author.id, in: channel.guildID) }

    var body: some View {
        let size: Float = store.isCompact ? 28 : 38
        VStack(alignment: .leading, spacing: 3) {
            if let r = message.replyTo { reply(r).padding(.leading, size + 12) }
            HStack(alignment: .top, spacing: 12) {
                if isFirst {
                    Button(name, action: { store.profile = message.author.id }) { Avatar(user: store.workspace.user(message.author.id), store: store, size: size) }.buttonStyle(.bare)
                } else { Color.clear.frame(width: size, height: 1) }
                VStack(alignment: .leading, spacing: 4) {
                    if isFirst { head }
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.top, isFirst ? (store.isCompact ? 7 : 12) : 2).padding(.bottom, 2)
        .opacity(message.sending == .waiting ? 0.55 : 1)
        .overlay(alignment: .topTrailing) { if isHot && message.sending == .done && !message.isNotice { actions } }
        .onHover { isHot = $0 }
        .contextMenu { menu }
    }

    private var head: some View {
        HStack(spacing: 7) {
            Text(name).font(TextLook(14, Typeface(weight: 650))).foregroundStyle(color)
            if message.author.isBot {
                Text("BOT").font(TextLook(9, Typeface(weight: 700))).foregroundStyle(Color.white).padding(.horizontal, 4).padding(.vertical, 1).background(store.accent, radius: 4)
            }
            Text(Zone.current.moment(at: message.seconds), format: .time(.short)).font(.caption).foregroundStyle(grounds.quiet)
            if message.isPinned { Image(.pin, label: "Pinned").symbolStyle(.symbol(11)).foregroundStyle(grounds.quiet) }
        }
    }
    /// The colour of the role, if it can be read here.
    private var color: Color {
        guard let hex = store.workspace.color(of: message.author.id, in: channel.guildID) else { return grounds.strong }
        return Color(hex).mixed(with: grounds.strong, by: 0.35)
    }
    private func reply(_ r: DiscordMessage.Reply) -> some View {
        HStack(spacing: 5) {
            Image(.arrowBack).symbolStyle(.symbol(10))
            Text(r.author.isEmpty ? "An answer to a message that isn't here" : r.author).fontWeight(650)
            Text(DiscordMarkdown().inline(String(r.text.prefix(200))).string.prefix { $0 != "\n" }).lineLimit(1)
        }
        .font(.caption).foregroundStyle(grounds.quiet)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 6) {
            if message.isNotice { Text(message.notice).foregroundStyle(grounds.quiet) }
            text
            ForEach(message.attachments) { AttachmentView(attachment: $0, all: message.attachments, store: store) }
            ForEach(Array(message.embeds.enumerated()), id: { $0.offset }) { EmbedView(embed: $0.element, message: message, channel: channel, store: store) }
            if message.threadID != nil, !message.threadName.isEmpty {
                Button(message.threadName, symbol: .chat) { if let id = message.threadID { store.open(id) } }.buttonStyle(.borderless)
            }
            if !message.reactions.isEmpty { reactions }
            if let failure {
                HStack(spacing: 8) {
                    Image(.warning).symbolStyle(.symbol(12))
                    Text("Not sent. \(failure)").font(.caption)
                    Button("Send Again") { store.retry(message) }.buttonStyle(.borderless)
                    Button("Discard") { store.discard(message) }.buttonStyle(.borderless)
                }
                .foregroundStyle(grounds.alert)
            }
        }
    }
    @ViewBuilder private var text: some View {
        let blocks = store.markdown(in: channel, isDark: scheme == .dark, message.id).blocks(message.content)
        ForEach(Array(blocks.enumerated()), id: { $0.offset }) { b in BlockView(block: b.element, store: store) }
        if message.isEdited { Text("edited").font(.caption).foregroundStyle(grounds.quiet) }
    }
    private var reactions: some View {
        Flow(spacing: 5) {
            ForEach(message.reactions, id: { $0.emoji }) { r in
                Button("\(r.emoji.text), \(r.count)", action: { store.react(r.emoji, to: message) }) {
                    HStack(spacing: 5) {
                        Text(r.emoji.text)
                        Text("\(r.count)").font(TextLook(12, Typeface(weight: 650)))
                    }
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(r.isMine ? store.accent.opacity(0.25) : grounds.quiet.opacity(0.14), radius: 9)
                    .border(r.isMine ? store.accent : Color.clear, radius: 9)
                }
                .buttonStyle(.bare)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 2) {
            if store.may(.addReactions) { ForEach(quickReactions.prefix(3), id: { $0 }) { e in Button("React with \(e)", action: { store.react(DiscordEmoji(e), to: message) }) { Text(e).padding(5) }.buttonStyle(.bare) } }
            if store.may(.sendMessages) { Button("Reply", symbol: .undo) { store.reply(to: message) }.titles(false).buttonStyle(.borderless).help("Reply") }
            if isMine { Button("Edit", symbol: .pencil) { store.edit(message) }.titles(false).buttonStyle(.borderless).help("Edit") }
        }
        .padding(.horizontal, 5).padding(.vertical, 2)
        .glass(.floating, radius: 11)
    }
    @ViewBuilder private var menu: some View {
        if message.sending == .done {
            if store.may(.addReactions) { ForEach(quickReactions, id: { $0 }) { e in Button("React with \(e)") { store.react(DiscordEmoji(e), to: message) } } }
            Divider()
            if store.may(.sendMessages) { Button("Reply", symbol: .undo) { store.reply(to: message) } }
            if !message.content.isEmpty { Button("Copy Text", symbol: .copy) { store.copy(message.content, "Copied the text") } }
            if store.may(.pinMessages) || store.may(.manageMessages) { Button(message.isPinned ? "Unpin" : "Pin", symbol: .pin) { store.pin(message) } }
            if isMine { Button("Edit", symbol: .pencil) { store.edit(message) } }
            if isMine || store.may(.manageMessages) { Button("Delete…", symbol: .trash, role: .destructive) { store.deleting = message } }
        }
    }
}

extension DiscoStore {
    /// Reads messages with the names of who and what is in this server.
    func markdown(in c: DiscordChannel, isDark: Bool, _ message: MessageID) -> DiscordMarkdown {
        var m = DiscordMarkdown()
        let w = workspace
        m.user = { w.knows($0) ? w.name(of: $0, in: c.guildID) : nil }
        m.channel = { w.channel($0).map { w.title(of: $0) } }
        m.role = { id in w.guild(c.guildID)?.roles.first { $0.id == id } }
        m.isDark = isDark; m.opened = isOpen(message); m.zone = Zone.current; m.now = Clock.now
        return m
    }
}

struct BlockView: View {
    let block: DiscordTextBlock, store: DiscoStore
    @Environment({ $0.colorScheme }) private var scheme
    private var grounds: Grounds { Grounds(isDark: scheme == .dark) }

    var body: some View {
        switch block {
        case .text(let t): Text(t).textSelection()
        case .heading(let level, let t): Text(t).font(TextLook(level == 1 ? 21 : level == 2 ? 17 : 15, Typeface(weight: 700))).textSelection()
        case .quote(let t):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(grounds.quiet.opacity(0.5)).frame(width: 3)
                Text(t).textSelection()
            }
        case .code(let language, let code):
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(language).font(.caption).foregroundStyle(grounds.quiet)
                    Spacer()
                    Button("Copy", symbol: .copy) { store.copy(code, "Copied the code") }.titles(false).buttonStyle(.borderless).help("Copy")
                }
                Text(code).font(.code).textSelection()
            }
            .padding(10).background(grounds.side, radius: 10)
        }
    }
}

struct EmbedView: View {
    let embed: DiscordEmbed, message: DiscordMessage, channel: DiscordChannel, store: DiscoStore
    @Environment({ $0.colorScheme }) private var scheme
    private var grounds: Grounds { Grounds(isDark: scheme == .dark) }

    var body: some View {
        // What is hidden in it can't be opened apart from that of the message, so its marks are read without a number of their own.
        let markdown = store.markdown(in: channel, isDark: scheme == .dark, message.id)
        HStack(spacing: 0) {
            card(markdown)
            Spacer()
        }
        .frame(maxWidth: 560)
    }
    private func card(_ markdown: DiscordMarkdown) -> some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 2).fill(embed.color == 0 ? grounds.quiet.opacity(0.5) : Color(embed.color)).frame(width: 4)
            VStack(alignment: .leading, spacing: 6) {
                if !embed.author.isEmpty { Text(embed.author).font(.caption).fontWeight(650) }
                if !embed.title.isEmpty { if embed.url.isEmpty { Text(embed.title).font(.heading) } else { Link(embed.title, destination: embed.url).font(.heading) } }
                if !embed.text.isEmpty { ForEach(Array(markdown.blocks(embed.text).enumerated()), id: { $0.offset }) { BlockView(block: $0.element, store: store) } }
                if !embed.fields.isEmpty {
                    Flow(spacing: 18) {
                        ForEach(Array(embed.fields.enumerated()), id: { $0.offset }) { f in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(f.element.name).font(TextLook(12, Typeface(weight: 650)))
                                Text(markdown.inline(f.element.value))
                            }
                        }
                    }
                }
                if !embed.imageURL.isEmpty, let photo = store.media.photo(embed.imageURL)?.photo { MovingImage(photo, label: embed.title, fills: false, plays: store.playsAnimations).frame(maxWidth: 400, maxHeight: 260) }
                if !embed.footer.isEmpty { Text(embed.footer).font(.caption).foregroundStyle(grounds.quiet) }
            }
        }
        .padding(12).background(grounds.side, radius: 10)
    }
}

/// Where somebody writes.
struct Composer: View {
    let channel: DiscordChannel, store: DiscoStore
    @Environment({ $0.colorScheme }) private var scheme
    private var grounds: Grounds { Grounds(isDark: scheme == .dark) }

    var body: some View {
        let left = DiscoStore.longest - store.draft.unicodeScalars.count
        VStack(alignment: .leading, spacing: 6) {
            if let m = store.editing ?? store.replyTo {
                HStack(spacing: 8) {
                    Text(store.editing != nil ? "Editing your message" : "Replying to \(store.workspace.name(of: m.author.id, in: channel.guildID))").font(.caption).foregroundStyle(grounds.quiet)
                    Spacer()
                    Button("Cancel", symbol: .cross) { store.stopWriting() }.titles(false).buttonStyle(.borderless).keyboardShortcut(KeyChord(.escape))
                }
            }
            if store.may(.sendMessages) {
                HStack(spacing: 8) {
                    TextField("Message \(channel.kind.isDirect ? "" : "#")\(store.workspace.title(of: channel))", text: Binding(get: { store.draft }, set: { store.write($0) })).plain().onSubmit { store.send() }
                    if left < 200 { Text("\(left)").font(.caption).foregroundStyle(left < 0 ? grounds.alert : grounds.quiet) }
                    Button(store.editing != nil ? "Save" : "Send", symbol: store.editing != nil ? .check : .arrowUp) { store.send() }.titles(false).buttonStyle(.prominent).disabled(store.draft.isEmpty || left < 0)
                }
                .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
                .background(grounds.raised, radius: 14).border(grounds.quiet.opacity(0.3), radius: 14)
            } else { Text("You may read here, but not write.").foregroundStyle(grounds.quiet).padding(8) }
        }
        .padding(.horizontal, 16).padding(.bottom, 14).padding(.top, 2)
    }
}
