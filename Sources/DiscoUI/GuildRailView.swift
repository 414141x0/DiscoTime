// GuildRailView.swift — Classic 72px Discord Server Rail with DM Home pill, collapsible server folders,
// animated squircle server icons, unread/mention indicators, Quick Switcher, and Live Connect button.

public import DiscoCore
import Loom
public import LoomViews
import VectorSymbols

/// Left-edge 72px Discord server rail rendered over Loom glass surfaces.
struct GuildRailView: View {
    let store: DiscoStore
    @Environment({ $0.colorScheme }) private var colorScheme

    var body: AnyView {
        let isDark = colorScheme == .dark
        let railBg = isDark ? Color(0x141518) : Color(0xE3E5E8)
        let dividerColor = isDark ? Color(0x2E3035) : Color(0xCCCFD4)

        let folderGuildSet = Set(store.guildFolders.flatMap { $0.guildIDs })
        let standaloneGuilds = store.guilds.filter { !folderGuildSet.contains($0.id) }

        return AnyView(VStack(spacing: 8) {
            // Home / Direct Messages Button
            railButton(
                title: "Direct Messages",
                isActive: store.isShowingHomeDMs,
                hasUnread: store.totalDMMentions > 0,
                mentionCount: store.totalDMMentions
            ) {
                store.selectHomeDMs()
            } icon: { active in
                ZStack {
                    RoundedRectangle(cornerRadius: active ? 14 : 22)
                        .fill(active ? store.accentColor : (isDark ? Color(0x2B2D31) : Color(0xFFFFFF)))
                        .frame(width: 44, height: 44)
                    Image(.chat)
                        .symbolStyle(.symbol(20).color(active ? Color.white : (isDark ? Color(0xDBDEE1) : Color(0x313338))))
                }
                .animation(.spring(duration: 0.28, bounce: 0.2))
            }

            // Crisp separator bar
            RoundedRectangle(cornerRadius: 1)
                .fill(dividerColor)
                .frame(width: 32, height: 2)

            // Scrollable Guilds & Folders
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(standaloneGuilds) { guild in
                        guildItem(guild, isDark: isDark)
                    }

                    ForEach(store.guildFolders) { folder in
                        guildFolderView(folder, isDark: isDark)
                    }
                }
                .padding(.vertical, 2)
            }

            Spacer()

            RoundedRectangle(cornerRadius: 1)
                .fill(dividerColor)
                .frame(width: 32, height: 2)

            // Quick Switcher (⌘K)
            Button("Quick Switcher", action: { store.showQuickSwitcher = true }) {
                ZStack {
                    Circle()
                        .fill(isDark ? Color(0x2B2D31) : Color(0xFFFFFF))
                        .frame(width: 42, height: 42)
                    Image(.search)
                        .symbolStyle(.symbol(17).color(Color(0x23A55A)))
                }
            }
            .buttonStyle(.bare)
            .help("Quick Switcher (⌘K)")
            .keyboardShortcut(.command("k"))

            // Live Discord Gateway Connect / Status
            Button("Connect Live Discord", action: { store.showConnectSheet = true }) {
                ZStack {
                    Circle()
                        .fill(store.isLiveConnected ? Color(0x23A55A) : (isDark ? Color(0x2B2D31) : Color(0xFFFFFF)))
                        .frame(width: 42, height: 42)
                    Image(.bolt)
                        .symbolStyle(.symbol(17).color(store.isLiveConnected ? Color.white : store.accentColor))
                }
            }
            .buttonStyle(.bare)
            .help(store.isLiveConnected ? "Live Gateway Connected" : "Connect Live Discord Account")
        }
        .padding(.vertical, 12)
        .frame(width: 72)
        .background(railBg))
    }

    private func guildItem(_ guild: DiscordGuild, isDark: Bool) -> AnyView {
        let active = !store.isShowingHomeDMs && store.selectedGuildID == guild.id
        let summary = store.guildUnreadSummary(guild.id)
        let iconAsset = guild.iconURL.isEmpty ? nil : store.remoteAsset(for: guild.iconURL)

        return AnyView(railButton(
            title: guild.name,
            isActive: active,
            hasUnread: summary.unread,
            mentionCount: summary.mentions
        ) {
            store.selectGuild(guild.id)
        } icon: { isActive in
            ZStack {
                if let iconAsset {
                    Image(iconAsset.firstFrame, label: guild.name)
                        .scaledToFill()
                        .frame(width: 44, height: 44)
                        .cornerRadius(isActive ? 14 : 22)
                } else {
                    RoundedRectangle(cornerRadius: isActive ? 14 : 22)
                        .fill(isActive ? Color(guild.accentHex) : (isDark ? Color(0x2B2D31) : Color(0xFFFFFF)))
                        .frame(width: 44, height: 44)
                    Text(guild.acronym)
                        .font(TextLook(14, Typeface(weight: 700)))
                        .foregroundStyle(isActive ? Color.white : (isDark ? Color(0xE3E5E8) : Color(0x313338)))
                }
            }
            .animation(.spring(duration: 0.28, bounce: 0.2))
        })
    }

    private func guildFolderView(_ folder: DiscordGuildFolder, isDark: Bool) -> AnyView {
        let isCollapsed = store.collapsedFolderIDs.contains(folder.id)
        let folderGuilds = folder.guildIDs.compactMap { gid in store.guilds.first(where: { $0.id == gid }) }
        guard !folderGuilds.isEmpty else { return AnyView(EmptyView()) }

        return AnyView(VStack(spacing: 6) {
            Button(folder.name.isEmpty ? "Server Folder" : folder.name, action: {
                store.toggleFolder(folder.id)
            }) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Color(folder.color).opacity(0.24))
                        .frame(width: 44, height: 44)
                    Image(.folder)
                        .symbolStyle(.symbol(18).color(Color(folder.color)))
                }
            }
            .buttonStyle(.bare)
            .help(folder.name.isEmpty ? "Toggle Folder" : folder.name)

            if !isCollapsed {
                ForEach(folderGuilds) { guild in
                    guildItem(guild, isDark: isDark)
                }
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 4)
        .background(isDark ? Color(0x1E1F22).opacity(0.85) : Color(0xD4D7DC).opacity(0.65), radius: 16))
    }

    private func railButton<Icon: View>(
        title: String,
        isActive: Bool,
        hasUnread: Bool,
        mentionCount: Int,
        action: @escaping () -> Void,
        @ViewBuilder icon: (Bool) -> Icon
    ) -> AnyView {
        AnyView(HStack(spacing: 0) {
            // Left activity pill
            RoundedRectangle(cornerRadius: 2)
                .fill(isActive ? Color.white : (hasUnread ? Color(0xDBDEE1) : Color.clear))
                .frame(width: 4, height: isActive ? 32 : (hasUnread ? 10 : 4))
                .animation(.spring(duration: 0.25, bounce: 0.15))

            Spacer()

            Button(title, action: action) {
                ZStack(alignment: .bottomTrailing) {
                    icon(isActive)
                    if mentionCount > 0 {
                        Text("\(min(mentionCount, 99))")
                            .font(TextLook(10, Typeface(weight: 700)))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color(0xF23F43), radius: 8)
                    }
                }
            }
            .buttonStyle(.bare)
            .help(title)

            Spacer()
        }
        .frame(width: 72))
    }
}
