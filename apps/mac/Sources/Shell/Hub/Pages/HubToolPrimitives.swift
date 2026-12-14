import SwiftUI

#if !APPSTORE

private struct HubTopBarKey: EnvironmentKey {
    static let defaultValue: AnyView? = nil
}

extension EnvironmentValues {
    /// Optional tab bar injected directly under `HubHero` when hosting sub-pages in a unified tab view.
    var hubTopBar: AnyView? {
        get { self[HubTopBarKey.self] }
        set { self[HubTopBarKey.self] = newValue }
    }
}

/// Forces every legacy `GroupBox` rendered inside Mark Hub to adopt the monochrome OLED card style.
struct HubGroupBoxStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            configuration.label
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(HubTheme.text)
            configuration.content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75)
        )
    }
}

protocol HubTabItem: Hashable, Identifiable {
    var label: String { get }
    var symbol: String { get }
}

/// Compact monochrome pill-bar tabs aligned with Notch Passwords & Clipboard.
struct HubSegmentedTabs<Tab: HubTabItem>: View {
    let tabs: [Tab]
    @Binding var selection: Tab

    var body: some View {
        HStack(spacing: 6) {
            ForEach(tabs) { tab in
                let active = selection == tab
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        selection = tab
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(tab.label)
                            .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundColor(active ? Color(hex: "#0A0B0E") : HubTheme.body)
                    .padding(.horizontal, 11)
                    .frame(height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(active ? Color(hex: "#F5F6F8") : Color.white.opacity(0.045))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(active ? Color.clear : Color.white.opacity(0.08), lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }
}

#endif
