// The whole app: servers, channels, messages and people side by side where there is room for them, and one after the other where there isn't.

import DiscoCore
import Loom
public import LoomViews
import VectorSymbols

/// Gives the store what only the interface can do, and the interface its colour.
private struct Bridge: Primitive {
    let store: DiscoStore, accent: Color
    func _make(_ box: Box, _ ui: inout UI) { ui.setAccent(accent); store.services = ui.services }
}

/// The colours of the grounds.
struct Grounds {
    let isDark: Bool
    var rail: Color { Color(isDark ? 0x131418 : 0xDFE2E8) }
    var side: Color { Color(isDark ? 0x1B1C21 : 0xEEF0F4) }
    var main: Color { Color(isDark ? 0x24252B : 0xFFFFFF) }
    var raised: Color { Color(isDark ? 0x2F3038 : 0xFFFFFF) }
    var strong: Color { Color(isDark ? 0xF2F3F5 : 0x0E0F12) }
    /// For what is less important, and still has to be read.
    var quiet: Color { Color(isDark ? 0xA6ACB8 : 0x565A66) }
    /// For what has gone wrong, as text.
    var alert: Color { Color(isDark ? 0xFF9A9A : 0xB3232B) }
    /// The ground under white text.
    static let danger = Color(0xD83A41)
}

/// Everything there is of DiscoTime.
public struct DiscoRootView: View {
    @Environment({ $0.isNarrow }) private var isNarrow
    @Environment({ $0.colorScheme }) private var scheme
    private let store: DiscoStore

    /// - Parameter store: Has to be kept by whoever makes this.
    public init(store: DiscoStore) { self.store = store }

    public var body: some View {
        ZStack {
            Bridge(store: store, accent: store.accent)
            if isNarrow { narrow } else { wide }
            if !store.lightbox.isEmpty { Lightbox(store: store) }
        }
        .toasts(store.$toasts)
        .sheet("Sign In", isPresented: store.$showsSignIn) { SignInSheet(store: store) }
        .sheet("Settings", isPresented: store.$showsSettings) { SettingsSheet(store: store) }
        .sheet("Go To", isPresented: store.$showsSwitcher) { SwitcherSheet(store: store) }
        .sheet("Profile", isPresented: Binding(get: { store.profile != nil }, set: { if !$0 { store.profile = nil } })) {
            if let id = store.profile { ProfileSheet(id: id, store: store) }
        }
        .alert("Delete this message?", isPresented: Binding(get: { store.deleting != nil }, set: { if !$0 { store.deleting = nil } }), message: "Nobody can bring it back.") {
            Button("Delete", role: .destructive) { if let m = store.deleting { store.delete(m) }; store.deleting = nil }
            Button("Cancel") { store.deleting = nil }
        }
    }

    private var grounds: Grounds { Grounds(isDark: scheme == .dark) }
    private var wide: some View {
        HStack(spacing: 0) {
            ServerRail(store: store)
            ChannelSidebar(store: store).frame(width: 248)
            MessagesView(store: store).frame(maxWidth: .infinity, maxHeight: .infinity)
            if store.drawer != .none { DrawerView(store: store).frame(width: 264).background(grounds.side) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    @ViewBuilder private var narrow: some View {
        if store.showsMessages {
            MessagesView(store: store).frame(maxWidth: .infinity, maxHeight: .infinity).transition(.offset(x: 40).combined(with: .opacity))
                .sheet("Panel", isPresented: store.$isDrawerOver) { DrawerView(store: store).frame(height: 560) }
        } else {
            HStack(spacing: 0) {
                ServerRail(store: store)
                ChannelSidebar(store: store).frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
