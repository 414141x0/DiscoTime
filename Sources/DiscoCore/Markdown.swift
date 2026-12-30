// What people write in messages: Discord's kind of Markdown.

public import LocaleKit
public import Loom

/// A part of a message with a place of its own.
public enum DiscordTextBlock: Equatable, Sendable {
    case text(RichText)
    /// - Parameter level: From 1, the largest, to 3.
    case heading(level: Int, RichText)
    case code(language: String, String)
    case quote(RichText)
}

/// Reads messages.
///
/// People, channels and what is hidden become links, such as `user:80351110224678912`, `channel:41771983423143937` and `spoiler:0`.
public struct DiscordMarkdown {
    public var user: (UserID) -> String? = { _ in nil }
    public var channel: (ChannelID) -> String? = { _ in nil }
    public var role: (RoleID) -> DiscordRole? = { _ in nil }
    /// Which hidden parts somebody has opened, by where they are among them.
    public var opened: Set<Int> = []
    public var isDark = true
    /// Whose language and clock times are in.
    public var locale = Locale(), zone = TimeZone.greenwich, now = 0.0

    public init() {}

    public func blocks(_ message: String) -> [DiscordTextBlock] {
        var all: [DiscordTextBlock] = [], text: [Substring] = [], hidden = 0
        let lines = message.split(separator: "\n", omittingEmptySubsequences: false)
        func close() {
            // Empty lines around something else are only there to be written easily.
            while text.first?.isEmpty == true { text.removeFirst() }
            while text.last?.isEmpty == true { text.removeLast() }
            if !text.isEmpty { all.append(.text(inline(text.joined(separator: "\n"), &hidden))) }
            text = []
        }
        var i = 0
        while i < lines.count {
            let line = lines[i]
            i += 1
            if line.hasPrefix("```"), let end = lines[i...].firstIndex(where: { $0.hasSuffix("```") }) {
                close()
                var code = lines[i..<end].map { String($0) }
                if lines[end].count > 3 { code.append(String(lines[end].dropLast(3))) }
                // What follows the marks is a language if it is one word.
                let first = String(line.dropFirst(3)), isLanguage = !first.contains(" ")
                if !isLanguage { code.insert(first, at: 0) }
                all.append(.code(language: isLanguage ? first : "", code.joined(separator: "\n")))
                i = end + 1
            } else if line.hasPrefix(">>> ") {
                close()
                all.append(.quote(inline(([line.dropFirst(4)] + lines[i...]).joined(separator: "\n"), &hidden)))
                i = lines.count
            } else if line.hasPrefix("> ") {
                close()
                var quote = [line.dropFirst(2)]
                while i < lines.count, lines[i].hasPrefix("> ") { quote.append(lines[i].dropFirst(2)); i += 1 }
                all.append(.quote(inline(quote.joined(separator: "\n"), &hidden)))
            } else if let level = (1...3).first(where: { line.hasPrefix(String(repeating: "#", count: $0) + " ") }) {
                close()
                all.append(.heading(level: level, inline(String(line.dropFirst(level + 1)), &hidden)))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                text.append("• " + line.dropFirst(2))
            } else { text.append(line) }
        }
        close()
        return all
    }

    /// Text without anything that needs a place of its own.
    public func inline(_ text: String) -> RichText { var n = 0; return inline(text, &n) }

    private func inline(_ text: String, _ hidden: inout Int) -> RichText {
        var all = RichText()
        let bytes = Array(text.utf8)
        read(bytes, 0..<bytes.count, [], nil, &all, &hidden, depth: 0)
        return all
    }

    private var linkColor: Color { Color(isDark ? 0x4DB8FF : 0x0062C4) }
    private var nameColor: Color { Color(isDark ? 0xA5ACFF : 0x3F49C4) }

    private func read(_ s: [UInt8], _ range: Range<Int>, _ traits: RichText.Traits, _ link: String?, _ all: inout RichText, _ hidden: inout Int, depth: Int) {
        var plain: [UInt8] = [], i = range.lowerBound
        // What isn't closed after one place isn't closed after a later one either. Without this, a few thousand brackets would take long.
        var open: Set<String> = []

        func string(_ r: Range<Int>) -> String { String(decoding: s[r], as: UTF8.self) }
        func has(_ mark: String, _ at: Int) -> Bool {
            let m = mark.utf8Span.span
            if at + m.count > range.upperBound { return false }
            for k in m.indices where s[at + k] != m[k] { return false }
            return true
        }
        func end(_ mark: String, after start: Int) -> Int? {
            if open.contains(mark) { return nil }
            var k = start
            while k < range.upperBound {
                if s[k] == 0x5C && mark != "`" && mark != "```" { k += 2; continue }
                if has(mark, k) {
                    // One star isn't half of two.
                    if mark == "*", has("**", k) { k += 2; continue }
                    return k
                }
                k += 1
            }
            open.insert(mark)
            return nil
        }
        func flush() {
            if !plain.isEmpty { all.append(String(decoding: plain, as: UTF8.self), traits, color: link == nil ? nil : linkColor, link: link) }
            plain.removeAll(keepingCapacity: true)
        }
        /// Text between two marks, with others in it.
        func between(_ mark: String, _ more: RichText.Traits) -> Bool {
            let start = i + mark.utf8.count
            guard depth < 8, let e = end(mark, after: start), e > start else { return false }
            flush()
            read(s, start..<e, traits.union(more), link, &all, &hidden, depth: depth + 1)
            i = e + mark.utf8.count
            return true
        }
        func isLetter(_ at: Int) -> Bool { range.contains(at) && (s[at] >= 0x80 || s[at] &- 0x30 < 10 || (s[at] | 0x20) &- 0x61 < 26) }

        while i < range.upperBound {
            switch s[i] {
            case 0x5C where i + 1 < range.upperBound && s[i + 1] < 0x80 && !isLetter(i + 1) && s[i + 1] > 0x20:
                plain.append(s[i + 1]); i += 2
                continue
            case 0x60:
                let mark = has("```", i) ? "```" : "`", start = i + mark.utf8.count
                if let e = end(mark, after: start), e > start {
                    flush()
                    all.append(string(start..<e), traits.union(.code), color: link == nil ? nil : linkColor, link: link)
                    i = e + mark.utf8.count
                    continue
                }
            case 0x2A:
                if has("***", i) ? between("***", [.bold, .italic]) : has("**", i) ? between("**", .bold) : i + 1 < range.upperBound && s[i + 1] != 0x20 && between("*", .italic) { continue }
            case 0x5F:
                // In the_middle_of_words it is only a line.
                if has("__", i) ? between("__", .underlined) : !isLetter(i - 1) && end("_", after: i + 1).map({ !isLetter($0 + 1) }) == true && between("_", .italic) { continue }
            case 0x7E: if has("~~", i), between("~~", .struck) { continue }
            case 0x7C:
                if has("||", i), let e = end("||", after: i + 2), e > i + 2 {
                    flush()
                    if opened.contains(hidden) {
                        let n = hidden
                        hidden += 1
                        read(s, i + 2..<e, traits, "spoiler:\(n)", &all, &hidden, depth: depth + 1)
                    } else {
                        // How long it is may be told, but not exactly.
                        all.append(String(repeating: "▆", count: min(max((e - i) / 4 * 4, 4), 24)), traits, color: Color(isDark ? 0x80848E : 0x6B6F78), link: "spoiler:\(hidden)")
                        hidden += 1
                    }
                    i = e + 2
                    continue
                }
            case 0x3C:
                if let e = end(">", after: i + 1), e - i < 2000 {
                    if link == nil, isAddress(s[(i + 1)..<e]) {
                        flush()
                        all.append(string(i + 1..<e), traits, color: linkColor, link: string(i + 1..<e))
                        i = e + 1
                        continue
                    }
                    if e - i < 80, let (name, color, target) = tag(string(i + 1..<e)) {
                        flush()
                        all.append(name, traits.union(target == nil ? [] : .bold), color: color, link: link ?? target)
                        i = e + 1
                        continue
                    }
                }
            case 0x5B where link == nil && depth < 8:
                if let a = end("](", after: i + 1), let e = end(")", after: a + 2), a > i + 1, isAddress(s[(a + 2)..<e]),
                    // Whoever reads one address isn't to be led to another.
                    !(i + 1..<a).contains(where: { has("://", $0) }) {
                    flush()
                    read(s, i + 1..<a, traits, string(a + 2..<e), &all, &hidden, depth: depth + 1)
                    i = e + 1
                    continue
                }
            case 0x68 where link == nil && !isLetter(i - 1) && (has("https://", i) || has("http://", i)):
                var e = i
                while e < range.upperBound, s[e] > 0x20, s[e] != 0x3E, s[e] != 0x7C { e += 1 }
                // What ends a sentence, or is around the address, isn't a part of it.
                while e > i, ".,;:!?'\"*_~".utf8.contains(s[e - 1]) || s[e - 1] == 0x29 && !s[i..<e].contains(0x28) { e -= 1 }
                if isAddress(s[i..<e]) {
                    flush()
                    all.append(string(i..<e), traits, color: linkColor, link: string(i..<e))
                    i = e
                    continue
                }
            default: break
            }
            plain.append(s[i]); i += 1
        }
        flush()
    }

    private func isAddress(_ s: ArraySlice<UInt8>) -> Bool {
        (s.starts(with: "https://".utf8) && s.count > 8 || s.starts(with: "http://".utf8) && s.count > 7) && s.allSatisfy { $0 > 0x20 && $0 != 0x7F }
    }

    /// People, channels, roles, emoji and times, between `<` and `>`.
    private func tag(_ t: String) -> (text: String, color: Color?, link: String?)? {
        func number(_ s: Substring) -> UInt64? { UInt64(s) }
        if t.hasPrefix("@&"), let n = number(t.dropFirst(2)) {
            let r = role(RoleID(n))
            return ("@\(r?.name ?? "role")", r.map { $0.color == 0 ? nameColor : Color($0.color) } ?? nameColor, nil)
        }
        if t.hasPrefix("@"), let n = number(t.dropFirst(t.hasPrefix("@!") ? 2 : 1)) { return ("@\(user(UserID(n)) ?? "somebody")", nameColor, "user:\(n)") }
        if t.hasPrefix("#"), let n = number(t.dropFirst()) { return ("#\(channel(ChannelID(n)) ?? "a channel")", nameColor, "channel:\(n)") }
        let parts = t.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 3, parts[0].isEmpty || parts[0] == "a", !parts[1].isEmpty, number(parts[2]) != nil { return (":\(parts[1]):", nil, nil) }
        if parts.count == 2 || parts.count == 3, parts[0] == "t", let t = Int(parts[1]), abs(t) < 100_000_000_000 { return (time(Double(t), parts.count == 3 ? String(parts[2]) : "f"), nil, nil) }
        return nil
    }
    private func time(_ t: Double, _ style: String) -> String {
        switch style {
        case "t": locale.text(at: t, in: zone, .time(.short))
        case "T": locale.text(at: t, in: zone, .time(.medium))
        case "d": locale.text(at: t, in: zone, .short)
        case "D": locale.text(at: t, in: zone, .long)
        case "F": locale.text(at: t, in: zone, .full.time(.short))
        case "R": locale.text(zone.moment(at: t), relativeTo: zone.moment(at: now))
        default: locale.text(at: t, in: zone, .long.time(.short))
        }
    }
}
