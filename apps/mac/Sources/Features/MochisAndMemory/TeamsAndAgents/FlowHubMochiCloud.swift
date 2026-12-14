#if !APPSTORE
import AppKit
import SwiftUI

// Mochis › Cloud: Coucou Cloud, where a repo Mochi keeps working while the Mac sleeps.
// The setup (GitHub, the Anthropic key, the GitHub app on the repositories), then where it
// stands: the account, this month's runs, which Mochis run there, the last runs.
// Everything goes through `brain cloud …`: the app keeps no Cloud token of its own.

/// The little cloud on a Mochi that runs in Coucou Cloud: on the team, on its results.
struct CloudBadge: View {
    static let tint = Color(hex: "#60A5FA")

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "cloud.fill").font(.system(size: 9, weight: .bold))
            Text(String(localized: "hub.cloud.badge"))
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundColor(Self.tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(Self.tint.opacity(0.12)))
        .lineLimit(1)
        .help(String(localized: "hub.cloud.badge-help"))
    }
}

#endif
