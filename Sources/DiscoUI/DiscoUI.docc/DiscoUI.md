# ``DiscoUI``

The interface of DiscoTime.

## Overview

```swift
let store = DiscoStore()
WindowGroup("DiscoTime") { DiscoRootView(store: store) }
```

A ``DiscoStore`` knows what is on screen and does what somebody wants. What they do is seen at once, and is taken back if Discord doesn't want it. In a test, give it a transport of your own.

## Topics

- ``DiscoRootView``
- ``DiscoStore``
- ``DiscoDrawer``
- ``DiscoTheme``
