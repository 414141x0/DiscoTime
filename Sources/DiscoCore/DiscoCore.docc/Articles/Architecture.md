# DiscoTime Architecture

How `DiscoCore` and `DiscoUI` compose our pure Embedded Swift libraries from raw sockets and SIMD intrinsics up to a 120Hz Metal desktop & iOS Discord client.

## Layered Dependency Graph

Every layer owns a single crisp responsibility with zero redundant abstractions:

| Layer | Library / Module | Responsibility |
| :--- | :--- | :--- |
| Concurrency & Atomics | `Sync` + `Executors` + `Parallel` | Depth-gated adaptive `Mutex`, lock-free `SeqLock`, work-stealing cooperative pool, Embedded Darwin PAL, multi-core `Parallel.map` |
| Vectorization & Compression | `SIMDKit` + `ByteCodecs` | 16-byte NEON byte scanning, 16-byte WebSocket XOR masking, persistent 32 KiB `ZlibStream` (`Z_SYNC_FLUSH`) |
| Cryptography & PKI | `ASN1` + `CryptoCore` + `CryptoX509` | Hardware ARMv8 AES-GCM / SHA-2 / X25519 / ML-KEM-768, `Insecure.SHA1` (RFC 6455), `SIMDBase64`, X.509v3 trust verification |
| Transport & Framing | `TLSTypes` + `TLSCore` + `TLS` | Sans-I/O RFC 8446 TLS 1.3, `poll(2)`-backed `TLSConnection`, `HTTPSClient`, RFC 6455 `WebSocketConnection` |
| Discord Protocol Engine | `DiscoCore` | Snowflakes, Permissions, SIMD JSON, Discord Markdown AST, REST v10 + Rate Limiter, Live Gateway v10, Multi-core Media Cache |
| Adaptive Metal UI | `Loom` + `LoomViews` + `LoomMedia` + `DiscoUI` | Guild Rail, Collapsible Channel Sidebar, Grouped Message Timeline, Lightbox, Member List, Pinned/Search/Quick Switcher |

## Data & Concurrency Flow

1. **Gateway Worker (`DiscordGatewayClient`)**: Owns a single `~Copyable` `WebSocketConnection` and persistent `ZlibStream`. Every 80 ms poll tick flushes queued ``GatewayCommand`` items, maintains jittered heartbeats + RTT latency measurements, and pushes decoded ``GatewayEvent`` values into a `Sync.Mutex` ring.
2. **REST & Media Pipeline (`DiscordRESTClient` + `DiscoMediaDecoder`)**: All REST requests coordinate through ``DiscordRateLimiter`` (`X-RateLimit-Bucket` + 429 retry windows). Avatars, server icons, and attachments decode concurrently across CPU cores via `Parallel.map` and `ImageCodecs` (animated GIF/WebP).
3. **Reactive UI (`DiscoStore` + `DiscoUI`)**: Drains Gateway events on `MainActor`, applies optimistic sends/reactions immediately, and re-renders only modified Loom subtrees at display refresh rate.
