// Starts the app.

import DiscoUI
import LoomApple
import LoomSystem
import LoomViews

@main struct DiscoTime: App {
    private let store = DiscoStore()
    // Conversations are private: agents see and use them only if somebody has started the app that way.
    static var agents: Program.Agents { Process.arguments.contains("--agents") ? .allowed : .none }
    var body: some Scene { WindowGroup("DiscoTime", width: 1280, height: 820) { [store] in DiscoRootView(store: store) } }
}
