// The app in Embedded Swift, without a window: somebody looks around in the demo, signs in to a Discord that is in here, and writes.
// `Tools/audit.sh` builds and runs it.

import DiscoCore
import DiscoUI
import Executors
import FontLayout
import Loom
import LoomFlow
import LoomSystem
import LoomViews
import TLS
import TLSCore
import TLSTypes

@main struct Main {
    static func main() async {
        guard let path = Process.arguments.last, let bytes = Files.read(path), let font = try? TextFont(data: bytes) else { Process.fail("There is no font") }
        let store = DiscoStore(transport: { r throws(TLSError) in
            if !r.url.hasSuffix("/users/@me") { throw .connectFailed }
            return HTTPSResponse(statusCode: 200, body: Array(#"{"id":"1","username":"me"}"#.utf8), cipherSuite: .aes128GCMSHA256)
        }, listens: false)
        for width: Float in [1280, 390] {
            var ui = UI(fonts: { _ in FontCascade(font) }) { $0.show { DiscoRootView(store: store) } }, time = 0.0
            func shows(_ text: String) async -> Bool {
                let part = Array(text.utf8)
                for _ in 0..<100 {
                    for _ in 0..<10 { time += 0.05; _ = ui.update(width: width, height: 820, scale: 2, time: time) }
                    for e in ui.outline().elements {
                        let all = Array(e.label.utf8)
                        if all.indices.contains(where: { all[$0...].starts(with: part) }) { return true }
                    }
                    _ = await Executors.sleep(seconds: 0.01)
                }
                return false
            }
            func expect(_ text: String) async { if !(await shows(text)) { for e in ui.outline().elements { print(e.label) }; Process.fail("There is no \(text) at a width of \(Int(width))") } }
            await expect("bindings")
            guard let general = store.workspace.find("general").first else { Process.fail("There is no channel") }
            store.open(general.id)
            await expect("let sheets")
            await expect("Humidity")
            store.write("Hello from Embedded Swift")
            store.send()
            await expect("Hello from Embedded Swift")
            store.signIn(DiscordSession(token: "secret"))
            await expect("Welcome, me")
            store.signOut()
            await expect("This is a demo")
        }
        print("DiscoTime in Embedded Swift: right")
    }
}
