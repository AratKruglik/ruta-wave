import SwiftUI

/// The "Filter" field of the Library, playlist and album pages. ⌘F reaches it through `NavigationModel`.
struct FilterField: View {
    @Binding var text: String
    let isLoading: Bool

    @Environment(NavigationModel.self) private var navigation
    @FocusState private var isFocused: Bool
    @State private var owner = UUID()

    var body: some View {
        HStack(spacing: Metrics.space8) {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.rwIcon(Metrics.iconRow))
                .foregroundStyle(.textTertiary)
                .accessibilityHidden(true)
            TextField(text: $text, prompt: Text("Filter").foregroundStyle(.textSecondary)) {
                Text("Filter")
            }
            .textFieldStyle(.plain)
            .font(.rwBody)
            .foregroundStyle(.textPrimary)
            .lineLimit(1)
            .focused($isFocused)
            .focusEffectDisabled()
            .accessibilityLabel("Filter")
            .onExitCommand { if text.isEmpty { isFocused = false } else { text = "" } }
            if isLoading {
                ProgressView().controlSize(.small).accessibilityLabel("Loading")
            } else if !text.isEmpty {
                Button {
                    text = ""
                    isFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.rwIcon(Metrics.iconRow))
                        .foregroundStyle(.textTertiary)
                        .frame(width: Metrics.hitTarget, height: Metrics.hitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IconButtonStyle(hover: .circle))
                .help("Clear filter")
                .accessibilityLabel("Clear filter")
            }
        }
        .padding(.horizontal, Metrics.space12)
        .frame(width: 200, height: Metrics.pillHeight)
        .background(.surfaceFill, in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { isFocused = true }
        .onAppear { navigation.setFilter(owner: owner) }
        .onDisappear {
            navigation.clearFilter(owner: owner)
            if isFocused { navigation.isFilterFocused = false }
        }
        .onChange(of: isFocused) { _, focused in navigation.isFilterFocused = focused }
        .onChange(of: navigation.filterFocusRequests) {
            if navigation.filterOwner == owner { isFocused = true }
        }
    }
}
