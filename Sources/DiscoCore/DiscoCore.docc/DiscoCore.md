# ``DiscoCore``

What Discord says, and how to ask it.

## Overview

A ``DiscordGateway`` tells what happens, a ``DiscordWorkspace`` remembers it, and a ``DiscordClient`` asks and does things.

```swift
let session = DiscordSession(token: token, authKind: .bot)
let client = DiscordClient(session, limits: DiscordLimits())
let messages = try await client.messages(in: channel)

await DiscordGateway().run(session) { events in
    for event in events { print(event) }
}
```

The gateway connects again by itself, and goes on where it was. It stops only when its task is cancelled, or when Discord doesn't want the session, such as with a wrong token.

A request holds its thread until the answer is there, so ask from a task that isn't the interface's. All clients of one app should share their ``DiscordLimits``: Discord bans who asks too often. What goes wrong is a ``DiscoError``, whose ``DiscoError/message`` is for people.

## Topics

### Asking
- ``DiscordClient``
- ``DiscordSession``
- ``DiscordLimits``
- ``DiscoError``

### Hearing
- ``DiscordGateway``
- ``GatewayEvent``
- ``GatewayState``
- ``GatewayCommand``

### Knowing
- ``DiscordWorkspace``
- ``DiscordHistory``
- ``PermissionSet``
- ``Snowflake``

### What there is
- ``DiscordGuild``
- ``DiscordChannel``
- ``DiscordMessage``
- ``DiscordUser``

### Text
- ``DiscordMarkdown``
- ``DiscordTextBlock``
