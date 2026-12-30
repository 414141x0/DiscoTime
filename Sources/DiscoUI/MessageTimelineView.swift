// MessageTimelineView.swift — High-craft Discord Chat Canvas: channel header toolbar,
// grouped consecutive messages, reply spines, Discord Markdown + syntax code cards + spoilers,
// rich embeds, animated GIF/WebP & LoomMedia video attachments, interactive reactions,
// typing indicator, and Enter-to-send composer.

public import DiscoCore
import Loom
import LoomMedia
public import LoomViews
import VectorSymbols

private let quickReactEmojis: [String] = ["🚀", "🔥", "❤️", "👀", "💯", "🎉", "👍", "🧠"]

/// Animated or still image renderer backed by ``DecodedMediaAsset``.
struct DiscoMediaImageView: View {
    let asset: DecodedMediaAsset
    let label: String
    var scaledToFill: Bool = true
    var autoPlay: Bool = true
    @State private var frameIndex: Int = 0

    var body: some View {
        let animated = autoPlay && asset.isAnimated
        let photo = animated ? asset.frame(at: frameIndex) : asset.firstFrame
        let nextDelay: Double? = animated ? asset.delay(at: frameIndex) : nil

        Group {
            if scaledToFill {
                Image(photo, label: label).scaledToFill()
            } else {
                Image(photo, label: label).scaledToFit()
            }
        }
        .after(nextDelay, id: frameIndex) {
            frameIndex = (frameIndex &+ 1) % max(asset.frameCount, 1)
        }
    }
}

/// Primary Discord chat timeline view for the selected channel or DM.
struct MessageTimelineView: View {
    let store: DiscoStore
    @Environment({ $0.colorScheme }) private var colorScheme

    var body: AnyView {
        let isDark = colorScheme == .dark
        let canvasBg = isDark ? Color(0x2B2D31) : Color(0xFFFFFF)

        return AnyView(VStack(spacing: 0) {
            channelTopBar(isDark: isDark)
            Divider()

            if let channel = store.activeChannel {
                messageScrollBody(channel: channel, isDark: isDark)
                typingIndicatorBar
                composerDock(channel: channel, isDark: isDark)
            } else {
                VStack(spacing: 12) {
                    Image(.chat).symbolStyle(.symbol(36)).foregroundStyle(store.accentColor)
                    Text("Select a Channel").font(.heading)
                    Text("Choose a channel from the sidebar or press ⌘K to jump anywhere.")
                        .font(.body)
                        .secondary()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(canvasBg))
    }

    // MARK: - Channel Top Bar

    private func channelTopBar(isDark: Bool) -> AnyView {
        let channel = store.activeChannel
        let title: String
        if let ch = channel {
            title = ch.kind.isDM ? store.dmTitle(for: ch) : ch.name
        } else {
            title = "DiscoTime"
        }

        return AnyView(HStack(spacing: 10) {
            if let ch = channel {
                if ch.kind.isDM {
                    Text("@").font(TextLook(18, Typeface(weight: 700))).foregroundStyle(store.accentColor)
                } else if ch.kind.isThread {
                    Image(.chat).symbolStyle(.symbol(16).color(store.accentColor))
                } else {
                    Text("#").font(TextLook(18, Typeface(weight: 700))).foregroundStyle(Color(0x80848E))
                }
            }

            Text(title)
                .font(TextLook(15, Typeface(weight: 700)))
                .lineLimit(1)

            if let topic = channel?.topic, !topic.isEmpty {
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color(0x80848E).opacity(0.35))
                    .frame(width: 1, height: 18)
                Text(topic)
                    .font(.caption)
                    .secondary()
                    .lineLimit(1)
            }

            Spacer()

            // Live Gateway status pill
            Button(store.gatewayState.statusLabel, action: { store.showConnectSheet = true }) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(store.isLiveConnected ? Color(0x23A55A) : store.accentColor)
                        .frame(width: 7, height: 7)
                    Text(store.gatewayState.statusLabel)
                        .font(.caption)
                        .monospacedDigit()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .glass(.hollow, radius: 12)
            }
            .buttonStyle(.bare)
            .help("Gateway TLS 1.3 & Account Connection")

            Button("Pinned Messages", symbol: .pin) {
                store.toggleDrawer(.pins)
            }
            .titles(false)
            .buttonStyle(store.rightDrawer == .pins ? .prominent : .borderless)
            .help("Pinned Messages")

            Button("Search", symbol: .search) {
                store.toggleDrawer(.search)
            }
            .titles(false)
            .buttonStyle(store.rightDrawer == .search ? .prominent : .borderless)
            .help("Search Messages")

            Button("Member List", symbol: .people) {
                store.toggleDrawer(.members)
            }
            .titles(false)
            .buttonStyle(store.rightDrawer == .members ? .prominent : .borderless)
            .help("Toggle Member List")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10))
    }

    // MARK: - Grouped Message Stream

    private func messageScrollBody(channel: DiscordChannel, isDark: Bool) -> AnyView {
        let msgs = store.activeMessages
        let resolver = store.mentionResolver(for: channel.guildID)

        return AnyView(ScrollView {
            VStack(alignment: .leading, spacing: store.density.rowSpacing) {
                // Channel Welcome Header
                VStack(alignment: .leading, spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(store.accentColor.opacity(0.18))
                            .frame(width: 56, height: 56)
                        if channel.kind.isDM {
                            Image(.chat).symbolStyle(.symbol(26).color(store.accentColor))
                        } else {
                            Text("#").font(TextLook(28, Typeface(weight: 700))).foregroundStyle(store.accentColor)
                        }
                    }
                    Text(channel.kind.isDM ? store.dmTitle(for: channel) : "Welcome to #\(channel.name)!")
                        .font(.title)
                        .fontWeight(700)
                    Text(channel.topic.isEmpty
                        ? "This is the start of the conversation in \(channel.kind.isDM ? store.dmTitle(for: channel) : "#\(channel.name)")."
                        : channel.topic)
                        .font(.body)
                        .secondary()

                    if store.isLiveConnected {
                        Button(store.isLoadingMessages ? "Loading…" : "Load Earlier Messages", symbol: .refresh) {
                            store.loadOlderMessages()
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .disabled(store.isLoadingMessages)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 18)
                .padding(.bottom, 10)

                Divider().padding(.horizontal, 16)

                ForEach(0..<msgs.count, id: \.self) { idx in
                    let msg = msgs[idx]
                    let isGrouped = idx > 0
                        && msgs[idx &- 1].author.id == msg.author.id
                        && msg.replyTo == nil
                        && !msg.isSystemJoin
                        && abs(msg.id.unixSeconds &- msgs[idx &- 1].id.unixSeconds) < 420
                    messageRow(msg, isGrouped: isGrouped, isDark: isDark, resolver: resolver)
                }
            }
            .padding(.bottom, 16)
        })
    }

    private func messageRow(
        _ msg: DiscordMessage,
        isGrouped: Bool,
        isDark: Bool,
        resolver: DiscordMentionResolver
    ) -> AnyView {
        let roleColor = store.memberRoleColorHex(userID: msg.author.id, guildID: msg.guildID)
        let authorColor: Color = roleColor != 0
            ? Color(roleColor)
            : (isDark ? Color(0xF2F3F5) : Color(0x111214))
        let displayName = store.memberDisplayName(userID: msg.author.id, guildID: msg.guildID)
        let blocks = DiscordMarkdownParser.parse(msg.content, messageID: msg.id, isDark: isDark, resolver: resolver)
        let isOwn = msg.author.id == store.currentUser.id

        return AnyView(VStack(alignment: .leading, spacing: 4) {
            // Inline Reply Spine
            if let ref = msg.replyTo {
                HStack(spacing: 6) {
                    Text("╭─")
                        .font(.caption)
                        .secondary()
                    Text("@\(ref.previewAuthorName.isEmpty ? "message" : ref.previewAuthorName)")
                        .font(TextLook(12, Typeface(weight: 650)))
                        .foregroundStyle(store.accentColor)
                    Text(ref.previewExcerpt.isEmpty ? "Original message" : ref.previewExcerpt)
                        .font(.caption)
                        .secondary()
                        .lineLimit(1)
                }
                .padding(.leading, store.density.avatarSize + 12)
            }

            HStack(alignment: .top, spacing: 12) {
                if isGrouped {
                    Text(msg.shortClockLabel)
                        .font(TextLook(10, Typeface(weight: 450)))
                        .monospacedDigit()
                        .secondary()
                        .frame(width: store.density.avatarSize, alignment: .trailing)
                        .padding(.top, 3)
                } else {
                    Button(displayName, action: { store.inspectedUser = msg.author }) {
                        DiscoAvatarView(user: msg.author, store: store, size: store.density.avatarSize, showPresence: false)
                    }
                    .buttonStyle(.bare)
                }

                VStack(alignment: .leading, spacing: 5) {
                    if !isGrouped {
                        HStack(spacing: 7) {
                            Button(displayName, action: { store.inspectedUser = msg.author }) {
                                Text(displayName)
                                    .font(TextLook(15, Typeface(weight: 650)))
                                    .foregroundStyle(authorColor)
                            }
                            .buttonStyle(.bare)

                            if msg.author.isBot {
                                Text("APP")
                                    .font(TextLook(10, Typeface(weight: 700)))
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color(0x5865F2), radius: 4)
                            }

                            Text(msg.shortClockLabel)
                                .font(.caption)
                                .monospacedDigit()
                                .secondary()

                            if msg.isEdited {
                                Text("(edited)").font(.caption).secondary()
                            }
                            if msg.isPinned {
                                Image(.pin).symbolStyle(.symbol(11).color(Color(0xF0B232)))
                            }
                            if msg.isPending {
                                Text("Sending…").font(.caption).secondary()
                            }

                            Spacer()

                            // Compact inline action cluster
                            messageActionMenu(msg, isOwn: isOwn)
                        }
                    }

                    // Rendered Discord Markdown Blocks
                    ForEach(0..<blocks.count, id: \.self) { bIdx in
                        renderMarkdownBlock(blocks[bIdx], isDark: isDark)
                    }

                    // Attachments (Images, Animated GIF/WebP, Video, Files)
                    if !msg.attachments.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(msg.attachments) { att in
                                attachmentCard(att, isDark: isDark)
                            }
                        }
                        .padding(.top, 2)
                    }

                    // Rich Left-Bordered Embeds
                    if !msg.embeds.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(0..<msg.embeds.count, id: \.self) { eIdx in
                                embedCard(msg.embeds[eIdx], isDark: isDark)
                            }
                        }
                        .padding(.top, 2)
                    }

                    // Thread Launch Chip
                    if let threadID = msg.threadChannelID, !msg.threadName.isEmpty {
                        Button(msg.threadName, action: { store.selectChannel(threadID) }) {
                            HStack(spacing: 6) {
                                Image(.chat).symbolStyle(.symbol(12).color(store.accentColor))
                                Text(msg.threadName)
                                    .font(TextLook(12, Typeface(weight: 650)))
                                    .foregroundStyle(store.accentColor)
                                Text("• \(max(1, msg.threadMessageCount)) messages")
                                    .font(.caption)
                                    .secondary()
                                Image(.chevronForward).symbolStyle(.symbol(10))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(isDark ? Color(0x232428) : Color(0xECEEF2), radius: 8)
                        }
                        .buttonStyle(.bare)
                    }

                    // Interactive Reactions Row
                    if !msg.reactions.isEmpty {
                        Flow(spacing: 6) {
                            ForEach(0..<msg.reactions.count, id: \.self) { rIdx in
                                let rx = msg.reactions[rIdx]
                                Button("\(rx.displayBadge) \(rx.count)", action: {
                                    store.toggleReaction(on: msg, emoji: rx.emojiName, emojiID: rx.emojiID)
                                }) {
                                    HStack(spacing: 5) {
                                        Text(rx.displayBadge).font(.caption)
                                        Text("\(rx.count)")
                                            .font(TextLook(12, Typeface(weight: 650)))
                                            .monospacedDigit()
                                            .foregroundStyle(rx.me ? store.accentColor : (isDark ? Color(0xDBDEE1) : Color(0x313338)))
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(
                                        rx.me ? store.accentColor.opacity(0.22) : (isDark ? Color(0x232428) : Color(0xECEEF2)),
                                        radius: 8
                                    )
                                    .border(rx.me ? store.accentColor : Color.clear, width: 1, radius: 8)
                                }
                                .buttonStyle(.bare)
                            }

                            Menu("Add Reaction", symbol: .plus) {
                                ForEach(quickReactEmojis, id: \.self) { emoji in
                                    Button(emoji) { store.toggleReaction(on: msg, emoji: emoji) }
                                }
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }
                        .padding(.top, 2)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, isGrouped ? 2 : 5)
        .contextMenu {
            Button("Reply", symbol: .undo) { store.startReply(msg) }
            Button(msg.isPinned ? "Unpin Message" : "Pin Message", symbol: .pin) { store.togglePin(msg) }
            Button("Copy Text", symbol: .copy) { store.copyToClipboard(msg.content, feedback: "Copied message text") }
            Menu("Add Reaction", symbol: .star) {
                ForEach(quickReactEmojis, id: \.self) { emoji in
                    Button(emoji) { store.toggleReaction(on: msg, emoji: emoji) }
                }
            }
            if isOwn {
                Button("Edit Message", symbol: .pencil) { store.startEditing(msg) }
                Button("Delete Message", symbol: .trash, role: .destructive) { store.deleteMessage(msg) }
            }
        })
    }

    private func messageActionMenu(_ msg: DiscordMessage, isOwn: Bool) -> AnyView {
        AnyView(HStack(spacing: 4) {
            Button("Reply", symbol: .undo) { store.startReply(msg) }
                .titles(false)
                .buttonStyle(.borderless)
                .help("Reply")

            Menu("React", symbol: .plusCircle) {
                ForEach(quickReactEmojis, id: \.self) { emoji in
                    Button(emoji) { store.toggleReaction(on: msg, emoji: emoji) }
                }
            }
            .buttonStyle(.borderless)

            Menu("More", symbol: .more) {
                Button(msg.isPinned ? "Unpin" : "Pin", symbol: .pin) { store.togglePin(msg) }
                Button("Copy Text", symbol: .copy) { store.copyToClipboard(msg.content, feedback: "Copied message") }
                if isOwn {
                    Button("Edit", symbol: .pencil) { store.startEditing(msg) }
                    Button("Delete", symbol: .trash, role: .destructive) { store.deleteMessage(msg) }
                }
            }
            .buttonStyle(.borderless)
        })
    }

    // MARK: - Markdown Block Rendering

    private func renderMarkdownBlock(_ block: DiscordMarkdownBlock, isDark: Bool) -> AnyView {
        switch block {
        case .paragraph(let rich):
            return AnyView(
                Text(rich)
                    .font(.body)
                    .onOpenLink { url in store.openExternalURL(url) }
            )

        case .heading(let level, let rich):
            let size: Float = level == 1 ? 20 : (level == 2 ? 17 : 15)
            return AnyView(
                Text(rich)
                    .font(TextLook(size, Typeface(weight: 700)))
                    .padding(.top, 2)
            )

        case .codeBlock(let lang, let code):
            let codeBg = isDark ? Color(0x1E1F22) : Color(0xF2F3F5)
            return AnyView(VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(lang.isEmpty ? "code" : lang)
                        .font(TextLook(11, Typeface(weight: 650)))
                        .secondary()
                    Spacer()
                    Button("Copy", symbol: .copy) {
                        store.copyToClipboard(code, feedback: "Copied code snippet")
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
                Text(RichText(code, .code))
                    .font(TextLook(12.5))
            }
            .padding(11)
            .background(codeBg, radius: 10)
            .border(Color(0x80848E).opacity(0.24), width: 1, radius: 10))

        case .blockquote(let rich):
            return AnyView(HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(store.accentColor)
                    .frame(width: 3, height: 22)
                Text(rich)
                    .font(.body)
                    .secondary()
                    .onOpenLink { url in store.openExternalURL(url) }
            }
            .padding(.vertical, 2))

        case .spoiler(let sid, let hidden):
            let revealed = store.isSpoilerRevealed(sid)
            return AnyView(Button(revealed ? hidden : "Spoiler — tap to reveal", action: {
                store.toggleSpoiler(sid)
            }) {
                HStack(spacing: 6) {
                    Image(revealed ? .eye : .eyeOff)
                        .symbolStyle(.symbol(12).color(revealed ? store.accentColor : Color(0xB5BAC1)))
                    Text(revealed ? hidden : "Hidden Spoiler — Click to Reveal")
                        .font(.body)
                        .foregroundStyle(revealed ? (isDark ? Color(0xDBDEE1) : Color(0x111214)) : Color(0xB5BAC1))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    revealed ? (isDark ? Color(0x383A40) : Color(0xE3E5E8)) : Color(0x111214),
                    radius: 7
                )
            }
            .buttonStyle(.bare))
        }
    }

    // MARK: - Embed & Attachment Cards

    private func embedCard(_ embed: DiscordEmbed, isDark: Bool) -> AnyView {
        let cardBg = isDark ? Color(0x232428) : Color(0xF2F3F5)
        let stripe = Color(embed.colorHex == 0 ? store.themePreset.accentHex : embed.colorHex)

        return AnyView(HStack(alignment: .top, spacing: 0) {
            RoundedRectangle(cornerRadius: 2)
                .fill(stripe)
                .frame(width: 4)

            VStack(alignment: .leading, spacing: 6) {
                if !embed.authorName.isEmpty {
                    Text(embed.authorName)
                        .font(TextLook(12, Typeface(weight: 650)))
                        .secondary()
                }
                if !embed.title.isEmpty {
                    if !embed.url.isEmpty {
                        Button(embed.title, action: { store.openExternalURL(embed.url) }) {
                            Text(embed.title)
                                .font(TextLook(15, Typeface(weight: 700)))
                                .foregroundStyle(Color(0x00A8FC))
                        }
                        .buttonStyle(.bare)
                    } else {
                        Text(embed.title)
                            .font(TextLook(15, Typeface(weight: 700)))
                    }
                }
                if !embed.descriptionText.isEmpty {
                    Text(DiscordMarkdownParser.parseInline(embed.descriptionText, isDark: isDark))
                        .font(TextLook(13.5))
                        .onOpenLink { store.openExternalURL($0) }
                }
                if !embed.fields.isEmpty {
                    Flow(spacing: 14) {
                        ForEach(0..<embed.fields.count, id: \.self) { fIdx in
                            let f = embed.fields[fIdx]
                            VStack(alignment: .leading, spacing: 2) {
                                Text(f.name)
                                    .font(TextLook(12, Typeface(weight: 700)))
                                Text(f.value)
                                    .font(TextLook(12.5))
                                    .secondary()
                            }
                            .frame(minWidth: 120, alignment: .leading)
                        }
                    }
                    .padding(.top, 2)
                }
                if !embed.imageURL.isEmpty, let imgAsset = store.remoteAsset(for: embed.imageURL) {
                    DiscoMediaImageView(asset: imgAsset, label: embed.title, scaledToFill: false, autoPlay: store.autoPlayGIFs)
                        .frame(maxWidth: 420, maxHeight: 240)
                        .cornerRadius(8)
                }
                if !embed.footerText.isEmpty {
                    Text(embed.footerText)
                        .font(.caption)
                        .secondary()
                        .padding(.top, 2)
                }
            }
            .padding(12)
        }
        .background(cardBg, radius: 10)
        .border(Color(0x80848E).opacity(0.18), width: 1, radius: 10)
        .frame(maxWidth: 540, alignment: .leading))
    }

    private func attachmentCard(_ att: DiscordAttachment, isDark: Bool) -> AnyView {
        if att.isImage {
            let asset = store.remoteAsset(for: att.proxyURL.isEmpty ? att.url : att.proxyURL)
            let h = min(max(360.0 / max(att.aspectRatio, 0.5), 140), 300)
            return AnyView(Button(att.filename, action: { store.openLightbox(attachment: att) }) {
                ZStack(alignment: .bottomTrailing) {
                    if let asset {
                        DiscoMediaImageView(asset: asset, label: att.filename, scaledToFill: true, autoPlay: store.autoPlayGIFs)
                            .frame(maxWidth: 420, minHeight: h, maxHeight: h)
                            .cornerRadius(10)
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10)
                                .fill(isDark ? Color(0x1E1F22) : Color(0xE3E5E8))
                                .frame(width: 320, height: 180)
                            VStack(spacing: 6) {
                                ProgressView()
                                Text(att.filename).font(.caption).secondary()
                            }
                        }
                    }
                    Text(att.formattedSize)
                        .font(.caption)
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.6), radius: 6)
                        .padding(8)
                }
            }
            .buttonStyle(.bare))
        }

        if att.isVideo {
            let player = store.videoPlayer(for: att.url)
            return AnyView(VStack(alignment: .leading, spacing: 6) {
                if let player {
                    VideoPlayer(player, label: att.filename)
                        .frame(maxWidth: 440, minHeight: 240, maxHeight: 280)
                        .cornerRadius(10)
                } else {
                    Button("Load Video \(att.filename)", action: { store.requestVideoPlayer(for: att.url) }) {
                        HStack(spacing: 10) {
                            Image(.playFilled).symbolStyle(.symbol(20).color(store.accentColor))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(att.filename).font(TextLook(13.5, Typeface(weight: 600)))
                                Text("Video • \(att.formattedSize) • Click to stream via LoomMedia").font(.caption).secondary()
                            }
                            Spacer()
                        }
                        .padding(12)
                        .background(isDark ? Color(0x232428) : Color(0xF2F3F5), radius: 10)
                    }
                    .buttonStyle(.bare)
                }
            }
            .frame(maxWidth: 440, alignment: .leading))
        }

        // Generic file attachment card
        return AnyView(HStack(spacing: 10) {
            Image(.document).symbolStyle(.symbol(22).color(store.accentColor))
            VStack(alignment: .leading, spacing: 2) {
                Text(att.filename).font(TextLook(13.5, Typeface(weight: 600))).lineLimit(1)
                Text(att.formattedSize).font(.caption).secondary()
            }
            Spacer()
            Button("Save", symbol: .download) {
                store.saveAttachment(att)
            }
            .buttonStyle(.borderless)
        }
        .padding(12)
        .background(isDark ? Color(0x232428) : Color(0xF2F3F5), radius: 10)
        .border(Color(0x80848E).opacity(0.22), width: 1, radius: 10)
        .frame(maxWidth: 420, alignment: .leading))
    }

    // MARK: - Typing Indicator & Smart Message Composer

    private var typingIndicatorBar: AnyView {
        let typers = store.activeChannelTypingUsers
        if typers.isEmpty {
            return AnyView(EmptyView())
        }
        let summary: String
        if typers.count == 1 {
            summary = "\(typers[0]) is typing…"
        } else if typers.count == 2 {
            summary = "\(typers[0]) and \(typers[1]) are typing…"
        } else {
            summary = "Several people are typing…"
        }
        return AnyView(HStack(spacing: 6) {
            Image(.more).symbolStyle(.symbol(13).color(store.accentColor))
            Text(summary).font(.caption).fontWeight(600).secondary()
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 4))
    }

    private func composerDock(channel: DiscordChannel, isDark: Bool) -> AnyView {
        let placeholder = channel.kind.isDM
            ? "Message @\(store.dmTitle(for: channel))"
            : "Message #\(channel.name)"
        let composerBg = isDark ? Color(0x383A40) : Color(0xEBEDEF)
        let charCount = store.composerText.utf8.count
        let overLimit = charCount > 2000

        return AnyView(VStack(spacing: 0) {
            // Reply or Edit Context Banner
            if let editing = store.editingMessage {
                HStack(spacing: 8) {
                    Image(.pencil).symbolStyle(.symbol(13).color(Color(0xF0B232)))
                    Text("Editing message")
                        .font(.caption)
                        .fontWeight(650)
                    Text(editing.content)
                        .font(.caption)
                        .secondary()
                        .lineLimit(1)
                    Spacer()
                    Button("Cancel", symbol: .cross) {
                        store.editingMessage = nil
                        store.composerText = ""
                    }
                    .titles(false)
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(isDark ? Color(0x232428) : Color(0xE3E5E8), radius: 8)
                .padding(.horizontal, 16)
                .padding(.bottom, 4)
            } else if let reply = store.replyTarget {
                HStack(spacing: 8) {
                    Image(.undo).symbolStyle(.symbol(13).color(store.accentColor))
                    Text("Replying to \(reply.author.displayName)")
                        .font(.caption)
                        .fontWeight(650)
                    Text(reply.content)
                        .font(.caption)
                        .secondary()
                        .lineLimit(1)
                    Spacer()
                    Button("Cancel", symbol: .cross) {
                        store.replyTarget = nil
                    }
                    .titles(false)
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(isDark ? Color(0x232428) : Color(0xE3E5E8), radius: 8)
                .padding(.horizontal, 16)
                .padding(.bottom, 4)
            }

            HStack(spacing: 10) {
                Menu("Insert", symbol: .plusCircle) {
                    Button("Swift Code Block", symbol: .terminal) {
                        store.composerText += "```swift\n\n```"
                    }
                    Button("Spoiler Tag", symbol: .eyeOff) {
                        store.composerText += "||spoiler||"
                    }
                    Button("Blockquote", symbol: .chat) {
                        store.composerText += "> "
                    }
                }
                .buttonStyle(.borderless)

                TextField(placeholder, text: Binding(
                    get: { store.composerText },
                    set: {
                        store.composerText = $0
                        if !$0.isEmpty { store.notifyTypingIfNeeded() }
                    }
                ))
                .plain()
                .onSubmit { store.submitComposer() }

                if charCount > 1500 {
                    Text("\(2000 - charCount)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(overLimit ? Color(0xF23F43) : Color(0xF0B232))
                }

                Button(store.editingMessage != nil ? "Save" : "Send", symbol: .arrowUp) {
                    store.submitComposer()
                }
                .buttonStyle(.prominent)
                .disabled(store.composerText.isEmpty || overLimit)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(composerBg, radius: 12)
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
        })
    }
}
