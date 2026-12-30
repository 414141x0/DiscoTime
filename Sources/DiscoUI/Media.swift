// Pictures, films, sounds and other files of messages.

import DiscoCore
import Loom
import LoomMedia
import LoomViews
import VectorSymbols

struct AttachmentView: View {
    let attachment: DiscordAttachment, all: [DiscordAttachment], store: DiscoStore
    @Environment({ $0.colorScheme }) private var scheme
    private var grounds: Grounds { Grounds(isDark: scheme == .dark) }

    var body: some View {
        if attachment.isImage || attachment.isVideo { picture.contextMenu { menu } } else if attachment.isAudio { sound.contextMenu { menu } } else { file }
    }
    /// As large as it is, but not larger than there is room for.
    private var size: SIMD2<Float> {
        let r = min(max(attachment.aspectRatio, 0.4), 4), w = min(min(attachment.width > 0 ? Float(attachment.width) : 420, 420), 320 * r)
        return SIMD2(w, w / r)
    }
    private var picture: some View {
        let shown = all.filter { $0.isImage || $0.isVideo }, clip = attachment.isVideo ? store.media.clip(attachment.url) : nil
        // Discord makes it smaller, so that not all of it has to be loaded.
        let photo = attachment.isImage ? store.media.photo(attachment.proxyURL.isEmpty ? attachment.url : smaller) : nil
        return ZStack {
            Button(attachment.label, action: { if let i = shown.firstIndex(of: attachment) { store.show(shown, at: i) } }) {
                ZStack {
                    if let p = photo?.photo { MovingImage(p, label: attachment.label, plays: store.playsAnimations) } else if let p = clip?.player, p.status == .ready {
                        VideoPlayer(p, label: attachment.label).controls(false).ignoresKeys(true)
                    } else {
                        grounds.quiet.opacity(0.18)
                        if photo?.hasFailed == true { Text("This picture can't be shown.").font(.caption) } else if attachment.isImage { ProgressView() }
                    }
                }
                .frame(width: size.x, height: size.y).cornerRadius(10)
            }
            .buttonStyle(.bare)
            if attachment.isVideo { FilmButton(attachment: attachment, clip: clip, store: store) }
        }
        .frame(width: size.x, height: size.y)
    }
    private var smaller: String { attachment.proxyURL + (has(attachment.proxyURL, "?") ? "&" : "?") + "width=\(Int(size.x * 2))&height=\(Int(size.y * 2))" }

    private var sound: some View {
        let clip = store.media.clip(attachment.url)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                FilmButton(attachment: attachment, clip: clip, store: store)
                VStack(alignment: .leading, spacing: 1) {
                    Text(attachment.filename).lineLimit(1)
                    Text(attachment.formattedSize).font(.caption).foregroundStyle(grounds.quiet)
                }
                Spacer()
            }
            if let p = clip?.player, p.status == .ready { ProgressView("", value: p.time, total: max(p.duration, 0.1)) }
        }
        .padding(10).background(grounds.side, radius: 10).frame(maxWidth: 360)
    }
    private var file: some View {
        HStack(spacing: 10) {
            Image(.document).symbolStyle(.symbol(22)).foregroundStyle(grounds.quiet)
            VStack(alignment: .leading, spacing: 1) {
                Text(attachment.filename).lineLimit(1)
                Text(attachment.formattedSize).font(.caption).foregroundStyle(grounds.quiet)
            }
            Spacer()
            Button("Save", symbol: .download) { store.save(attachment) }.titles(false).buttonStyle(.borderless).help("Save to Downloads")
        }
        .padding(12).background(grounds.side, radius: 10).frame(maxWidth: 360)
    }
    @ViewBuilder private var menu: some View {
        Button("Save to Downloads", symbol: .download) { store.save(attachment) }
        Button("Copy Address", symbol: .link) { store.copy(attachment.url, "Copied the address") }
    }
}

/// Plays something and stops it, and says when that isn't possible.
private struct FilmButton: View {
    let attachment: DiscordAttachment, clip: RemoteClip?, store: DiscoStore
    var body: some View {
        if clip?.isLoading == true { ProgressView().padding(8).glass(.floating, radius: 20) } else if clip?.hasFailed == true {
            Button("Try Again", symbol: .refresh) { store.play(attachment) }
        } else {
            let p = clip?.player, plays = p?.isPlaying == true
            Button(plays ? "Pause" : "Play", symbol: plays ? .pause : .playFilled) { if plays { p?.pause() } else { store.play(attachment) } }.titles(false).buttonStyle(.prominent)
        }
    }
}

/// One picture or film, as large as there is room for.
struct Lightbox: View {
    let store: DiscoStore

    var body: some View {
        let all = store.lightbox, i = min(store.lightboxIndex, all.count - 1), a = all[i]
        ZStack {
            Color.black.opacity(0.94).onTapGesture { store.closeLightbox() }
            Group {
                if a.isImage {
                    if let p = store.media.photo(a.url)?.photo { MovingImage(p, label: a.label, fills: false) } else if store.media.photo(a.url)?.hasFailed == true { Text("This picture can't be shown.") } else { ProgressView() }
                } else if let p = store.media.clip(a.url)?.player, p.status == .ready { VideoPlayer(p, label: a.label) } else { FilmButton(attachment: a, clip: store.media.clip(a.url), store: store) }
            }
            .padding(.horizontal, 60).padding(.top, 64).padding(.bottom, 40)
            VStack {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(a.filename).fontWeight(650).lineLimit(1)
                        if !a.altText.isEmpty { Text(a.altText).font(.caption).lineLimit(2) }
                    }
                    Spacer()
                    if all.count > 1 {
                        Button("Previous", symbol: .chevronBack) { store.showInLightbox(i - 1) }.disabled(i == 0).keyboardShortcut(KeyChord(.left))
                        Text("\(i + 1) of \(all.count)").font(.caption)
                        Button("Next", symbol: .chevronForward) { store.showInLightbox(i + 1) }.disabled(i + 1 == all.count).keyboardShortcut(KeyChord(.right))
                    }
                    Button("Save", symbol: .download) { store.save(a) }
                    Button("Close", symbol: .cross) { store.closeLightbox() }.keyboardShortcut(KeyChord(.escape))
                }
                .titles(false).buttonStyle(.borderless).padding(14)
                Spacer()
            }
        }
        .foregroundStyle(Color.white)
        .transition(.opacity)
    }
}
