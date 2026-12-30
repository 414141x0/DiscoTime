# DiscoTime

A Discord app for the Mac, iPhone and iPad, made with [Loom](https://github.com/414141x0/loom).

- Servers with their folders, channels, threads and conversations, and what is new in them.
- Messages with everything Discord writes in them: code, quotes, hidden parts, times, mentions, embeds, reactions, pictures, films, sounds and files.
- Write, answer, edit, delete, pin and react. A message that can't be sent stays there, with a button to send it again.
- Who is there, what they do, who is typing, and who is in which voice channel.
- ⌘K goes to any channel or person.

It starts with a demo, so you can try it before you sign in.

## Run it

It needs macOS 27 and Swift 6.4:

```sh
swift run -c release DiscoTime
```

## Signing in

**As a bot.** Make one in Discord's [Developer Portal](https://discord.com/developers/applications), switch on *Message Content Intent* under *Bot*, invite it to your server, and paste its token. That is what Discord's interface for other apps is for.

**As yourself.** It is possible with the token of your account, but Discord's terms don't allow it in other apps than its own, and **your account may be banned for it**. DiscoTime doesn't pretend to be Discord's app, so Discord can see it.

Whoever has a token can do everything that you can. DiscoTime sends it only to Discord, keeps it in memory, and forgets it when you quit.

## What it doesn't do

- Voice. It shows who is in a voice channel, but it can't join.
- Upload files, or show threads that aren't active, forums, stickers and pictures of emoji.
- In a large server, it knows only the people that Discord tells it about, which isn't everybody.
- Films are loaded whole before they play.

## How it is made

`DiscoCore` asks Discord, hears what happens, and knows everything there is: a `DiscordWorkspace` is a plain value that takes one event after the other. `DiscoUI` shows it, and `DiscoTime` is the window around it. All it stands on are packages of the same family: [swift-tls](https://github.com/414141x0/swift-tls) for the net, [swift-json](https://github.com/414141x0/swift-json), [swift-cg](https://github.com/414141x0/swift-cg) for pictures and unpacking, and [swift-media](https://github.com/414141x0/swift-media) for films.

Agents can use the app as you do, but only if you want that: your conversations are private. Start it with `--agents`, and try `loom DiscoTime look` in a terminal, with `loom` from Loom.

`swift test` runs it against a Discord that lives in the tests. `Tools/audit.sh` compiles all but the window as Embedded Swift with strict memory safety, and runs that.

DiscoTime isn't made by Discord and has nothing to do with it.

## License

MIT
