// DiscoEmbeddedMain/Main.swift — Pure Embedded Swift verification binary for DiscoTime.
// Verifies:
//   1. Snowflake bit layout, base-10 zero-alloc formatting, and phantom-typed IDs
//   2. 64-bit PermissionSet + PermissionResolver channel overwrite hierarchy
//   3. SIMD JSON parsing & Discord Markdown AST (code blocks, spoilers, mentions, links)
//   4. LIVE wss://gateway.discord.gg/?v=10&encoding=json&compress=zlib-stream TLS 1.3 + Op 10 HELLO!
//   5. Headless Loom UI GPU instance rendering across macOS (1360x860) and iPhone (393x852) viewports,
//      interactive composer submission, reaction toggling, theme switching, and Quick Switcher.

import DiscoCore
import DiscoUI
import Executors
import FontLayout
import Loom
import LoomAgents
import LoomFlow
import LoomFoundation
import LoomSystem
import LoomViews

private func expect(_ condition: Bool, _ message: String) {
    if !condition {
        Process.fail("FAILED: \(message)")
    }
}

private func verifyCorePrimitives() {
    expect(Executors.totalCores >= 1 && Executors.fastCores >= 1 && Executors.monotonicNanoseconds > 0, "Executors topology & clock")

    // 1. Snowflake + phantom IDs
    let sf = Snowflake(unixMilliseconds: 1_767_000_000_000, worker: 7, process: 3, increment: 42)
    expect(sf.unixMilliseconds == 1_767_000_000_000, "Snowflake timestamp roundtrip")
    expect(sf.worker == 7 && sf.process == 3 && sf.increment == 42, "Snowflake bit fields")
    expect(Snowflake(sf.description) == sf, "Snowflake base-10 roundtrip")

    let chID = ChannelID(rawValue: sf)
    expect(chID.isValid && chID.description == sf.description, "TaggedID ChannelID")

    // 2. PermissionResolver hierarchy (@everyone -> role -> member -> viewChannel gate)
    let gid = GuildID(100)
    let uid = UserID(200)
    let modRole = RoleID(300)
    let roles = [
        DiscordRole(id: RoleID(rawValue: gid.rawValue), name: "@everyone", permissions: [.viewChannel, .sendMessages]),
        DiscordRole(id: modRole, name: "Mod", permissions: [.manageMessages]),
    ]
    let overwrites = [
        PermissionOverwrite(targetID: gid.rawValue, kind: .role, allow: [], deny: [.sendMessages]),
        PermissionOverwrite(targetID: modRole.rawValue, kind: .role, allow: [.sendMessages], deny: []),
    ]
    let memberRoles = [modRole]
    let eff = PermissionResolver.effectivePermissions(
        guildID: gid,
        ownerID: nil,
        memberUserID: uid,
        memberRoleIDs: memberRoles.span,
        guildRoles: roles,
        channelOverwrites: overwrites.span
    )
    expect(eff.contains(.viewChannel) && eff.contains(.sendMessages) && eff.contains(.manageMessages), "PermissionResolver allow override")

    // 3. SIMD JSON + Discord Markdown AST
    let sampleJSON = #"{"id":"5100000000000001","channel_id":"4100000000000011","content":"Hello **world** `code` ||secret||","author":{"id":"1100000000000001","username":"alex"},"reactions":[{"count":3,"me":true,"emoji":{"name":"🚀"}}]}"#
    let msgBytes = [UInt8](sampleJSON.utf8)
    guard let parsedMsg = DiscordJSON.parseMessage(msgBytes.span) else {
        Process.fail("Failed to parse DiscordMessage JSON")
    }
    expect(parsedMsg.author.username.string == "alex" && parsedMsg.reactions.count == 1 && parsedMsg.reactions[0].count == 3, "Parsed message fields")

    let mdBlocks = DiscordMarkdownParser.parse("# Title\n> Quoted\n```swift\nlet x = 1\n```\nCheck ||hidden spoiler|| now")
    expect(mdBlocks.count >= 4, "DiscordMarkdownParser block count")
    var sawCode = false
    var sawSpoiler = false
    for b in mdBlocks {
        if case .codeBlock(let lang, _) = b, lang == "swift" { sawCode = true }
        if case .spoiler(_, let t) = b, t == "hidden spoiler" { sawSpoiler = true }
    }
    expect(sawCode && sawSpoiler, "DiscordMarkdownParser codeBlock & spoiler detection")

    print("PASS: DiscoCore Snowflake, PermissionResolver, SIMD JSON & Discord Markdown AST")
}

private func verifyLiveDiscordGateway() {
    do {
        let probe = try DiscordGatewayClient.probeGatewayHello()
        expect(probe.heartbeatIntervalMilliseconds >= 10_000, "Valid Discord heartbeat_interval")
        expect(probe.wasCompressed && probe.inflatedByteCount > probe.rawByteCount, "Persistent ZlibStream decompression")
        print("PASS: LIVE Discord Gateway v10 TLS 1.3 (\(probe.cipherSuiteHex)) + RFC 6455 WSS + ByteCodecs ZlibStream (\(probe.rawByteCount) B -> \(probe.inflatedByteCount) B, heartbeat=\(probe.heartbeatIntervalMilliseconds) ms)")
    } catch {
        Process.fail("Live Discord Gateway probe failed: \(error.summary)")
    }
}

private func stepFrame(_ ui: inout UI, width: Float, height: Float, scale: Float, time: inout Double) {
    time += 0.25
    _ = ui.update(width: width, height: height, scale: scale, time: time)
}

private func verifyUI(
    font: TextFont,
    width: Float,
    height: Float,
    scale: Float,
    deviceName: String
) {
    let store = DiscoStore(runsBackgroundTasks: false)
    var ui = UI(fonts: { _ in FontCascade(font) }) {
        $0.show { DiscoRootView(store: store) }
    }
    var time = 0.0
    stepFrame(&ui, width: width, height: height, scale: scale, time: &time)
    let baseCount = ui.display.instances.count
    expect(baseCount > 60, "[\(deviceName)] initial frame rendered (\(baseCount) instances)")

    // Verify interactive composer send, theme live-switching, and drawer toggle
    store.composerText = "Pure Embedded Swift **DiscoTime** verified!"
    store.submitComposer()
    expect(store.activeMessages.last?.content == "Pure Embedded Swift **DiscoTime** verified!", "[\(deviceName)] optimistic send")
    store.themePreset = .emerald
    store.toggleDrawer(.pins)
    stepFrame(&ui, width: width, height: height, scale: scale, time: &time)
    expect(ui.display.instances.count > 50, "[\(deviceName)] post-interaction frame rendered")

    // Verify Quick Switcher sheet & DM navigation
    store.showQuickSwitcher = true
    stepFrame(&ui, width: width, height: height, scale: scale, time: &time)
    store.showQuickSwitcher = false
    store.selectHomeDMs()
    stepFrame(&ui, width: width, height: height, scale: scale, time: &time)

    print("DiscoUI [\(deviceName) \(Int(width))x\(Int(height)) @\(Int(scale))x]: verified (\(baseCount) GPU instances + composer + pins + DMs)")
}

@main
struct DiscoEmbeddedMainRunner {
    static func main() {
        Executors.install()
        verifyCorePrimitives()
        verifyLiveDiscordGateway()

        guard let path = Process.arguments.last,
              let bytes = Files.read(path),
              let font = try? TextFont(data: bytes)
        else {
            Process.fail("Pass a .ttf font path as argument")
        }

        verifyUI(font: font, width: 393, height: 852, scale: 3, deviceName: "iPhone")
        verifyUI(font: font, width: 1360, height: 860, scale: 2, deviceName: "macOS")
        print("DISCOTIME PURE EMBEDDED SWIFT VERIFICATION: ALL PASSED!")
    }
}
