// RateLimiter.swift — Thread-safe Sync.Mutex per-route & global 429 Discord REST rate-limit coordinator.
// Pure Embedded Swift, zero Foundation, zero Synchronization stdlib dependency.

import Executors
import LoomSystem
import Sync
public import TLS
import _Concurrency

/// Snapshot of an active Discord REST rate-limit bucket window.
public struct RateLimitWindow: Equatable, Sendable {
    public var bucketID: String
    public var limit: Int
    public var remaining: Int
    public var resetAtUptime: Double

    public init(bucketID: String, limit: Int, remaining: Int, resetAtUptime: Double) {
        self.bucketID = bucketID
        self.limit = limit
        self.remaining = remaining
        self.resetAtUptime = resetAtUptime
    }
}

/// Thread-safe Discord REST rate-limit coordinator backed by `Sync.Mutex` and `LoomSystem.Clock`.
///
/// Tracks both Discord's `X-RateLimit-Bucket` route mappings and global HTTP 429 backoff windows
/// so concurrent requests wait cleanly via `Executors.sleep` instead of triggering Cloudflare bans.
public final class DiscordRateLimiter: Sendable {
    private struct State: Sendable {
        var routeToBucket: [String: String] = [:]
        var buckets: [String: RateLimitWindow] = [:]
        var globalResetAtUptime: Double = 0
    }

    private let state = Sync.Mutex(State())

    public init() {}

    /// Asynchronously suspends on `Executors`' timer wheel only if the global limiter or this
    /// route's bucket currently has `remaining == 0` with a future reset deadline.
    public func waitIfNeeded(for routeKey: String) async {
        let now = Clock.uptime
        let waitSeconds: Double = state.withLock { s in
            var until = s.globalResetAtUptime
            if let bucketID = s.routeToBucket[routeKey],
               let win = s.buckets[bucketID],
               win.remaining <= 0,
               win.resetAtUptime > until
            {
                until = win.resetAtUptime
            }
            return max(0.0, until - now)
        }
        if waitSeconds > 0.005 {
            let clamped = min(waitSeconds, 10.0)
            _ = await Executors.sleep(seconds: clamped)
        }
    }

    /// Updates bucket and global backoff windows from Discord HTTP response headers.
    public func record(response: HTTPSResponse, for routeKey: String) {
        let now = Clock.uptime
        let bucket = response.header("x-ratelimit-bucket") ?? ""
        let limit = response.header("x-ratelimit-limit").flatMap { parsePositiveInt($0) } ?? 5
        let remaining = response.header("x-ratelimit-remaining").flatMap { parsePositiveInt($0) } ?? 1
        let resetAfter = response.header("x-ratelimit-reset-after").flatMap { parsePositiveDouble($0) } ?? 0.0
        let retryAfter = response.header("retry-after").flatMap { parsePositiveDouble($0) } ?? 0.0
        let isGlobal = response.header("x-ratelimit-global") == "true"

        state.withLock { s in
            if response.statusCode == 429 {
                let backoff = retryAfter > 0 ? retryAfter : (resetAfter > 0 ? resetAfter : 1.5)
                if isGlobal {
                    s.globalResetAtUptime = max(s.globalResetAtUptime, now + backoff)
                } else {
                    let key = bucket.isEmpty ? routeKey : bucket
                    s.routeToBucket[routeKey] = key
                    s.buckets[key] = RateLimitWindow(
                        bucketID: key,
                        limit: limit,
                        remaining: 0,
                        resetAtUptime: now + backoff
                    )
                }
                return
            }

            guard !bucket.isEmpty else { return }
            s.routeToBucket[routeKey] = bucket
            s.buckets[bucket] = RateLimitWindow(
                bucketID: bucket,
                limit: limit,
                remaining: remaining,
                resetAtUptime: now + resetAfter
            )
        }
    }

    private func parsePositiveInt(_ s: String) -> Int? {
        JSONReader.parseIntSpan(s.utf8Span.span)
    }

    private func parsePositiveDouble(_ s: String) -> Double? {
        let sp = s.utf8Span.span
        guard !sp.isEmpty else { return nil }
        var whole: Double = 0
        var frac: Double = 0
        var div: Double = 1
        var seenDot = false
        var sawDigit = false
        for i in 0..<sp.count {
            let b = sp[i]
            if b == 0x2E && !seenDot {
                seenDot = true
            } else if b >= 0x30 && b <= 0x39 {
                sawDigit = true
                let d = Double(b &- 0x30)
                if seenDot {
                    div *= 10.0
                    frac += d / div
                } else {
                    whole = whole * 10.0 + d
                }
            } else {
                break
            }
        }
        return sawDigit ? (whole + frac) : nil
    }
}
