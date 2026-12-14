import AppKit
import SwiftUI

#if !APPSTORE

/// Phone pairing page.
struct HubPhoneAndMailPage: View {
    @ObservedObject var router: HubRouter

    var body: some View {
            HubPageScaffold(
                title: tr("Téléphone & Mobile"),
                subtitle: tr("Connecte ton Android en Wi-Fi (QR code) ou ton iPhone.")
            ) {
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
                                Text(tr("Application Android & Compagnon iPhone"))
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundColor(HubTheme.text)
                                Text(tr("Sur Android 11+, installe l’APK v0.6.0, active le serveur local ci-dessous et scanne le QR code."))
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
                                Label(tr("Voir les Releases GitHub"), systemImage: "arrow.down.circle.fill")
                            }
                            .buttonStyle(HubButtonStyle(primary: true))

                        }
                    }
                }

                AndroidLinkSettingsBox()
            }
            .environment(\.hubPage, .devices)

    }
}

#endif
