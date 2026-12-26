import Catalog
import SwiftUI

/// A podcast episode: plays on a single click, offers only Play, Copy link and Share. No drag, selection or ratings.
struct EpisodeRow: View {
    let episode: Episode

    @Environment(NowPlayingModel.self) private var nowPlaying
    @State private var isHovering = false
    @State private var popover: ItemPopover?

    private var item: MusicItem { .episode(episode) }
    private var isCurrent: Bool { nowPlaying.isPlaying(item) }
    private var isPending: Bool { nowPlaying.isPending(item) }
    private var progress: Int { episode.playedPercent ?? 0 }
    private var isPlayed: Bool { progress >= 100 }

    var body: some View {
        Button { nowPlaying.play(item) } label: {
            HStack(alignment: .top, spacing: Metrics.space12) {
                artwork
                VStack(alignment: .leading, spacing: Metrics.space4) {
                    Text(episode.title)
                        .font(.rwTitle)
                        .foregroundStyle(.textPrimary)
                        .lineLimit(2)
                    if let refs = item.subtitleRefs {
                        ItemLinkSlot(refs: refs, separator: MusicItem.subtitleSeparator, font: .rwCaption, color: .textSecondary)
                    } else if let subtitle = episode.subtitle {
                        Text(subtitle).font(.rwCaption).foregroundStyle(.textSecondary).lineLimit(1)
                    }
                    if let description = episode.description, !description.isEmpty {
                        Text(description).font(.rwCaption).foregroundStyle(.textTertiary).lineLimit(2)
                    }
                    // The live position is in the bar; a stored one here would compete with it (#229).
                    if !isCurrent {
                        if isPlayed {
                            Label("Played", systemImage: "checkmark").font(.rwCaption).foregroundStyle(.textTertiary)
                        } else if progress > 0 {
                            progressBar
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let durationText = episode.durationText {
                    Text(durationText).font(.rwBody).foregroundStyle(.textSecondary).monospacedDigit()
                }
            }
            .padding(Metrics.space8)
            .background(rowFill, in: RoundedRectangle(cornerRadius: Metrics.radiusThumb))
            .contentShape(Rectangle())
        }
        .buttonStyle(IconButtonStyle(hover: .none))
        .disabled(!episode.isAvailable)
        .opacity(episode.isAvailable ? 1 : Metrics.unavailableOpacity)
        .onHover { isHovering = $0 }
        .contextMenu { ItemMenu(item: item, popover: $popover) }
        .itemPopover($popover)
        .accessibilityLabel(accessibilityLabel)
        .itemLinkSlots()
    }

    private var rowFill: Color {
        if isCurrent { .surfaceRaised } else if isHovering { .surfaceFill } else { .clear }
    }

    private var artwork: some View {
        ArtworkImage(
            url: episode.thumbnailURL, width: Metrics.rowThumb, height: Metrics.rowThumb, cornerRadius: Metrics.radiusThumb,
            // The decode size caps the longer side, so a 16:9 cover needs more to fill the square sharply.
            decodeSide: Metrics.rowThumb * 16 / 9)
            .overlay {
                if isCurrent || isPending {
                    ZStack {
                        RoundedRectangle(cornerRadius: Metrics.radiusThumb).fill(.scrim)
                        if isPending {
                            ProgressView().controlSize(.small)
                        } else {
                            NowPlayingGlyph().font(.rwIcon(Metrics.iconRow))
                        }
                    }
                    .accessibilityHidden(true)
                } else if isHovering && episode.isAvailable {
                    ZStack {
                        RoundedRectangle(cornerRadius: Metrics.radiusThumb).fill(.scrim)
                        Image(systemName: "play.fill").font(.rwIcon(Metrics.iconRow)).foregroundStyle(.white)
                    }
                    .accessibilityHidden(true)
                }
            }
    }

    private var progressBar: some View {
        Capsule()
            .fill(.surfaceFill)
            .frame(height: 3)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule().fill(.textSecondary).frame(width: proxy.size.width * Double(min(progress, 100)) / 100)
                }
            }
            .accessibilityHidden(true)
    }

    private var accessibilityLabel: String {
        var parts = [episode.title, episode.subtitle, episode.durationText]
        if isCurrent {
            parts.append(String(localized: "Now playing"))
            if nowPlaying.player.isPaused { parts.append(String(localized: "Paused")) }
        } else if isPlayed {
            parts.append(String(localized: "Played"))
        } else if progress > 0 {
            parts.append(String(localized: "Played \(progress)%"))
        }
        if !episode.isAvailable { parts.append(String(localized: "Unavailable")) }
        return parts.compactMap { $0 }.joined(separator: ", ")
    }
}

#if DEBUG
#Preview("Episodes") {
    VStack(spacing: 0) {
        ForEach(PreviewFixtures.episodes.indices, id: \.self) { EpisodeRow(episode: PreviewFixtures.episodes[$0]) }
    }
    .frame(width: 800)
    .padding()
    .environment(NavigationModel())
    .environment(PreviewFixtures.nowPlaying(signedIn: true))
    .environment(ToastCenter())
    .background(.themeBase)
}
#endif
