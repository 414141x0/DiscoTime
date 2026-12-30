# DiscoTime

A high-performance, pure **Embedded Swift** Discord client for macOS, iPadOS, and iOS built **exclusively** on our self-contained library ecosystem — zero Apple frameworks (`Foundation`, `URLSession`, `SwiftUI`, `AppKit`, `UIKit`, `CryptoKit`, `Security`, `Compression`, `Synchronization`) in core or UI Swift code, zero `/usr/bin/curl`, zero external third-party packages, and zero `unsafe` Swift.

## Architecture

- **`DiscoCore`** ([DocC](Sources/DiscoCore/DiscoCore.docc/DiscoCore.md)):
  - 64-bit `Snowflake` and compile-time phantom-typed `TaggedID` (`GuildID`, `ChannelID`, `MessageID`, `UserID`, `RoleID`, `EmojiID`, `AttachmentID`).
  - Stack-only 64-bit `PermissionSet` and `PermissionResolver` (`@everyone` → role → member overwrites).
  - Non-escapable `ByteCursor` & `JSONReader` accelerated with `SIMDKit` 16-byte NEON scanning.
  - Pure Embedded Swift Discord Markdown AST (`DiscordMarkdownParser`) supporting headings, fenced code blocks, blockquotes, interactive `||spoilers||`, mentions, custom emoji, timestamps, and links.
  - Live Discord API v10 REST client (`DiscordRESTClient`) over `swift-tls` `HTTPSClient` + `SIMDBase64` `X-Super-Properties` + `Sync.Mutex`-coordinated `DiscordRateLimiter`.
  - Live Discord Gateway v10 WebSocket engine (`DiscordGatewayClient`) over `swift-tls` `WebSocketConnection` (16-byte NEON SIMD XOR masking, `CryptoCore.Insecure.SHA1` handshake proof, `poll(2)` multiplexing) + `ByteCodecs.ZlibStream` persistent 32 KiB `zlib-stream` decompression.
  - Multi-core `Parallel` CDN download + `ImageCodecs` animated GIF/WebP & `Loom.Photo` decoding + `~/Downloads` saving.
- **`DiscoUI`** ([DocC](Sources/DiscoUI/DiscoUI.docc/DiscoUI.md)):
  - Adaptive 4-column desktop workspace (72px Server Rail with folders & unread pills, 256px Channel/DM/Voice Sidebar with live voice participants & presence dock, grouped Message Timeline with code cards, embeds, reactions, replies, spoilers & Enter-to-send composer, and collapsible Members / Pinned / Search drawers) plus compact iPhone tabs.
  - Instant `⌘K` Quick Switcher, User Profile Inspector, full-screen zoomable Media Lightbox, 6 live Accent Themes (`Loom.UI.setAccent`), and a built-in Live Discord Gateway TLS 1.3 + WSS + `ZlibStream` probe.

## Verification & Launch

```zsh
# 1. Pure Embedded Swift audit (macOS + iOS arm64-apple-ios27.0 + live Discord Gateway WSS probe + UI layout)
zsh Tools/audit.sh all

# 2. Build & launch native macOS Metal desktop app
zsh Tools/run.sh
```
