#if !APPSTORE
import AppKit
import SwiftUI

/// A word of the dictionary (or a banned word, a VIP), with its × to remove it.
struct HubChip: View {
    let text: String
    let remove: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 6) {
            Text(text).font(.system(size: 13))
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(hover ? HubTheme.text : HubTheme.muted)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "hub.delete"))
        }
        .padding(.leading, 11)
        .padding(.trailing, 9)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8).fill(HubTheme.field))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.08)))
        .onHover { hover = $0 }
    }
}

// MARK: - Snippets

// MARK: - Styles

#endif
