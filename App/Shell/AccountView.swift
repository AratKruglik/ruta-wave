import Auth
import SwiftUI

struct AccountView: View {
    let state: AccountModel.State
    /// The personal profile and the channels; rows appear only when there is a channel to switch to.
    let identities: [AccountIdentity]
    let activePageId: String?
    let onSelectIdentity: (AccountIdentity) -> Void
    let isSigningOut: Bool
    let signOutFailed: Bool
    let onHistory: () -> Void
    let onSignOut: () -> Void
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: Metrics.space12) {
            switch state {
            case .loading:
                ProgressView()
            case .loaded(let info):
                AccountHeader(info: info)
            case .failed:
                retry("Couldn't load your account")
            }
            if rows.count > 1 || activePageId != nil {
                Divider().overlay(.strokeSubtle)
                ForEach(rows) { identity in
                    IdentityRow(identity: identity, isActive: identity.pageId == activePageId) { onSelectIdentity(identity) }
                }
            }
            Divider().overlay(.strokeSubtle)
            MenuRow(title: "History", action: onHistory)
            SettingsLink {
                Text("Settings…")
                    .font(.rwBody)
                    .foregroundStyle(.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Metrics.space8)
                    .frame(minHeight: Metrics.hitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IconButtonStyle(hover: .highlight))
            MenuRow(title: "Sign out", action: onSignOut).disabled(isSigningOut)
            if signOutFailed {
                Label("Couldn't clear the saved session", systemImage: "exclamationmark.triangle")
                    .font(.rwCaption)
                    .foregroundStyle(.textPrimary)
            }
        }
        .padding(Metrics.space16)
        .frame(width: 280)
        .noInitialPopoverFocus()
        .popoverSurface()
    }

    /// A way back to the personal profile even when the list failed or left it out.
    private var rows: [AccountIdentity] {
        guard activePageId != nil, !identities.contains(where: { $0.pageId == nil }) else { return identities }
        return [AccountIdentity(name: String(localized: "Personal profile"), avatarURL: nil, pageId: nil)] + identities
    }

    private func retry(_ message: LocalizedStringKey) -> some View {
        VStack(spacing: Metrics.space8) {
            Text(message).font(.rwBody).foregroundStyle(.textSecondary)
            Button("Retry", action: onRetry)
                .buttonStyle(LinkButtonStyle())
                .font(.rwButton)
        }
    }
}

private struct MenuRow: View {
    let title: LocalizedStringKey
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.rwBody)
                .foregroundStyle(isEnabled ? .textPrimary : .textDisabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Metrics.space8)
                .frame(minHeight: Metrics.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(IconButtonStyle(hover: .highlight))
    }
}

private struct IdentityRow: View {
    let identity: AccountIdentity
    let isActive: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Metrics.space8) {
                AccountAvatar(url: identity.avatarURL, size: 24)
                Text(verbatim: identity.name)
                    .font(.rwBody)
                    .foregroundStyle(.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isActive { Image(systemName: "checkmark").foregroundStyle(.textPrimary) }
            }
            .padding(.horizontal, Metrics.space8)
            .frame(minHeight: Metrics.hitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(IconButtonStyle(hover: .highlight))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

private struct AccountHeader: View {
    let info: AccountInfo

    var body: some View {
        VStack(spacing: Metrics.space8) {
            AccountAvatar(url: info.avatarURL, size: 64)
            Text(verbatim: info.name).font(.rwShelfTitle).foregroundStyle(.textPrimary).lineLimit(1)
            if let handle = info.handle {
                Text(verbatim: handle).font(.rwBody).foregroundStyle(.textSecondary).lineLimit(1)
            }
        }
    }
}

#if DEBUG
#Preview("Loaded") {
    AccountView(
        state: .loaded(PreviewFixtures.account),
        identities: [
            AccountIdentity(name: "Personal", avatarURL: nil, pageId: nil),
            AccountIdentity(name: "Music Channel", avatarURL: nil, pageId: "1"),
        ],
        activePageId: "1", onSelectIdentity: { _ in }, isSigningOut: false, signOutFailed: false,
        onHistory: {}, onSignOut: {}, onRetry: {})
}
#endif

#Preview("Failed") {
    AccountView(
        state: .failed, identities: [], activePageId: nil, onSelectIdentity: { _ in },
        isSigningOut: false, signOutFailed: true, onHistory: {}, onSignOut: {}, onRetry: {})
}
