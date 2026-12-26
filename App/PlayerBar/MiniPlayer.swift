import Playback
import AppKit
import SwiftUI

struct MiniPlayerView: View {
    let nowPlaying: NowPlayingModel
    let showMainWindow: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var player: any PlayerPort { nowPlaying.player }

    var body: some View {
        HStack(spacing: Metrics.space12) {
            Button(action: showMainWindow) {
                ArtworkImage(url: player.song?.artworkURL, width: Metrics.miniPlayerArtworkSize, height: artworkHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IconButtonStyle())
            .modifier(LinkPointer())
            .help("Show RutaWave")
            .accessibilityLabel("Show RutaWave")
            VStack(alignment: .leading, spacing: Metrics.space4) {
                titles
                    .accessibilityElement(children: .combine)
                transport
            }
            Spacer(minLength: 0)
        }
        .padding(Metrics.space12)
        .frame(width: Metrics.miniPlayerWidth)
        .overlay(alignment: .bottom) { MiniProgress(nowPlaying: nowPlaying) }
        .windowBackdrop()
        .preferredColorScheme(.dark)
        .noInitialFocus()
        .background(WindowLevel(isFloating: true))
        .background(MiniWindowChrome())
    }

    private var artworkHeight: CGFloat {
        nowPlaying.details?.isVideo == true ? Metrics.miniPlayerArtworkSize * 9 / 16 : Metrics.miniPlayerArtworkSize
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 0) {
            if player.isAd {
                Text("Ad").font(.rwTitle).foregroundStyle(.textPrimary)
            } else if let song = player.song {
                Text(verbatim: song.title).font(.rwTitle).foregroundStyle(.textPrimary).lineLimit(1)
                Text(verbatim: song.artist).font(.rwCaption).foregroundStyle(.textSecondary).lineLimit(1)
            } else {
                Text("Not playing").font(.rwTitle).foregroundStyle(.textSecondary)
            }
        }
    }

    private var transport: some View {
        let hasSong = player.song != nil
        return HStack(spacing: Metrics.space4) {
            BarIconButton(symbol: "backward.fill", size: Metrics.iconTransport - 8, label: "Previous", action: nowPlaying.previous)
                .disabled(!hasSong)
            Button(action: nowPlaying.togglePlay) {
                Group {
                    if nowPlaying.showsSpinner {
                        ProgressView().controlSize(.small)
                    } else {
                        Label(nowPlaying.showsPlay ? "Play" : "Pause", systemImage: nowPlaying.showsPlay ? "play.fill" : "pause.fill")
                            .labelStyle(.iconOnly)
                            .font(.rwIcon(Metrics.iconPlay - 12))
                            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    }
                }
                .foregroundStyle(.textPrimary)
                .frame(width: Metrics.iconPlay, height: Metrics.iconPlay)
                .contentShape(Rectangle())
            }
            .buttonStyle(IconButtonStyle(hover: .circle))
            .disabled(!hasSong && !nowPlaying.isStartHeld)
            .help(nowPlaying.showsPlay ? "Play" : "Pause")
            .accessibilityLabel(nowPlaying.showsPlay ? "Play" : "Pause")
            BarIconButton(symbol: "forward.fill", size: Metrics.iconTransport - 8, label: "Next", action: nowPlaying.next)
                .disabled(!hasSong || player.isAd)
            BarIconButton(
                symbol: "hand.thumbsup", size: Metrics.iconTransport - 8,
                label: "Like", isOn: nowPlaying.likeRating == .like, action: nowPlaying.toggleLike)
                .disabled(!hasSong || player.isAd || !nowPlaying.isSignedIn)
        }
    }
}

/// Reads `elapsed` here so the per-tick updates re-run only this view.
private struct MiniProgress: View {
    let nowPlaying: NowPlayingModel

    var body: some View {
        let player = nowPlaying.player
        let duration = player.song?.duration ?? 0
        let fraction = duration > 0 ? min(max(player.elapsed / duration, 0), 1) : 0
        Rectangle()
            .fill(.strokeSubtle)
            .frame(height: Metrics.progressHeight)
            .overlay(alignment: .leading) {
                GeometryReader { geometry in
                    Rectangle().fill(.accentProgress).frame(width: geometry.size.width * fraction)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Playback position")
            .accessibilityValue(Text(verbatim: PlaybackRules.formatTime(player.elapsed)))
    }
}

/// The scene style hides the title bar, so the window is dragged by its background.
private struct MiniWindowChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> ChromeView { ChromeView() }

    func updateNSView(_ view: ChromeView, context: Context) {}

    final class ChromeView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.isMovableByWindowBackground = true
        }
    }
}

#if DEBUG
#Preview("Playing") {
    MiniPlayerView(nowPlaying: PreviewFixtures.nowPlaying(), showMainWindow: {})
}

#Preview("Not playing") {
    let player = PreviewPlayer()
    player.song = nil
    return MiniPlayerView(nowPlaying: PreviewFixtures.nowPlaying(player), showMainWindow: {})
}
#endif
