import Catalog
import SwiftUI

/// Names that open their page (artist, album, show), joined like a subtitle. A name without an id stays plain text.
/// Font and colour come from the caller, so the links match the line they sit in (#227).
struct ItemLinks: View {
    let refs: [ItemRef]
    var separator = ", "

    @Environment(NavigationModel.self) private var navigation

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(refs.enumerated()), id: \.offset) { index, ref in
                if index > 0 { Text(verbatim: separator).accessibilityHidden(true) }
                if let browseId = ref.browseId {
                    Button { navigation.push(Route(target: BrowseTarget(browseId: browseId))) } label: {
                        Text(verbatim: ref.name)
                    }
                    .buttonStyle(LinkButtonStyle(isAccent: false))
                    .help(ref.name)
                } else {
                    Text(verbatim: ref.name)
                }
            }
        }
        .lineLimit(1)
    }
}

// A button inside another button's label never gets the click, so a row button holds a hidden copy of its links
// for layout and draws the live ones above itself.

private struct LinkSlot {
    let refs: [ItemRef]
    let separator: String
    let font: Font
    let color: Color
    let bounds: Anchor<CGRect>
}

private struct LinkSlotsKey: PreferenceKey {
    static let defaultValue: [LinkSlot] = []
    static func reduce(value: inout [LinkSlot], nextValue: () -> [LinkSlot]) { value += nextValue() }
}

/// The place of `ItemLinks` inside a button label; the button needs `.itemLinkSlots()` to show them.
struct ItemLinkSlot: View {
    let refs: [ItemRef]
    var separator = ", "
    let font: Font
    let color: Color

    var body: some View {
        ItemLinks(refs: refs, separator: separator)
            .font(font)
            .hidden()
            .anchorPreference(key: LinkSlotsKey.self, value: .bounds) {
                [LinkSlot(refs: refs, separator: separator, font: font, color: color, bounds: $0)]
            }
    }
}

extension View {
    /// Draws the links of every `ItemLinkSlot` in this view's subtree where the slot was laid out.
    func itemLinkSlots() -> some View {
        overlayPreferenceValue(LinkSlotsKey.self) { slots in
            GeometryReader { proxy in
                ForEach(slots.indices, id: \.self) { index in
                    let slot = slots[index]
                    let frame = proxy[slot.bounds]
                    ItemLinks(refs: slot.refs, separator: slot.separator)
                        .font(slot.font)
                        .foregroundStyle(slot.color)
                        .frame(width: frame.width, height: frame.height, alignment: .leading)
                        .offset(x: frame.minX, y: frame.minY)
                }
            }
        }
    }
}
