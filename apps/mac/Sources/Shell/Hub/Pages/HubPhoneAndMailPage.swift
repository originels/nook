import AppKit
import SwiftUI

#if !APPSTORE

/// Unified Coucou Hub page for Mobile Pairing (Android QR/Wi-Fi + iPhone Botan), Telegram/WhatsApp and Apple Mail.
struct HubPhoneAndMailPage: View {
    enum Tab: String, CaseIterable, HubTabItem {
        case mobile    = "Android & iPhone"
        case messaging = "Telegram & WhatsApp"
        case mail      = "Apple Mail"

        var id: String { rawValue }
        var label: String { rawValue }
        var symbol: String {
            switch self {
            case .mobile:    return "iphone"
            case .messaging: return "paperplane.fill"
            case .mail:      return "envelope.fill"
            }
        }
    }

    @ObservedObject var router: HubRouter
    @State var tab: Tab = .mobile

    var body: some View {
        switch tab {
        case .mobile:
            HubPageScaffold(
                title: "Téléphone & Mobile",
                subtitle: "Connecte ton Android en Wi-Fi (QR code), ton appareil Botan en Bluetooth ou ton iPhone."
            ) {
                tabBar

                HubCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Image(systemName: "qrcode.viewfinder")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(Color(hex: "#F5F6F8"))
                                .frame(width: 28, height: 28)
                                .background(Color.white.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Application Android & Compagnon iPhone")
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundColor(HubTheme.text)
                                Text("Sur Android 11+, installe l’APK v0.6.0, active le serveur local ci-dessous et scanne le QR code. Sur iPhone, passe par l’onglet Telegram & WhatsApp.")
                                    .font(.system(size: 12.5))
                                    .foregroundColor(HubTheme.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                        }

                        HStack(spacing: 10) {
                            Button {
                                if let url = URL(string: "https://github.com/originels/nook/releases") {
                                    NSWorkspace.shared.open(url)
                                }
                            } label: {
                                Label("Voir les Releases GitHub", systemImage: "arrow.down.circle.fill")
                            }
                            .buttonStyle(HubButtonStyle(primary: true))

                            Button {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                    tab = .messaging
                                }
                            } label: {
                                Label("Connecter via Telegram / WhatsApp", systemImage: "paperplane")
                            }
                            .buttonStyle(HubButtonStyle())
                        }
                    }
                }

                AndroidLinkSettingsBox()
                BotanLinkSettingsBox()
            }
            .environment(\.hubPage, .devices)

        case .messaging:
            HubMochisTelegramPage()
                .environment(\.hubTopBar, AnyView(tabBar))
                .environment(\.hubPage, .mochisTelegram)

        case .mail:
            HubMailOverviewPage()
                .environment(\.hubTopBar, AnyView(
                    VStack(alignment: .leading, spacing: 10) {
                        tabBar
                        HStack(spacing: 8) {
                            Spacer()
                            Button { router.page = .mailRules } label: {
                                Label("Règles de tri", systemImage: "line.3.horizontal.decrease")
                            }
                            .buttonStyle(HubButtonStyle())
                            Button { router.page = .mailVIP } label: {
                                Label("VIP", systemImage: "star")
                            }
                            .buttonStyle(HubButtonStyle())
                            Button { router.page = .mailBanned } label: {
                                Label("Bannis", systemImage: "nosign")
                            }
                            .buttonStyle(HubButtonStyle())
                        }
                    }
                ))
                .environment(\.hubPage, .mailOverview)
        }
    }

    private var tabBar: some View {
        HubSegmentedTabs(tabs: Tab.allCases, selection: $tab)
    }
}

#endif
