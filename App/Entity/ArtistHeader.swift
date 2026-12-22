import Catalog
import SwiftUI

struct ArtistHeader: View {
    let model: EntityModel
    let artist: ArtistPage
    let isSubscribed: Bool?
    let inset: CGFloat

    @Environment(NowPlayingModel.self) private var nowPlaying
    @Environment(\.requestSignIn) private var requestSignIn
    @Environment(\.themeBase) private var themeBase
    @State private var isSubscribePromptShown = false

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space16) {
            hero
            ViewThatFits(in: .horizontal) {
                actions(showsTitles: true)
                actions(showsTitles: false)
            }
            .padding(.horizontal, inset)
        }
    }

    private var hero: some View {
        Color.clear
            .frame(height: Metrics.artistHeroHeight)
            .overlay {
                GeometryReader { proxy in
                    ArtworkImage(
                        url: artist.thumbnailURL, width: proxy.size.width, height: proxy.size.height, cornerRadius: 0,
                        decodeSide: Metrics.contentMaxWidth)
                }
            }
            .extendedUnderChrome()
            .overlay(alignment: .bottomLeading) {
                Text(artist.name)
                    .font(.rwDisplay)
                    .foregroundStyle(.textPrimary)
                    .padding(Metrics.space24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinearGradient(colors: [.clear, themeBase], startPoint: .top, endPoint: .bottom))
                    .accessibilityAddTraits(.isHeader)
            }
    }

    private func actions(showsTitles: Bool) -> some View {
        let style = ActionLabelStyle(showsTitle: showsTitles)
        return HStack(spacing: Metrics.space12) {
            if let shuffle = artist.shuffle {
                Button { nowPlaying.play(shuffle) } label: { Label("Shuffle", systemImage: "shuffle").labelStyle(style) }
                    .buttonStyle(PillButtonStyle(isProminent: true))
                    .help("Shuffle")
                    .accessibilityLabel("Shuffle")
            }
            if let radio = artist.radio {
                Button { nowPlaying.play(radio) } label: { Label("Radio", systemImage: "dot.radiowaves.left.and.right").labelStyle(style) }
                    .buttonStyle(PillButtonStyle())
                    .help("Radio")
                    .accessibilityLabel("Radio")
            }
            if let isSubscribed {
                Button {
                    if nowPlaying.isSignedIn { model.toggleSubscribed() } else { isSubscribePromptShown = true }
                } label: {
                    Label(isSubscribed ? "Subscribed" : "Subscribe", systemImage: isSubscribed ? "checkmark" : "person.badge.plus")
                        .labelStyle(style)
                }
                .buttonStyle(PillButtonStyle())
                .help(isSubscribed ? "Subscribed" : "Subscribe")
                .accessibilityLabel(isSubscribed ? "Subscribed" : "Subscribe")
                .accessibilityAddTraits(isSubscribed ? .isSelected : [])
                .guestPrompt(isPresented: $isSubscribePromptShown, reason: "Sign in to subscribe", onSignIn: requestSignIn.perform)
            }
            if let count = artist.subscriberCountText {
                Text(count).font(.rwCaption).foregroundStyle(.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            ShareButtons(url: model.shareURL)
        }
    }
}

struct ArtistAbout: View {
    let artist: ArtistPage

    var body: some View {
        if artist.description != nil || artist.viewCountText != nil {
            VStack(alignment: .leading, spacing: Metrics.space12) {
                Text("About")
                    .font(.rwShelfTitle)
                    .foregroundStyle(.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if let description = artist.description, !description.isEmpty { ExpandableText(text: description) }
                if let views = artist.viewCountText {
                    Text(views).font(.rwBody).foregroundStyle(.textSecondary)
                }
            }
        }
    }
}

extension View {
    /// Mirrors the hero under the top bar and the sidebar; before macOS 26 `EntityScreen` lifts the page under the bar instead.
    @ViewBuilder
    func extendedUnderChrome() -> some View {
        if #available(macOS 26, *) { backgroundExtensionEffect() } else { self }
    }
}
