import SwiftUI

/// The insertion line shown where dropped rows would land.
struct DropIndicator: View {
    var body: some View {
        HStack(spacing: 0) {
            Circle().frame(width: Metrics.dropIndicatorCap, height: Metrics.dropIndicatorCap)
            Capsule().frame(height: Metrics.dropIndicator)
        }
        .foregroundStyle(.accentProgress)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
