// MediaLightboxView.swift — Full-screen zoomable Image, Animated GIF/WebP, and LoomMedia Video Lightbox.

public import DiscoCore
import Loom
import LoomMedia
public import LoomViews
import VectorSymbols

/// Full-screen floating overlay presenting high-resolution Discord media attachments.
struct DiscoMediaLightboxOverlay: View {
    let store: DiscoStore
    @State private var zoomed: Bool = false

    var body: AnyView {
        guard let att = store.lightboxAttachment else { return AnyView(EmptyView()) }
        let asset = att.isImage ? store.remoteAsset(for: att.url) : nil
        let player = att.isVideo ? store.videoPlayer(for: att.url) : nil

        return AnyView(ZStack {
            Color.black.opacity(0.88)
                .onTapGesture { store.showLightbox = false }

            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(att.filename)
                            .font(TextLook(15, Typeface(weight: 700)))
                            .foregroundStyle(Color.white)
                        Text("\(att.formattedSize)\(att.width > 0 ? " • \(att.width)×\(att.height)" : "")")
                            .font(.caption)
                            .foregroundStyle(Color.white.opacity(0.72))
                    }
                    Spacer()

                    if att.isImage {
                        Button(zoomed ? "Fit" : "Zoom", symbol: zoomed ? .collapse : .expand) {
                            zoomed.toggle()
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(Color.white)
                    }

                    Button("Copy URL", symbol: .link) {
                        store.copyToClipboard(att.url, feedback: "Copied media URL")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.white)

                    Button("Save", symbol: .download) {
                        store.saveAttachment(att)
                    }
                    .buttonStyle(.prominent)

                    Button("Close", symbol: .cross) {
                        store.showLightbox = false
                    }
                    .titles(false)
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.white)
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)

                Spacer()

                if let player {
                    VideoPlayer(player, label: att.filename)
                        .frame(maxWidth: 960, maxHeight: 580)
                        .cornerRadius(12)
                } else if let asset {
                    DiscoMediaImageView(asset: asset, label: att.filename, scaledToFill: zoomed, autoPlay: true)
                        .frame(maxWidth: zoomed ? 1100 : 880, maxHeight: zoomed ? 680 : 560)
                        .cornerRadius(12)
                } else {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Downloading via pure Embedded Swift TLS 1.3…")
                            .font(.caption)
                            .foregroundStyle(Color.white.opacity(0.8))
                    }
                }

                Spacer()
            }
            .padding(16)
        })
    }
}
