// MarkdownParser.swift — Pure Embedded Swift Discord Markdown AST & Loom.RichText converter.
// Supports headings, fenced code blocks, blockquotes, spoilers (||...||), bold/italic/code,
// <@user>, <#channel>, <@&role>, <:emoji:id>, <t:unix:style> timestamps, and auto-links.

public import Loom

/// A top-level rendered block produced by ``DiscordMarkdownParser``.
public enum DiscordMarkdownBlock: Equatable, Sendable {
    /// Rich inline text paragraph (bold, italic, inline code, links, mentions, timestamps).
    case paragraph(RichText)
    /// Markdown heading (`#`, `##`, `###`).
    case heading(level: Int, text: RichText)
    /// Fenced code block (` ```swift ... ``` `) rendered in a dedicated code card.
    case codeBlock(language: String, code: String)
    /// Indented left-accented blockquote (`> ...`).
    case blockquote(RichText)
    /// Interactive click-to-reveal spoiler block (`||hidden||`).
    case spoiler(id: String, text: String)
}

/// Resolution callbacks allowing ``DiscordMarkdownParser`` to expand `<@user>`, `<#channel>`,
/// and `<@&role>` tags cleanly without coupling to store implementation.
public struct DiscordMentionResolver: Sendable {
    public let resolveUser: @Sendable (UserID) -> String?
    public let resolveChannel: @Sendable (ChannelID) -> String?
    public let resolveRole: @Sendable (RoleID) -> (name: String, colorHex: UInt32)?

    public init(
        resolveUser: @escaping @Sendable (UserID) -> String? = { _ in nil },
        resolveChannel: @escaping @Sendable (ChannelID) -> String? = { _ in nil },
        resolveRole: @escaping @Sendable (RoleID) -> (name: String, colorHex: UInt32)? = { _ in nil }
    ) {
        self.resolveUser = resolveUser
        self.resolveChannel = resolveChannel
        self.resolveRole = resolveRole
    }
}

/// Pure Embedded Swift Discord Markdown parser producing structured ``DiscordMarkdownBlock`` values
/// and `Loom.RichText` runs with zero Foundation or NSRegularExpression dependencies.
public enum DiscordMarkdownParser {
    /// Parses a Discord message body into structured blocks suitable for high-craft Loom rendering.
    public static func parse(
        _ input: String,
        messageID: MessageID = .zero,
        isDark: Bool = true,
        resolver: DiscordMentionResolver = DiscordMentionResolver()
    ) -> [DiscordMarkdownBlock] {
        guard !input.isEmpty else { return [] }
        let lines = splitLines(input)
        var blocks: [DiscordMarkdownBlock] = []
        blocks.reserveCapacity(4)

        var i = 0
        var spoilerIndex = 0
        var pendingParagraphLines: [String] = []

        func flushParagraph() {
            guard !pendingParagraphLines.isEmpty else { return }
            let joined = joinLines(pendingParagraphLines)
            pendingParagraphLines.removeAll(keepingCapacity: true)
            emitTextWithSpoilers(
                joined,
                messageID: messageID,
                spoilerIndex: &spoilerIndex,
                isDark: isDark,
                resolver: resolver,
                into: &blocks
            )
        }

        while i < lines.count {
            let line = lines[i]

            // 1. Fenced code block ```lang
            if line.hasPrefix("```") {
                flushParagraph()
                let lang = trimASCII(dropPrefix(line, count: 3))
                var codeLines: [String] = []
                i &+= 1
                while i < lines.count {
                    if lines[i].hasPrefix("```") {
                        i &+= 1
                        break
                    }
                    codeLines.append(lines[i])
                    i &+= 1
                }
                blocks.append(.codeBlock(language: lang, code: joinLines(codeLines)))
                continue
            }

            // 2. Blockquote (`> text` or `>>> ...`)
            if line.hasPrefix(">>> ") {
                flushParagraph()
                var qLines: [String] = [dropPrefix(line, count: 4)]
                i &+= 1
                while i < lines.count {
                    qLines.append(lines[i])
                    i &+= 1
                }
                let rich = parseInline(joinLines(qLines), isDark: isDark, resolver: resolver)
                blocks.append(.blockquote(rich))
                continue
            }
            if line.hasPrefix("> ") || line == ">" {
                flushParagraph()
                var qLines: [String] = []
                while i < lines.count && (lines[i].hasPrefix("> ") || lines[i] == ">") {
                    qLines.append(lines[i] == ">" ? "" : dropPrefix(lines[i], count: 2))
                    i &+= 1
                }
                let rich = parseInline(joinLines(qLines), isDark: isDark, resolver: resolver)
                blocks.append(.blockquote(rich))
                continue
            }

            // 3. ATX Heading (# / ## / ###)
            if line.hasPrefix("### ") {
                flushParagraph()
                blocks.append(.heading(level: 3, text: parseInline(dropPrefix(line, count: 4), isDark: isDark, resolver: resolver)))
                i &+= 1
                continue
            } else if line.hasPrefix("## ") {
                flushParagraph()
                blocks.append(.heading(level: 2, text: parseInline(dropPrefix(line, count: 3), isDark: isDark, resolver: resolver)))
                i &+= 1
                continue
            } else if line.hasPrefix("# ") {
                flushParagraph()
                blocks.append(.heading(level: 1, text: parseInline(dropPrefix(line, count: 2), isDark: isDark, resolver: resolver)))
                i &+= 1
                continue
            }

            pendingParagraphLines.append(line)
            i &+= 1
        }

        flushParagraph()
        return blocks
    }

    /// Parses inline Discord formatting into a single `Loom.RichText` run sequence.
    public static func parseInline(
        _ text: String,
        isDark: Bool = true,
        resolver: DiscordMentionResolver = DiscordMentionResolver()
    ) -> RichText {
        let s = text.utf8Span.span
        var result = RichText("")
        var plainBuf: [UInt8] = []
        plainBuf.reserveCapacity(s.count)

        let mentionColor = Color(isDark ? 0x949CF7 : 0x4752C4)
        let linkColor = Color(isDark ? 0x00A8FC : 0x006CE7)
        let codeColor = Color(isDark ? 0xE6EDF3 : 0x24292F)

        func flushPlain() {
            guard !plainBuf.isEmpty else { return }
            result = result + RichText(String(decoding: plainBuf, as: UTF8.self))
            plainBuf.removeAll(keepingCapacity: true)
        }

        var i = 0
        while i < s.count {
            let b = s[i]

            // Backslash escape (\*, \_, \`, \|, \<)
            if b == 0x5C && i &+ 1 < s.count {
                let next = s[i &+ 1]
                if next == 0x2A || next == 0x5F || next == 0x60 || next == 0x7C || next == 0x7E || next == 0x3C || next == 0x5C {
                    plainBuf.append(next)
                    i &+= 2
                    continue
                }
            }

            // Inline code `...`
            if b == 0x60 {
                if let end = findByte(s, byte: 0x60, from: i &+ 1) {
                    flushPlain()
                    let inner = sliceString(s, (i &+ 1)..<end)
                    result = result + RichText(" \(inner) ", .code, color: codeColor)
                    i = end &+ 1
                    continue
                }
            }

            // Bold italic ***...***
            if b == 0x2A && i &+ 5 < s.count && s[i &+ 1] == 0x2A && s[i &+ 2] == 0x2A {
                if let end = findTriple(s, byte: 0x2A, from: i &+ 3) {
                    flushPlain()
                    let inner = sliceString(s, (i &+ 3)..<end)
                    result = result + RichText(inner, [.bold, .italic])
                    i = end &+ 3
                    continue
                }
            }

            // Bold **...**
            if b == 0x2A && i &+ 3 < s.count && s[i &+ 1] == 0x2A {
                if let end = findPair(s, byte: 0x2A, from: i &+ 2) {
                    flushPlain()
                    let inner = sliceString(s, (i &+ 2)..<end)
                    result = result + RichText(inner, .bold)
                    i = end &+ 2
                    continue
                }
            }

            // Underline __...__ (rendered crisp bold-accent in Loom RichText)
            if b == 0x5F && i &+ 3 < s.count && s[i &+ 1] == 0x5F {
                if let end = findPair(s, byte: 0x5F, from: i &+ 2) {
                    flushPlain()
                    let inner = sliceString(s, (i &+ 2)..<end)
                    result = result + RichText(inner, .bold)
                    i = end &+ 2
                    continue
                }
            }

            // Strikethrough ~~...~~
            if b == 0x7E && i &+ 3 < s.count && s[i &+ 1] == 0x7E {
                if let end = findPair(s, byte: 0x7E, from: i &+ 2) {
                    flushPlain()
                    let inner = sliceString(s, (i &+ 2)..<end)
                    result = result + RichText(inner, .italic, color: Color(0x8E8E93))
                    i = end &+ 2
                    continue
                }
            }

            // Single italic *...*
            if b == 0x2A && i &+ 2 < s.count && s[i &+ 1] != 0x20 && s[i &+ 1] != 0x2A {
                if let end = findByte(s, byte: 0x2A, from: i &+ 1), end > i &+ 1 {
                    flushPlain()
                    let inner = sliceString(s, (i &+ 1)..<end)
                    result = result + RichText(inner, .italic)
                    i = end &+ 1
                    continue
                }
            }

            // Discord special tags: <@123>, <@!123>, <#123>, <@&123>, <:name:123>, <a:name:123>, <t:unix:style>
            if b == 0x3C, let close = findByte(s, byte: 0x3E, from: i &+ 1), close &- i <= 64 {
                if let tagText = formatDiscordTag(s.extracting((i &+ 1)..<close), resolver: resolver, defaultColor: mentionColor) {
                    flushPlain()
                    result = result + tagText
                    i = close &+ 1
                    continue
                }
            }

            // Markdown link [label](https://...)
            if b == 0x5B, let closeBracket = findByte(s, byte: 0x5D, from: i &+ 1),
               closeBracket &+ 2 < s.count, s[closeBracket &+ 1] == 0x28,
               let closeParen = findByte(s, byte: 0x29, from: closeBracket &+ 2)
            {
                let label = sliceString(s, (i &+ 1)..<closeBracket)
                let href = sliceString(s, (closeBracket &+ 2)..<closeParen)
                if href.hasPrefix("https://") || href.hasPrefix("http://") {
                    flushPlain()
                    result = result + RichText(label.isEmpty ? href : label, color: linkColor, link: href)
                    i = closeParen &+ 1
                    continue
                }
            }

            // Bare URL https://... or http://...
            if b == 0x68 && (matchesPrefix(s, at: i, "https://") || matchesPrefix(s, at: i, "http://")) {
                var end = i
                while end < s.count {
                    let c = s[end]
                    if c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09 || c == 0x3E || c == 0x29 { break }
                    end &+= 1
                }
                while end > i && (s[end &- 1] == 0x2E || s[end &- 1] == 0x2C) { end &-= 1 }
                let url = sliceString(s, i..<end)
                flushPlain()
                result = result + RichText(url, color: linkColor, link: url)
                i = end
                continue
            }

            plainBuf.append(b)
            i &+= 1
        }

        flushPlain()
        return result
    }

    // MARK: Private Helpers

    private static func emitTextWithSpoilers(
        _ text: String,
        messageID: MessageID,
        spoilerIndex: inout Int,
        isDark: Bool,
        resolver: DiscordMentionResolver,
        into blocks: inout [DiscordMarkdownBlock]
    ) {
        let s = text.utf8Span.span
        var cursor = 0
        while cursor < s.count {
            if let open = findPair(s, byte: 0x7C, from: cursor),
               let close = findPair(s, byte: 0x7C, from: open &+ 2),
               close > open &+ 2
            {
                if open > cursor {
                    let before = trimASCII(sliceString(s, cursor..<open))
                    if !before.isEmpty {
                        blocks.append(.paragraph(parseInline(before, isDark: isDark, resolver: resolver)))
                    }
                }
                let hidden = sliceString(s, (open &+ 2)..<close)
                let sid = "\(messageID.description)-sp-\(spoilerIndex)"
                spoilerIndex &+= 1
                blocks.append(.spoiler(id: sid, text: hidden))
                cursor = close &+ 2
            } else {
                let tail = sliceString(s, cursor..<s.count)
                if !tail.isEmpty {
                    blocks.append(.paragraph(parseInline(tail, isDark: isDark, resolver: resolver)))
                }
                break
            }
        }
    }

    private static func formatDiscordTag(
        _ inner: borrowing Span<UInt8>,
        resolver: DiscordMentionResolver,
        defaultColor: Color
    ) -> RichText? {
        guard inner.count >= 2 else { return nil }
        // <@&roleId>
        if inner[0] == 0x40 && inner[1] == 0x26 {
            guard let sf = Snowflake(ascii: inner.extracting(2..<inner.count)) else { return nil }
            if let role = resolver.resolveRole(RoleID(rawValue: sf)) {
                let col = role.colorHex != 0 ? Color(role.colorHex) : defaultColor
                return RichText("@\(role.name)", .bold, color: col)
            }
            return RichText("@role", .bold, color: defaultColor)
        }
        // <@userId> or <@!userId>
        if inner[0] == 0x40 {
            let start = (inner.count > 2 && inner[1] == 0x21) ? 2 : 1
            guard let sf = Snowflake(ascii: inner.extracting(start..<inner.count)) else { return nil }
            let name = resolver.resolveUser(UserID(rawValue: sf)) ?? "user"
            return RichText("@\(name)", .bold, color: defaultColor)
        }
        // <#channelId>
        if inner[0] == 0x23 {
            guard let sf = Snowflake(ascii: inner.extracting(1..<inner.count)) else { return nil }
            let name = resolver.resolveChannel(ChannelID(rawValue: sf)) ?? "channel"
            return RichText("#\(name)", .bold, color: defaultColor)
        }
        // <:name:id> or <a:name:id>
        if inner[0] == 0x3A || (inner.count > 2 && inner[0] == 0x61 && inner[1] == 0x3A) {
            let firstColon = inner[0] == 0x3A ? 0 : 1
            if let secondColon = findByte(inner, byte: 0x3A, from: firstColon &+ 1), secondColon > firstColon &+ 1 {
                let emojiName = sliceString(inner, (firstColon &+ 1)..<secondColon)
                return RichText(":\(emojiName):", .bold, color: Color(0xF0B232))
            }
        }
        // <t:unix> or <t:unix:style>
        if inner[0] == 0x74 && inner[1] == 0x3A {
            let endDigits = findByte(inner, byte: 0x3A, from: 2) ?? inner.count
            guard let unix = JSONReader.parseIntSpan(inner.extracting(2..<endDigits)) else { return nil }
            let daySec = ((unix % 86400) + 86400) % 86400
            let hh = daySec / 3600
            let mm = (daySec % 3600) / 60
            let hStr = hh < 10 ? "0\(hh)" : "\(hh)"
            let mStr = mm < 10 ? "0\(mm)" : "\(mm)"
            return RichText(" \(hStr):\(mStr) UTC ", .code, color: defaultColor)
        }
        return nil
    }

    private static func splitLines(_ text: String) -> [String] {
        let s = text.utf8Span.span
        var out: [String] = []
        var start = 0
        var i = 0
        while i < s.count {
            if s[i] == 0x0A {
                let end = (i > start && s[i &- 1] == 0x0D) ? (i &- 1) : i
                out.append(sliceString(s, start..<end))
                start = i &+ 1
            }
            i &+= 1
        }
        out.append(sliceString(s, start..<s.count))
        return out
    }

    private static func joinLines(_ lines: [String]) -> String {
        var out = ""
        for (idx, line) in lines.enumerated() {
            if idx > 0 { out += "\n" }
            out += line
        }
        return out
    }

    private static func dropPrefix(_ s: String, count: Int) -> String {
        let sp = s.utf8Span.span
        guard count < sp.count else { return "" }
        return sliceString(sp, count..<sp.count)
    }

    private static func trimASCII(_ s: String) -> String {
        let sp = s.utf8Span.span
        var lo = 0
        var hi = sp.count
        while lo < hi && (sp[lo] == 0x20 || sp[lo] == 0x09 || sp[lo] == 0x0D) { lo &+= 1 }
        while hi > lo && (sp[hi &- 1] == 0x20 || sp[hi &- 1] == 0x09 || sp[hi &- 1] == 0x0D) { hi &-= 1 }
        return sliceString(sp, lo..<hi)
    }

    private static func sliceString(_ s: borrowing Span<UInt8>, _ range: Range<Int>) -> String {
        guard range.lowerBound < range.upperBound else { return "" }
        let bytes = [UInt8](capacity: range.count) { out in
            for i in range { out.append(s[i]) }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func findByte(_ s: borrowing Span<UInt8>, byte: UInt8, from start: Int) -> Int? {
        for i in start..<s.count where s[i] == byte { return i }
        return nil
    }

    private static func findPair(_ s: borrowing Span<UInt8>, byte: UInt8, from start: Int) -> Int? {
        var i = start
        while i &+ 1 < s.count {
            if s[i] == byte && s[i &+ 1] == byte { return i }
            i &+= 1
        }
        return nil
    }

    private static func findTriple(_ s: borrowing Span<UInt8>, byte: UInt8, from start: Int) -> Int? {
        var i = start
        while i &+ 2 < s.count {
            if s[i] == byte && s[i &+ 1] == byte && s[i &+ 2] == byte { return i }
            i &+= 1
        }
        return nil
    }

    private static func matchesPrefix(_ s: borrowing Span<UInt8>, at pos: Int, _ lit: String) -> Bool {
        let l = lit.utf8Span.span
        guard pos &+ l.count <= s.count else { return false }
        for k in 0..<l.count where s[pos &+ k] != l[k] { return false }
        return true
    }
}
