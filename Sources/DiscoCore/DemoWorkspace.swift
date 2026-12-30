// DemoWorkspace.swift — Rich interactive Showcase Workspace loaded before live Discord sign-in
// so DiscoTime immediately showcases multi-server navigation, categories, voice presence, DMs,
// Discord Markdown, syntax-highlighted code blocks, spoilers, embeds, reply chains, and reactions.

/// Pre-populated showcase dataset enabling immediate interactive exploration of every DiscoTime feature.
public enum DiscoShowcaseWorkspace {
    public struct Seed: Sendable {
        public let currentUser: DiscordUser
        public let users: [UserID: DiscordUser]
        public let guilds: [DiscordGuild]
        public let guildFolders: [DiscordGuildFolder]
        public let channelsByGuild: [GuildID: [DiscordChannel]]
        public let membersByGuild: [GuildID: [DiscordGuildMember]]
        public let voiceStatesByGuild: [GuildID: [DiscordVoiceState]]
        public let privateChannels: [DiscordChannel]
        public let messagesByChannel: [ChannelID: [DiscordMessage]]
    }

    public static func makeSeed() -> Seed {
        // Users
        let me = DiscordUser(
            id: UserID(1100_0000_0000_0001),
            username: "architect",
            globalName: "Alex Mercer",
            accentColor: 0x5865F2,
            bio: "Building pure Embedded Swift systems, Metal renderers, and zero-copy networking.",
            presence: .online,
            activity: DiscordActivity(kind: .playing, name: "DiscoTime (Embedded Swift)")
        )
        let maya = DiscordUser(
            id: UserID(1100_0000_0000_0002),
            username: "maya.simd",
            globalName: "Maya Lin",
            accentColor: 0x23A55A,
            bio: "NEON / SME / AMX kernel author. Zero allocations in the hot path.",
            presence: .online,
            activity: DiscordActivity(kind: .custom, state: "Profiling 16-lane XOR masks")
        )
        let soren = DiscordUser(
            id: UserID(1100_0000_0000_0003),
            username: "soren_tls",
            globalName: "Soren Lindqvist",
            accentColor: 0x00A8FC,
            bio: "TLS 1.3, X25519MLKEM768, and constant-time crypto.",
            presence: .online,
            activity: DiscordActivity(kind: .listening, name: "Synthwave Focus")
        )
        let kira = DiscordUser(
            id: UserID(1100_0000_0000_0004),
            username: "kira.gpu",
            globalName: "Kira Takahashi",
            accentColor: 0xEB459E,
            bio: "Metal compute shaders, Loom glass compositing, and 120Hz frame pacing.",
            presence: .idle,
            activity: DiscordActivity(kind: .playing, name: "Metal Frame Debugger")
        )
        let devon = DiscordUser(
            id: UserID(1100_0000_0000_0005),
            username: "devon_sync",
            globalName: "Devon Brooks",
            accentColor: 0xF0B232,
            bio: "Lock-free SeqLock, LSE atomics, and work-stealing executors.",
            presence: .dnd,
            activity: DiscordActivity(kind: .custom, state: "Deep work • benchmarks running")
        )
        let pulseBot = DiscordUser(
            id: UserID(1100_0000_0000_0006),
            username: "release-bot",
            globalName: "Pulse CI",
            accentColor: 0x5865F2,
            bio: "Automated Embedded Swift macOS & iOS build verifier.",
            isBot: true,
            presence: .online,
            activity: DiscordActivity(kind: .watching, name: "18 Embedded Swift packages")
        )
        let elena = DiscordUser(
            id: UserID(1100_0000_0000_0007),
            username: "elena_codec",
            globalName: "Elena Vance",
            accentColor: 0x9B59B6,
            bio: "AV1, Opus, PNG/WebP, and persistent zlib-stream codecs.",
            presence: .offline
        )

        let allUsers: [UserID: DiscordUser] = [
            me.id: me, maya.id: maya, soren.id: soren, kira.id: kira,
            devon.id: devon, pulseBot.id: pulseBot, elena.id: elena,
        ]

        // Guild IDs
        let gSystems = GuildID(2100_0000_0000_0001)
        let gGraphics = GuildID(2100_0000_0000_0002)
        let gCrypto = GuildID(2100_0000_0000_0003)
        let gLounge = GuildID(2100_0000_0000_0004)

        // Roles for Systems Guild
        let rCore = RoleID(3100_0000_0000_0001)
        let rKernel = RoleID(3100_0000_0000_0002)
        let rBot = RoleID(3100_0000_0000_0003)
        let rEveryone = RoleID(rawValue: gSystems.rawValue)

        let sysRoles: [DiscordRole] = [
            DiscordRole(id: rCore, name: "Core Maintainers", color: 0x5865F2, position: 3, isHoisted: true, isMentionable: true, permissions: .all),
            DiscordRole(id: rKernel, name: "Silicon & SIMD", color: 0x23A55A, position: 2, isHoisted: true, isMentionable: true, permissions: .standardMember),
            DiscordRole(id: rBot, name: "Automation", color: 0x00A8FC, position: 1, isHoisted: true, isMentionable: false, permissions: .standardMember),
            DiscordRole(id: rEveryone, name: "@everyone", color: 0, position: 0, permissions: .standardMember),
        ]

        let guilds: [DiscordGuild] = [
            DiscordGuild(
                id: gSystems,
                name: "Embedded Swift Systems",
                ownerID: me.id,
                descriptionText: "Zero-overhead Embedded Swift, SIMDKit, Sync, Executors, and pure TLS 1.3.",
                memberCount: 7,
                accentHex: 0x5865F2,
                roles: sysRoles,
                boostTier: 3
            ),
            DiscordGuild(
                id: gGraphics,
                name: "Loom & Metal Lab",
                ownerID: kira.id,
                descriptionText: "120Hz glass UI, custom shaders, font shaping, and vector symbols.",
                memberCount: 5,
                accentHex: 0xEB459E,
                roles: [
                    DiscordRole(id: RoleID(3200_0000_0000_0001), name: "Shader Architects", color: 0xEB459E, position: 2, isHoisted: true, permissions: .all),
                    DiscordRole(id: RoleID(rawValue: gGraphics.rawValue), name: "@everyone", color: 0, position: 0, permissions: .standardMember),
                ],
                boostTier: 2
            ),
            DiscordGuild(
                id: gCrypto,
                name: "TLS & Crypto Guild",
                ownerID: soren.id,
                descriptionText: "RFC 8446 TLS 1.3, X25519MLKEM768 post-quantum key exchange, RFC 6455 WebSockets.",
                memberCount: 4,
                accentHex: 0x00A8FC,
                roles: [
                    DiscordRole(id: RoleID(3300_0000_0000_0001), name: "Cryptographers", color: 0x00A8FC, position: 2, isHoisted: true, permissions: .all),
                    DiscordRole(id: RoleID(rawValue: gCrypto.rawValue), name: "@everyone", color: 0, position: 0, permissions: .standardMember),
                ],
                boostTier: 2
            ),
            DiscordGuild(
                id: gLounge,
                name: "Audio & Media Studio",
                ownerID: elena.id,
                descriptionText: "Pure Swift Opus, AV1, HEVC, animated WebP/GIF, and spatial sound.",
                memberCount: 4,
                accentHex: 0x23A55A,
                roles: [
                    DiscordRole(id: RoleID(rawValue: gLounge.rawValue), name: "@everyone", color: 0, position: 0, permissions: .standardMember),
                ],
                boostTier: 1
            ),
        ]

        let folders: [DiscordGuildFolder] = [
            DiscordGuildFolder(id: "core-stack", name: "Core Stack", color: 0x5865F2, guildIDs: [gGraphics, gCrypto]),
        ]

        // Channels for Embedded Swift Systems
        let catInfo = ChannelID(4100_0000_0000_0001)
        let catEng = ChannelID(4100_0000_0000_0002)
        let catVoice = ChannelID(4100_0000_0000_0003)

        let chAnnouncements = ChannelID(4100_0000_0000_0010)
        let chGeneral = ChannelID(4100_0000_0000_0011)
        let chEmbedded = ChannelID(4100_0000_0000_0012)
        let chBenchmarks = ChannelID(4100_0000_0000_0013)
        let chThreadZlib = ChannelID(4100_0000_0000_0014)
        let chVoiceStandup = ChannelID(4100_0000_0000_0020)
        let chVoicePairing = ChannelID(4100_0000_0000_0021)

        // Channels for Loom & Metal Lab
        let catGfx = ChannelID(4200_0000_0000_0001)
        let chShaders = ChannelID(4200_0000_0000_0010)
        let chGlass = ChannelID(4200_0000_0000_0011)
        let chGfxVoice = ChannelID(4200_0000_0000_0020)

        // Channels for TLS & Crypto Guild
        let catCrypto = ChannelID(4300_0000_0000_0001)
        let chGateway = ChannelID(4300_0000_0000_0010)
        let chPQ = ChannelID(4300_0000_0000_0011)

        // Channels for Audio & Media Studio
        let catMedia = ChannelID(4400_0000_0000_0001)
        let chCodecs = ChannelID(4400_0000_0000_0010)

        // DM Channels
        let dmMaya = ChannelID(4900_0000_0000_0001)
        let dmSoren = ChannelID(4900_0000_0000_0002)
        let dmKira = ChannelID(4900_0000_0000_0003)

        let channelsByGuild: [GuildID: [DiscordChannel]] = [
            gSystems: [
                DiscordChannel(id: catInfo, kind: .guildCategory, guildID: gSystems, name: "INFORMATION", position: 0),
                DiscordChannel(id: chAnnouncements, kind: .guildAnnouncement, guildID: gSystems, parentID: catInfo, name: "announcements", topic: "Release milestones, binary size audits, and pure Embedded Swift ecosystem updates.", position: 1),
                DiscordChannel(id: catEng, kind: .guildCategory, guildID: gSystems, name: "ENGINEERING", position: 2),
                DiscordChannel(id: chGeneral, kind: .guildText, guildID: gSystems, parentID: catEng, name: "general", topic: "DiscoTime engineering lounge — pure Embedded Swift over Loom, TLS 1.3, WebSocket & ByteCodecs.", position: 3),
                DiscordChannel(id: chEmbedded, kind: .guildText, guildID: gSystems, parentID: catEng, name: "embedded-swift", topic: "Noncopyable ownership, Span/MutableSpan lifetimes, InlineArray, and zero-Apple-framework audits.", position: 4, unreadCount: 2, mentionCount: 1),
                DiscordChannel(id: chThreadZlib, kind: .publicThread, guildID: gSystems, parentID: chEmbedded, name: "zlib-stream-sliding-window", topic: "32 KiB persistent LZ77 window across Z_SYNC_FLUSH boundaries.", position: 5),
                DiscordChannel(id: chBenchmarks, kind: .guildText, guildID: gSystems, parentID: catEng, name: "benchmarks", topic: "Apple Silicon M-series throughput: SeqLock, AES-GCM, SIMD16 WebSocket masking, HyperVM.", position: 6),
                DiscordChannel(id: catVoice, kind: .guildCategory, guildID: gSystems, name: "VOICE CHANNELS", position: 7),
                DiscordChannel(id: chVoiceStandup, kind: .guildVoice, guildID: gSystems, parentID: catVoice, name: "Architecture Sync", position: 8),
                DiscordChannel(id: chVoicePairing, kind: .guildVoice, guildID: gSystems, parentID: catVoice, name: "Compiler & SIL Pairing", position: 9),
            ],
            gGraphics: [
                DiscordChannel(id: catGfx, kind: .guildCategory, guildID: gGraphics, name: "RENDERING", position: 0),
                DiscordChannel(id: chShaders, kind: .guildText, guildID: gGraphics, parentID: catGfx, name: "metal-shaders", topic: "120Hz Metal pipelines, zero-copy IOSurface textures, and spring physics.", position: 1),
                DiscordChannel(id: chGlass, kind: .guildText, guildID: gGraphics, parentID: catGfx, name: "glass-ui", topic: "Loom declarative views, adaptive layouts, and VectorSymbols.", position: 2),
                DiscordChannel(id: chGfxVoice, kind: .guildVoice, guildID: gGraphics, parentID: catGfx, name: "Frame Review", position: 3),
            ],
            gCrypto: [
                DiscordChannel(id: catCrypto, kind: .guildCategory, guildID: gCrypto, name: "PROTOCOLS", position: 0),
                DiscordChannel(id: chGateway, kind: .guildText, guildID: gCrypto, parentID: catCrypto, name: "gateway-wss", topic: "RFC 6455 WebSocket over TLS 1.3 + persistent zlib-stream.", position: 1),
                DiscordChannel(id: chPQ, kind: .guildText, guildID: gCrypto, parentID: catCrypto, name: "post-quantum", topic: "X25519MLKEM768 hybrid KEM & hardware ARMv8 DIT.", position: 2),
            ],
            gLounge: [
                DiscordChannel(id: catMedia, kind: .guildCategory, guildID: gLounge, name: "CODECS", position: 0),
                DiscordChannel(id: chCodecs, kind: .guildText, guildID: gLounge, parentID: catMedia, name: "opus-av1-webp", topic: "Pure Embedded Swift decoding for GIF, WebP, MP4, AV1, and Opus.", position: 1),
            ],
        ]

        let privateChannels: [DiscordChannel] = [
            DiscordChannel(id: dmMaya, kind: .directMessage, name: "Maya Lin", recipientIDs: [maya.id], unreadCount: 1),
            DiscordChannel(id: dmSoren, kind: .directMessage, name: "Soren Lindqvist", recipientIDs: [soren.id]),
            DiscordChannel(id: dmKira, kind: .directMessage, name: "Kira Takahashi", recipientIDs: [kira.id]),
        ]

        let membersByGuild: [GuildID: [DiscordGuildMember]] = [
            gSystems: [
                DiscordGuildMember(userID: me.id, guildID: gSystems, roleIDs: [rCore]),
                DiscordGuildMember(userID: soren.id, guildID: gSystems, roleIDs: [rCore]),
                DiscordGuildMember(userID: maya.id, guildID: gSystems, roleIDs: [rKernel]),
                DiscordGuildMember(userID: kira.id, guildID: gSystems, roleIDs: [rKernel]),
                DiscordGuildMember(userID: devon.id, guildID: gSystems, roleIDs: [rKernel]),
                DiscordGuildMember(userID: pulseBot.id, guildID: gSystems, roleIDs: [rBot]),
                DiscordGuildMember(userID: elena.id, guildID: gSystems, roleIDs: [rEveryone]),
            ],
            gGraphics: [
                DiscordGuildMember(userID: kira.id, guildID: gGraphics, roleIDs: [RoleID(3200_0000_0000_0001)]),
                DiscordGuildMember(userID: me.id, guildID: gGraphics, roleIDs: []),
                DiscordGuildMember(userID: maya.id, guildID: gGraphics, roleIDs: []),
            ],
            gCrypto: [
                DiscordGuildMember(userID: soren.id, guildID: gCrypto, roleIDs: [RoleID(3300_0000_0000_0001)]),
                DiscordGuildMember(userID: me.id, guildID: gCrypto, roleIDs: []),
                DiscordGuildMember(userID: devon.id, guildID: gCrypto, roleIDs: []),
            ],
            gLounge: [
                DiscordGuildMember(userID: elena.id, guildID: gLounge, roleIDs: []),
                DiscordGuildMember(userID: me.id, guildID: gLounge, roleIDs: []),
            ],
        ]

        let voiceStatesByGuild: [GuildID: [DiscordVoiceState]] = [
            gSystems: [
                DiscordVoiceState(userID: maya.id, channelID: chVoiceStandup, guildID: gSystems, isSpeaking: true),
                DiscordVoiceState(userID: soren.id, channelID: chVoiceStandup, guildID: gSystems, selfStream: true),
                DiscordVoiceState(userID: devon.id, channelID: chVoicePairing, guildID: gSystems, selfMute: true),
            ],
            gGraphics: [
                DiscordVoiceState(userID: kira.id, channelID: chGfxVoice, guildID: gGraphics, selfStream: true),
            ],
        ]

        // Rich Realistic Messages
        let m1 = MessageID(5100_0000_0000_0001)
        let m2 = MessageID(5100_0000_0000_0002)
        let m3 = MessageID(5100_0000_0000_0003)
        let m4 = MessageID(5100_0000_0000_0004)
        let m5 = MessageID(5100_0000_0000_0005)

        let messagesByChannel: [ChannelID: [DiscordMessage]] = [
            chGeneral: [
                DiscordMessage(
                    id: m1,
                    channelID: chGeneral,
                    guildID: gSystems,
                    author: soren,
                    content: "# Welcome to DiscoTime\nEverything rendering in this window is **100% pure Embedded Swift** backed exclusively by our modular library stack: `TLS` (TLS 1.3 + RFC 6455 WebSocket), `CryptoCore` (ARMv8 AES-GCM / SHA-2 / X25519MLKEM768 / SHA-1), `ByteCodecs` (`ZlibStream`), `Sync`, `Executors`, `SIMDKit`, and `Loom`.",
                    timestampText: "2026-12-30T09:14:00Z",
                    isPinned: true,
                    embeds: [
                        DiscordEmbed(
                            title: "DiscoTime Pure Embedded Swift Stack",
                            descriptionText: "Connect a real Discord User or Bot token from the bottom-left Account button (or press **Connect Live**) to switch from this interactive Showcase Workspace to live `wss://gateway.discord.gg/?v=10&encoding=json&compress=zlib-stream`.",
                            url: "https://github.com/414141x0/swift-tls",
                            colorHex: 0x5865F2,
                            authorName: "DiscoCore v10 Engine",
                            footerText: "TLS 1.3 • RFC 6455 • ByteCodecs ZlibStream • Zero Apple Frameworks",
                            fields: [
                                DiscordEmbedField(name: "Transport", value: "Pure TLS 1.3 + SIMD16 WSS", isInline: true),
                                DiscordEmbedField(name: "Compression", value: "32 KiB ZlibStream", isInline: true),
                                DiscordEmbedField(name: "UI & GPU", value: "Loom Metal 120Hz", isInline: true),
                            ]
                        )
                    ],
                    reactions: [
                        DiscordReaction(emojiName: "🚀", count: 8, me: true),
                        DiscordReaction(emojiName: "⚡", count: 5, me: false),
                        DiscordReaction(emojiName: "🔥", count: 4, me: true),
                    ]
                ),
                DiscordMessage(
                    id: m2,
                    channelID: chGeneral,
                    guildID: gSystems,
                    author: maya,
                    content: "Just benchmarked our **16-byte NEON SIMD WebSocket XOR masker** in `swift-tls`! Every outbound frame processes 16 payload bytes per `EOR.16B` instruction with strict memory safety:\n```swift\npublic static func maskPayload(_ payload: inout MutableSpan<UInt8>, mask: InlineArray<4, UInt8>) {\n    let maskVec = SIMD16<UInt8>(mask[0], mask[1], mask[2], mask[3], ...)\n    var raw = payload.mutableBytes\n    while pos &+ 16 <= count {\n        let v = raw.bytes.load(fromByteOffset: pos, as: SIMD16<UInt8>.self) ^ maskVec\n        raw.storeBytes(of: v, toByteOffset: pos, as: SIMD16<UInt8>.self)\n        pos &+= 16\n    }\n}\n```",
                    timestampText: "2026-12-30T09:22:00Z",
                    reactions: [
                        DiscordReaction(emojiName: "💯", count: 6, me: true),
                    ]
                ),
                DiscordMessage(
                    id: m3,
                    channelID: chGeneral,
                    guildID: gSystems,
                    author: maya,
                    content: "Also check <#4100000000000012> — <@1100000000000003> wired `ByteCodecs.ZlibStream` directly into the Gateway loop so multi-frame `00 00 FF FF` compressed `READY` payloads inflate in microseconds with a persistent 32 KiB sliding dictionary.",
                    timestampText: "2026-12-30T09:23:00Z",
                    threadChannelID: chThreadZlib,
                    threadName: "zlib-stream-sliding-window",
                    threadMessageCount: 3
                ),
                DiscordMessage(
                    id: m4,
                    channelID: chGeneral,
                    guildID: gSystems,
                    author: devon,
                    content: "> No `Synchronization`, no `URLSession`, no `Foundation`, no `libz` — every single layer is owned end-to-end.\n\nSecret performance tip: ||`Sync.SeqLock` is 103× faster than stdlib `Mutex` under 8-reader contention, and `Sync.OnceCell` is 180× faster!||",
                    timestampText: "2026-12-30T09:31:00Z",
                    replyTo: DiscordMessageReference(
                        messageID: m2,
                        channelID: chGeneral,
                        guildID: gSystems,
                        previewAuthorName: "Maya Lin",
                        previewExcerpt: "Just benchmarked our 16-byte NEON SIMD WebSocket XOR masker in swift-tls!"
                    ),
                    reactions: [
                        DiscordReaction(emojiName: "👀", count: 3, me: false),
                        DiscordReaction(emojiName: "🧠", count: 4, me: true),
                    ]
                ),
                DiscordMessage(
                    id: m5,
                    channelID: chGeneral,
                    guildID: gSystems,
                    author: pulseBot,
                    content: "All **macOS** & **iOS (`arm64-apple-ios27.0`, `apple-a15`)** Embedded Swift verification targets passed with `-strict-memory-safety -warnings-as-errors`.",
                    timestampText: "2026-12-30T09:45:00Z",
                    embeds: [
                        DiscordEmbed(
                            title: "Build Audit #418 — PASS",
                            descriptionText: "Zero Apple framework imports, strict memory safety, zero external dependencies. Live `wss://gateway.discord.gg` Op 10 HELLO verified over `TLS_AES_128_GCM_SHA256`.",
                            colorHex: 0x23A55A,
                            footerText: "Pulse CI • Embedded Swift 6.5"
                        )
                    ]
                ),
            ],
            chAnnouncements: [
                DiscordMessage(
                    id: MessageID(5100_0000_0000_0101),
                    channelID: chAnnouncements,
                    guildID: gSystems,
                    author: me,
                    content: "## DiscoTime 1.0 Architecture Milestone\nWe just shipped three foundational upgrades across our library suite so every downstream app benefits:\n- `CryptoCore`: added `Insecure.SHA1` for RFC 6455 handshake proofs\n- `ByteCodecs`: added `~Copyable` persistent `ZlibStream` with 32 KiB sliding dictionary & `Z_SYNC_FLUSH`\n- `TLS`: added pure Embedded Swift `WebSocketConnection` + SIMD16 XOR masking + `poll(2)` timeouts + generalized `HTTPSClient.send`",
                    timestampText: "2026-12-30T08:00:00Z",
                    isPinned: true,
                    reactions: [
                        DiscordReaction(emojiName: "🎉", count: 12, me: true),
                        DiscordReaction(emojiName: "❤️", count: 7, me: false),
                    ]
                ),
            ],
            chEmbedded: [
                DiscordMessage(
                    id: MessageID(5100_0000_0000_0201),
                    channelID: chEmbedded,
                    guildID: gSystems,
                    author: soren,
                    content: "<@1100000000000001> phantom-typed `TaggedID<IDTag.Channel>` + `SmallUTF8<64>` cut heap traffic per `READY` event by >70% while making it impossible to pass a `GuildID` where a `ChannelID` is expected.",
                    timestampText: "2026-12-30T09:10:00Z",
                    reactions: [DiscordReaction(emojiName: "✨", count: 5, me: true)]
                ),
                DiscordMessage(
                    id: MessageID(5100_0000_0000_0202),
                    channelID: chEmbedded,
                    guildID: gSystems,
                    author: kira,
                    content: "And `PermissionResolver.effectivePermissions` runs 100% stack-only over `Span<RoleID>` and `Span<PermissionOverwrite>` — zero temporary arrays when sorting channels in the sidebar.",
                    timestampText: "2026-12-30T09:18:00Z"
                ),
            ],
            chThreadZlib: [
                DiscordMessage(
                    id: MessageID(5100_0000_0000_0250),
                    channelID: chThreadZlib,
                    guildID: gSystems,
                    author: elena,
                    content: "Because RFC 1951 `Z_SYNC_FLUSH` emits an empty byte-aligned stored block (`00 00 FF FF`), `InflateStream` lands cleanly in `.between` state — so retaining the trailing `32,768` bytes of output is *all* that is needed across WebSocket frames!",
                    timestampText: "2026-12-30T09:26:00Z",
                    reactions: [DiscordReaction(emojiName: "🔥", count: 4, me: true)]
                ),
            ],
            chBenchmarks: [
                DiscordMessage(
                    id: MessageID(5100_0000_0000_0301),
                    channelID: chBenchmarks,
                    guildID: gSystems,
                    author: devon,
                    content: "Latest Apple M1 Release numbers across our suite:\n```text\nSync.SeqLock (8 readers):     1.21 ms  (103.1x faster than stdlib Mutex)\nSync.OnceCell (8 readers):    0.69 ms  (179.8x faster than stdlib Mutex)\nSync.Mutex (2T contended):   18.20 ms  (2.38x faster than stdlib Mutex)\nCryptoCore AES-256-GCM:      ARMv8 AESE/AESMC + 4-way PMULL GHASH\nTLS WebSocket Masking:       SIMD16<UInt8> NEON EOR (16 B/iter)\n```",
                    timestampText: "2026-12-30T09:35:00Z",
                    isPinned: true
                ),
            ],
            chShaders: [
                DiscordMessage(
                    id: MessageID(5100_0000_0000_0401),
                    channelID: chShaders,
                    guildID: gGraphics,
                    author: kira,
                    content: "Loom's glass renderer composites the guild rail, channel sidebar, and floating lightboxes in a single Metal pass with spring-interpolated selection pills.",
                    timestampText: "2026-12-30T08:50:00Z",
                    reactions: [DiscordReaction(emojiName: "🎨", count: 5, me: true)]
                ),
            ],
            chGlass: [
                DiscordMessage(
                    id: MessageID(5100_0000_0000_0402),
                    channelID: chGlass,
                    guildID: gGraphics,
                    author: kira,
                    content: "Try switching the live Accent Theme in **Appearance Settings** — Blurple, Midnight, Emerald, Rose, Amber, and Graphite propagate straight into `Loom.UI.setAccent` instantaneously.",
                    timestampText: "2026-12-30T09:05:00Z"
                ),
            ],
            chGateway: [
                DiscordMessage(
                    id: MessageID(5100_0000_0000_0501),
                    channelID: chGateway,
                    guildID: gCrypto,
                    author: soren,
                    content: "Our `WebSocketConnection` explicitly negotiates `ALPN: [\"http/1.1\"]` on `TLSConfiguration` so Cloudflare / Discord edge servers always speak HTTP/1.1 `101 Switching Protocols` cleanly, and verifies `Sec-WebSocket-Accept` via `constantTimeEqual`.",
                    timestampText: "2026-12-30T09:12:00Z"
                ),
            ],
            chPQ: [
                DiscordMessage(
                    id: MessageID(5100_0000_0000_0502),
                    channelID: chPQ,
                    guildID: gCrypto,
                    author: soren,
                    content: "`TLSClientSession` supports `X25519MLKEM768` (`0x11EC`) hybrid post-quantum key exchange using FIPS 203 `MLKEM768` + constant-time `Curve25519` inside `TimingSafeScope` (`PSTATE.DIT`).",
                    timestampText: "2026-12-30T09:19:00Z"
                ),
            ],
            chCodecs: [
                DiscordMessage(
                    id: MessageID(5100_0000_0000_0601),
                    channelID: chCodecs,
                    guildID: gLounge,
                    author: elena,
                    content: "`swift-media` and `ImageCodecs` decode animated GIFs, animated WebPs, PNG/JPEG/HEIC, and MP4/WebM/Opus streams completely in pure Embedded Swift!",
                    timestampText: "2026-12-30T09:00:00Z"
                ),
            ],
            dmMaya: [
                DiscordMessage(
                    id: MessageID(5100_0000_0000_0901),
                    channelID: dmMaya,
                    author: maya,
                    content: "Hey! Have you tried sending a message here or hitting `⌘K` for the Quick Switcher? Everything works immediately in Showcase mode, and when you connect your Discord token it switches straight to live Gateway v10.",
                    timestampText: "2026-12-30T09:40:00Z",
                    reactions: [DiscordReaction(emojiName: "👋", count: 2, me: true)]
                ),
            ],
            dmSoren: [
                DiscordMessage(
                    id: MessageID(5100_0000_0000_0902),
                    channelID: dmSoren,
                    author: soren,
                    content: "Live probe against `wss://gateway.discord.gg/?v=10&encoding=json&compress=zlib-stream` returned `heartbeat_interval: 41250` on the very first handshake!",
                    timestampText: "2026-12-30T09:28:00Z"
                ),
            ],
            dmKira: [
                DiscordMessage(
                    id: MessageID(5100_0000_0000_0903),
                    channelID: dmKira,
                    author: kira,
                    content: "Let me know how the channel rail and member list look on your display — we can fine-tune density anytime in Appearance.",
                    timestampText: "2026-12-30T08:55:00Z"
                ),
            ],
        ]

        return Seed(
            currentUser: me,
            users: allUsers,
            guilds: guilds,
            guildFolders: folders,
            channelsByGuild: channelsByGuild,
            membersByGuild: membersByGuild,
            voiceStatesByGuild: voiceStatesByGuild,
            privateChannels: privateChannels,
            messagesByChannel: messagesByChannel
        )
    }
}
