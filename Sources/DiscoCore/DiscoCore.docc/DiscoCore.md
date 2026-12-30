# ``DiscoCore``

Pure Embedded Swift Discord API v10 protocol, Gateway WebSocket, SIMD JSON, Markdown, Permission, and Media engine built exclusively on our self-contained library suite.

## Overview

`DiscoCore` implements the complete headless Discord protocol stack with **zero Apple frameworks** (`Foundation`, `URLSession`, `Security`, `CryptoKit`, `Compression` are never imported), **zero `/usr/bin/curl`**, and **zero `unsafe` Swift**:

- **Zero-Allocation Primitives**: 64-bit ``Snowflake`` identifiers with compile-time phantom tags (``GuildID``, ``ChannelID``, ``MessageID``, ``UserID``, ``RoleID``), stack-allocated generic-int ``SmallUTF8`` and ``InlineRing``, and 64-bit ``PermissionSet`` + ``PermissionResolver``.
- **SIMD-Accelerated JSON & Markdown**: Non-escapable ``JSONReader`` over ``ByteCursor`` using 16-byte `SIMDKit` NEON scans, paired with ``DiscordMarkdownParser`` converting Discord formatting (code fences, blockquotes, interactive spoilers, mentions, custom emoji, timestamps, links) directly into `Loom.RichText` and ``DiscordMarkdownBlock``.
- **Live TLS 1.3 REST & Rate Limiting**: ``DiscordRESTClient`` communicates directly over `swift-tls` ``HTTPSClient`` with `ASN1.SIMDBase64`-encoded `X-Super-Properties` and a `Sync.Mutex`-coordinated ``DiscordRateLimiter`` respecting `X-RateLimit-Bucket` and global 429 windows.
- **Live RFC 6455 Gateway v10**: ``DiscordGatewayClient`` runs a persistent `wss://` connection over `TLS.WebSocketConnection` (16-byte SIMD XOR masking + constant-time SHA-1 handshake verification) with `ByteCodecs.ZlibStream` persistent 32 KiB `zlib-stream` decompression, jittered heartbeats, `IDENTIFY`/`RESUME`, Op 14 lazy guild subscriptions, and live dispatch streaming.
- **Multi-Core Media Pipeline**: ``DiscoMediaDecoder`` and ``DiscoMediaCache`` combine `Parallel` multi-core downloads, `ImageCodecs` multi-frame animated GIF/WebP decoding, `Loom.Photo`, and `LoomSystem.Files`.

## Topics

### Architecture
- <doc:Architecture>

### Identifiers, Permissions & Containers
- ``Snowflake``
- ``TaggedID``
- ``PermissionSet``
- ``PermissionOverwrite``
- ``PermissionResolver``
- ``ByteCursor``
- ``SmallUTF8``
- ``InlineRing``
- ``DiscoError``

### Discord Domain Models
- ``DiscordSession``
- ``DiscordAuthKind``
- ``GatewayConnectionState``
- ``DiscordUser``
- ``DiscordGuild``
- ``DiscordGuildFolder``
- ``DiscordRole``
- ``DiscordGuildMember``
- ``DiscordChannel``
- ``DiscordChannelKind``
- ``DiscordMessage``
- ``DiscordAttachment``
- ``DiscordEmbed``
- ``DiscordReaction``
- ``DiscordVoiceState``
- ``TypingEntry``

### Networking, Gateway & Parsing
- ``DiscordRESTClient``
- ``DiscordRateLimiter``
- ``DiscordGatewayClient``
- ``GatewayCommand``
- ``GatewayEvent``
- ``GatewayProbeResult``
- ``JSONReader``
- ``JSONWriter``
- ``DiscordJSON``
- ``DiscordMarkdownParser``
- ``DiscordMarkdownBlock``

### Media & Showcase Workspace
- ``DecodedMediaAsset``
- ``DiscoMediaDecoder``
- ``DiscoMediaCache``
- ``DiscoFileSaver``
- ``DiscoShowcaseWorkspace``
