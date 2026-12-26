import SwiftUI

struct SectionRoot: View {
    let section: SidebarSection
    let isSignedIn: Bool
    @Environment(\.requestSignIn) private var requestSignIn
    @Environment(BrowseStore.self) private var store

    var body: some View {
        if section.requiresAccount, !isSignedIn {
            if section == .podcasts {
                LibraryGuestView(message: "Sign in to see your saved podcasts and Episodes for Later.", onSignIn: requestSignIn.perform)
            } else {
                LibraryGuestView(onSignIn: requestSignIn.perform)
            }
        } else {
            switch section {
            case .home: HomeScreen()
            case .explore: ExploreScreen()
            case .library: LibraryScreen(model: store.library).id(store.generation)
            case .podcasts: PodcastsScreen(model: store.podcasts).id(store.generation)
            }
        }
    }
}

struct RouteScreen: View {
    let route: Route

    @Environment(BrowseStore.self) private var store
    @State private var pushEnd = ContinuousClock.now + .seconds(Motion.push)

    var body: some View {
        Group {
            if case .history = route {
                HistoryScreen(model: store.history)
            } else if case .library = route {
                LibraryScreen(model: store.library)
            } else if let model = store.searchModel(for: route) {
                SearchScreen(model: model)
            } else if let model = store.model(for: route) {
                if case .explore(.charts) = route { ChartsScreen(model: model) } else { BrowseScreen(model: model) }
            } else if let model = store.entityModel(for: route) {
                EntityScreen(model: model)
            } else {
                PlaceholderScreen(title: route.title)
            }
        }
        .id(store.generation)
        .environment(\.pushEnd, pushEnd)
        .navigationBarBackButtonHidden()
    }
}
