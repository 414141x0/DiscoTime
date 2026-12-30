# ``DiscoUI``

Adaptive macOS, iPadOS, and iOS Discord user interface built in pure Embedded Swift over `Loom`, `LoomViews`, `LoomMedia`, `VectorSymbols`, and ``DiscoCore``.

## Overview

`DiscoUI` delivers a multi-pane Discord desktop experience and compact mobile tab experience with zero Apple UI frameworks (`SwiftUI`, `AppKit`, and `UIKit` are never imported):

- **4-Column Desktop Workspace**: 72px Guild Rail with collapsible server folders and unread/mention pills (`GuildRailView`), 256px Channel/DM/Voice Sidebar with live voice participants and presence dock (`ChannelSidebarView`), grouped Message Timeline with Discord Markdown, code blocks, interactive spoilers, rich embeds, animated GIF/WebP & `LoomMedia` video playback, reactions, and Enter-to-send composer (`MessageTimelineView`), and collapsible Members / Pinned / Search drawers (`DiscoRightDrawerView`).
- **Reactive State Store**: ``DiscoStore`` uses `@Shared` reactive storage, dispatches network & media work across `Executors` and `Parallel`, drains live ``DiscordGatewayClient`` frames on `MainActor`, and synchronizes live accent themes directly into `Loom.UI.setAccent`.
- **Keyboard & Diagnostics**: Instant `⌘K` Quick Switcher, context menus, floating glass toasts, full-screen zoomable media lightbox, and a built-in live Discord Gateway TLS 1.3 + RFC 6455 + `ZlibStream` probe.

## Topics

### Root & Store
- ``DiscoRootView``
- ``DiscoStore``
- ``DiscoThemePreset``
- ``DiscoMessageDensity``
- ``DiscoRightDrawer``
