// DiscoApp/main.swift — Thin macOS Metal launcher hosting DiscoRootView via LoomApple
// and executing Swift Concurrency tasks on our work-stealing `Executors` scheduler.

import DiscoUI
import Executors
import Loom
import LoomApple
import LoomViews

Executors.install()

Program.run("DiscoTime", agents: .allowed) { app in
    app.window("DiscoTime", width: 1360, height: 860) { ui in
        ui.show { DiscoRootView() }
    }
}
