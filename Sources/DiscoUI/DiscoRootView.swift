// DiscoRootView.swift — Adaptive macOS / iPadOS / iOS Discord client root, live Loom accent bridge,
// Live Discord Gateway & Token Connection Sheet, Appearance & Pure Embedded Stack Settings, and Lightbox.

public import DiscoCore
import Loom
public import LoomViews
import VectorSymbols

// MARK: - Live Loom Accent & Services Bridge

/// Synchronizes the user's chosen accent color into `Loom.UI` and binds clipboard/URL services.
private struct DiscoLoomBridge: Primitive {
    let accent: Color
    let onBindServices: (Services) -> Void

    func _make(_ box: Box, _ ui: inout UI) {
        ui.setAccent(accent)
        onBindServices(ui.services)
    }
}

// MARK: - Live Discord Account & Gateway Diagnostics Sheet

struct ConnectDiscordSheetView: View {
    let store: DiscoStore
    @State private var tokenInput: String = ""
    @State private var authKind: DiscordAuthKind = .user
    @State private var initialized: Bool = false

    var body: AnyView {
        AnyView(VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Connect Live Discord").font(.heading)
                Spacer()
                Button("Done") { store.showConnectSheet = false }
                    .buttonStyle(.borderless)
            }

            // Live Gateway Status Card
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(store.isLiveConnected ? Color(0x23A55A) : store.accentColor)
                        .frame(width: 9, height: 9)
                    Text(store.isLiveConnected ? "Connected Live (\(store.gatewayState.statusLabel))" : "Showcase Workspace Active")
                        .font(TextLook(14, Typeface(weight: 650)))
                    Spacer()
                    if store.isLiveConnected {
                        Button("Disconnect") { store.disconnectLive() }
                            .buttonStyle(.borderless)
                    }
                }
                Text("Powered by our pure Embedded Swift stack: TLS 1.3 (CryptoCore ARMv8 AES-GCM + X25519MLKEM768) → RFC 6455 WebSocket (SIMD16 XOR masking) → ByteCodecs 32 KiB ZlibStream.")
                    .font(.caption)
                    .secondary()
            }
            .padding(12)
            .glass(.hollow, radius: 12)

            // Token Auth Form
            VStack(alignment: .leading, spacing: 8) {
                Picker("Credential Type", selection: $authKind, options: DiscordAuthKind.allCases)
                SecureField(
                    authKind == .user ? "Paste Discord User Token" : "Paste Discord Bot Token",
                    text: $tokenInput
                )
                .onSubmit { store.triggerConnectLive(token: tokenInput, authKind: authKind) }

                HStack(spacing: 10) {
                    Button(store.isConnectingLive ? "Connecting…" : "Connect Live Gateway", symbol: .bolt) {
                        store.triggerConnectLive(token: tokenInput, authKind: authKind)
                    }
                    .buttonStyle(.prominent)
                    .disabled(store.isConnectingLive || tokenInput.isEmpty)

                    Button(store.isProbingGateway ? "Probing…" : "Probe Live Gateway", symbol: .wave) {
                        store.triggerGatewayProbe()
                    }
                    .disabled(store.isProbingGateway)

                    Spacer()
                }
            }

            if !store.authFeedback.isEmpty {
                Text(store.authFeedback)
                    .font(.caption)
                    .foregroundStyle(Color(0xF0B232))
            }

            if !store.probeSummary.isEmpty {
                HStack(spacing: 8) {
                    Image(.checkCircle).symbolStyle(.symbol(14).color(Color(0x23A55A)))
                    Text(store.probeSummary)
                        .font(.caption)
                        .monospacedDigit()
                }
                .padding(10)
                .glass(.hollow, radius: 10)
            }
        }
        .frame(width: 520)
        .onAppear {
            if !initialized {
                initialized = true
                authKind = store.session.authKind
                tokenInput = store.session.token
            }
        })
    }
}

// MARK: - Appearance & Embedded Stack Settings Sheet

struct DiscoSettingsSheetView: View {
    let store: DiscoStore

    var body: AnyView {
        let densityBinding = Binding<DiscoMessageDensity>(
            get: { store.density },
            set: { store.density = $0 }
        )

        return AnyView(VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Appearance & Engine").font(.heading)
                Spacer()
                Button("Done") { store.showSettingsSheet = false }
                    .buttonStyle(.borderless)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Accent Theme").font(.caption).fontWeight(650).secondary()
                    Spacer()
                    Text(store.themePreset.description)
                        .font(.caption)
                        .foregroundStyle(store.accentColor)
                }

                HStack(spacing: 12) {
                    ForEach(DiscoThemePreset.allCases, id: \.self) { preset in
                        let selected = store.themePreset == preset
                        Button(preset.description, action: {
                            store.themePreset = preset
                            store.showToast("Theme: \(preset.description)", symbol: .wand)
                        }) {
                            ZStack {
                                Circle()
                                    .fill(Color(preset.accentHex))
                                    .frame(width: 30, height: 30)
                                if selected {
                                    Image(.check).symbolStyle(.symbol(13).bold.color(Color.white))
                                }
                            }
                            .frame(width: 36, height: 36)
                            .border(selected ? Color(preset.accentHex) : Color.clear, width: 2, radius: 18)
                        }
                        .buttonStyle(.bare)
                        .help(preset.description)
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Message Density").font(.caption).fontWeight(650).secondary()
                Picker("Message Density", selection: densityBinding, options: DiscoMessageDensity.allCases)
                Toggle("Auto-play animated GIF & WebP attachments", isOn: store.$autoPlayGIFs)
            }

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Text("Embedded Swift Stack").font(.caption).fontWeight(650).secondary()
                Text("Sync • Executors • Parallel • SIMDKit • ByteCodecs • ImageCodecs • CryptoCore • CryptoX509 • TLS • WebSocket • Loom • LoomMedia • VectorSymbols")
                    .font(.caption)
                    .secondary()
            }
        }
        .frame(width: 460))
    }
}

// MARK: - Adaptive DiscoTime Root View

/// Adaptive root view for **DiscoTime** supporting macOS / iPadOS multi-pane layout and iOS compact tabs.
public struct DiscoRootView: View {
    @Environment({ $0.isNarrow }) private var isNarrow
    @State private var store: DiscoStore

    /// Creates the interactive DiscoTime root interface.
    @export(interface)
    public init() {
        _store = State(wrappedValue: DiscoStore())
    }

    /// Creates the root interface backed by a caller-configured ``DiscoStore`` (for verification/tests).
    @export(interface)
    public init(store: DiscoStore) {
        _store = State(wrappedValue: store)
    }

    @export(interface)
    public var body: AnyView {
        let base = AnyView(ZStack {
            DiscoLoomBridge(accent: store.accentColor) { services in
                store.bindServices(services)
            }

            if isNarrow {
                narrowLayout
            } else {
                wideLayout
            }

            if store.showLightbox {
                DiscoMediaLightboxOverlay(store: store)
            }
        }
        .toasts(store.$toasts, seconds: 3.5)
        .sheet("Quick Switcher", isPresented: store.$showQuickSwitcher) {
            QuickSwitcherSheetView(store: store)
        }
        .sheet("Connect Live Discord", isPresented: store.$showConnectSheet) {
            ConnectDiscordSheetView(store: store)
        }
        .sheet("Settings", isPresented: store.$showSettingsSheet) {
            DiscoSettingsSheetView(store: store)
        }
        .sheet(
            "User Profile",
            isPresented: Binding(
                get: { store.inspectedUser != nil },
                set: { if !$0 { store.inspectedUser = nil } }
            )
        ) {
            if let user = store.inspectedUser {
                UserProfileSheetView(user: user, store: store)
            }
        })

        if store.runsBackgroundTasks {
            return AnyView(
                base
                    .task(id: store.workSeq) {
                        await store.processPendingWork()
                    }
                    .task(id: store.mediaSeq) {
                        await store.processMediaQueue()
                    }
                    .task(id: store.videoSeq) {
                        await store.processVideoQueue()
                    }
                    .after(store.isLiveConnected ? 0.12 : nil, id: store.gatewayPollTick) {
                        store.drainGatewayEvents()
                        store.gatewayPollTick &+= 1
                    }
            )
        }
        return base
    }

    /// Classic desktop 4-column Discord workspace: Server Rail + Channel Sidebar + Chat Timeline + Contextual Drawer.
    private var wideLayout: AnyView {
        AnyView(HStack(spacing: 0) {
            GuildRailView(store: store)
            ChannelSidebarView(store: store)
            MessageTimelineView(store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if store.rightDrawer != .none {
                Divider()
                DiscoRightDrawerView(store: store)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity))
    }

    /// Compact iPhone tab workspace sharing the exact same store and views.
    private var narrowLayout: AnyView {
        AnyView(TabView {
            Tab("Servers", symbol: .house) {
                HStack(spacing: 0) {
                    GuildRailView(store: store)
                    ChannelSidebarView(store: store)
                        .frame(maxWidth: .infinity)
                }
            }
            Tab("Chat", symbol: .chat) {
                MessageTimelineView(store: store)
            }
            Tab("Members", symbol: .people) {
                DiscoRightDrawerView(store: store)
                    .onAppear { store.rightDrawer = .members }
            }
            Tab("Account", symbol: .bolt) {
                VStack(alignment: .leading, spacing: 14) {
                    ConnectDiscordSheetView(store: store)
                    Spacer()
                }
                .padding(16)
            }
        })
    }
}
