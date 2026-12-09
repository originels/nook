import AppKit
import SwiftUI

#if !APPSTORE

/// Unified Coucou Hub workspace for Cloudflare, Vercel, GitHub, Docker, SSH/VPN and macOS System/Cleaner.
struct HubDevSystemPage: View {
    enum Tab: String, CaseIterable, HubTabItem {
        case cloud   = "Cloudflare & Vercel"
        case dev     = "GitHub, Docker & Crypto"
        case network = "SSH & VPN"
        case system  = "Système & Cleaner"

        var id: String { rawValue }
        var label: String { rawValue }
        var symbol: String {
            switch self {
            case .cloud:   return "cloud.fill"
            case .dev:     return "shippingbox.fill"
            case .network: return "network"
            case .system:  return "cpu"
            }
        }
    }

    @State var tab: Tab = .cloud

    var body: some View {
        HubPageScaffold(
            title: "Système & Cloud Dev",
            subtitle: "Déploiements Cloudflare & Vercel, dépôts GitHub, Docker, serveurs SSH, Crypto et santé du Mac."
        ) {
            Button {
                refreshActiveTab()
            } label: {
                Label("Actualiser", systemImage: "arrow.clockwise")
            }
            .buttonStyle(HubButtonStyle())
        } content: {
            HubSegmentedTabs(tabs: Tab.allCases, selection: $tab)

            switch tab {
            case .cloud:
                CloudDevView(state: AppState.shared, embeddedInHub: true)
            case .dev:
                DevCryptoView(embeddedInHub: true)
            case .network:
                DashboardView(state: AppState.shared, embeddedInHub: true)
            case .system:
                SystemPillarView(embeddedInHub: true)
            }
        }
    }

    private func refreshActiveTab() {
        switch tab {
        case .cloud:
            CloudCLIManager.shared.refreshStatus(runWhoami: true)
            CloudflarePoller.shared.refreshNow()
            VercelPoller.shared.refreshNow()
        case .dev:
            DevCryptoManager.shared.refreshAll()
        case .network:
            DashboardManager.shared.fetchIp()
            DashboardManager.shared.startPing()
        case .system:
            SystemMonitorManager.shared.refreshAll()
        }
    }
}

#endif
