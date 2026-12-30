// MediaCache.swift — Multi-core Parallel + Sync.Mutex media fetcher, animated GIF/WebP & still decoder,
// and pure Embedded Swift file download saver via LoomSystem.Files. Zero Foundation, zero Apple frameworks.

import ImageCodecs
public import Loom
import LoomSystem
import Parallel
import Raster
import Sync
import _Concurrency

/// GPU-ready visual media asset supporting both still photos and multi-frame GIF/WebP animations.
public enum DecodedMediaAsset: Sendable {
    case still(Photo)
    case animated(frames: [Photo], delays: [Double])

    public var firstFrame: Photo {
        switch self {
        case .still(let p): p
        case .animated(let frames, _): frames[0]
        }
    }

    public var isAnimated: Bool {
        if case .animated(let frames, _) = self { return frames.count > 1 }
        return false
    }

    public var frameCount: Int {
        switch self {
        case .still: 1
        case .animated(let frames, _): frames.count
        }
    }

    public func frame(at index: Int) -> Photo {
        switch self {
        case .still(let p): p
        case .animated(let frames, _):
            frames.isEmpty ? firstFrame : frames[index % frames.count]
        }
    }

    public func delay(at index: Int) -> Double {
        switch self {
        case .still: 0
        case .animated(_, let delays):
            delays.isEmpty ? 0.1 : min(max(delays[index % delays.count], 0.03), 2.5)
        }
    }
}

/// Pure Embedded Swift media decoder leveraging `ImageCodecs` (GIF/WebP) and `Loom.Photo.decoded`.
public enum DiscoMediaDecoder {
    @export(interface)
    @concurrent
    public static func decode(_ data: [UInt8], maxFrames: Int = 48) async -> DecodedMediaAsset? {
        guard data.count >= 12 else { return nil }
        let s = data.span
        let limit = max(2, maxFrames)

        // Animated GIF
        if s[0] == 0x47 && s[1] == 0x49 && s[2] == 0x46 && s[3] == 0x38,
           let gif = try? GIF(s), gif.infos.count > 1
        {
            let total = gif.infos.count
            let step = total > limit ? max(1, (total + limit - 1) / limit) : 1
            var frames: [Photo] = []
            var delays: [Double] = []
            frames.reserveCapacity(min(total, limit))
            delays.reserveCapacity(min(total, limit))
            var idx = 0
            while idx < total && frames.count < limit {
                if let bmp = try? gif.frame(idx, s) {
                    frames.append(Photo(bmp))
                    let raw = gif.infos[idx].delay ?? 0.1
                    delays.append(min(max((raw < 0.02 ? 0.1 : raw) * Double(step), 0.03), 2.5))
                }
                idx &+= step
            }
            if frames.count > 1 { return .animated(frames: frames, delays: delays) }
            if let first = frames.first { return .still(first) }
        }

        // Animated WebP
        if s[0] == 0x52 && s[1] == 0x49 && s[2] == 0x46 && s[3] == 0x46
            && s[8] == 0x57 && s[9] == 0x45 && s[10] == 0x42 && s[11] == 0x50,
           let webp = try? WebP(s), webp.infos.count > 1
        {
            let total = webp.infos.count
            let step = total > limit ? max(1, (total + limit - 1) / limit) : 1
            var frames: [Photo] = []
            var delays: [Double] = []
            frames.reserveCapacity(min(total, limit))
            delays.reserveCapacity(min(total, limit))
            var idx = 0
            while idx < total && frames.count < limit {
                if let bmp = try? webp.frame(idx, s) {
                    frames.append(Photo(bmp))
                    let raw = webp.infos[idx].delay ?? 0.1
                    delays.append(min(max((raw < 0.02 ? 0.1 : raw) * Double(step), 0.03), 2.5))
                }
                idx &+= step
            }
            if frames.count > 1 { return .animated(frames: frames, delays: delays) }
            if let first = frames.first { return .still(first) }
        }

        guard let photo = await Photo.decoded(data) else { return nil }
        return .still(photo)
    }

    /// Downloads a batch of Discord CDN media URLs concurrently across cores via `Parallel`
    /// (`concurrentMap`) and our pure Embedded Swift TLS 1.3 client.
    @concurrent
    public static func downloadBatch(urls: [String], rest: DiscordRESTClient) async -> [(url: String, bytes: [UInt8])] {
        guard !urls.isEmpty else { return [] }
        let fetched: [[UInt8]] = await (0..<urls.count).concurrentMap { i in
            (try? rest.downloadMedia(url: urls[i], maxBytes: 8 * 1024 * 1024)) ?? []
        }
        var out: [(url: String, bytes: [UInt8])] = []
        out.reserveCapacity(urls.count)
        for i in 0..<urls.count {
            out.append((urls[i], fetched[i]))
        }
        return out
    }
}

/// Thread-safe `Sync.Mutex` cache for decoded Discord CDN images, avatars, and server icons.
public final class DiscoMediaCache: Sendable {
    private struct Storage: Sendable {
        var assets: [String: DecodedMediaAsset] = [:]
        var rawBytes: [String: [UInt8]] = [:]
    }

    private let storage = Sync.Mutex(Storage())

    public init() {}

    public func asset(for url: String) -> DecodedMediaAsset? {
        storage.withLock { $0.assets[url] }
    }

    public func bytes(for url: String) -> [UInt8]? {
        storage.withLock { $0.rawBytes[url] }
    }

    public func insert(url: String, asset: DecodedMediaAsset, raw: [UInt8]) {
        storage.withLock { s in
            if s.assets.count > 240 {
                s.assets.removeAll(keepingCapacity: true)
                s.rawBytes.removeAll(keepingCapacity: true)
            }
            s.assets[url] = asset
            if raw.count <= 4 * 1024 * 1024 {
                s.rawBytes[url] = raw
            }
        }
    }
}

/// Pure Embedded Swift attachment saver writing downloaded bytes into `~/Downloads`.
public enum DiscoFileSaver {
    public static func saveToDownloads(bytes: [UInt8], suggestedFilename: String) -> String? {
        guard !bytes.isEmpty else { return nil }
        let clean = sanitizeFilename(suggestedFilename)
        let folder: String
        if let home = Process.variable("HOME"), !home.isEmpty {
            folder = home + "/Downloads"
        } else {
            folder = Files.temporaryFolder
        }
        let target = folder.hasSuffix("/") ? (folder + clean) : (folder + "/" + clean)
        if Files.write(bytes, to: target) { return target }
        let fallback = Files.temporaryFolder + clean
        return Files.write(bytes, to: fallback) ? fallback : nil
    }

    private static func sanitizeFilename(_ raw: String) -> String {
        let s = raw.utf8Span.span
        var out: [UInt8] = []
        out.reserveCapacity(min(s.count, 96))
        for i in 0..<min(s.count, 96) {
            let b = s[i]
            let ok = (b >= 0x30 && b <= 0x39)
                || (b >= 0x41 && b <= 0x5A)
                || (b >= 0x61 && b <= 0x7A)
                || b == 0x2D || b == 0x5F || b == 0x2E
            out.append(ok ? b : 0x5F)
        }
        let name = String(decoding: out, as: UTF8.self)
        return name.isEmpty || name == "." || name == ".." ? "DiscoTime-attachment.bin" : name
    }
}
