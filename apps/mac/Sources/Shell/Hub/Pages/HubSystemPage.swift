import AppKit
import SwiftUI

#if !APPSTORE

/// Hub page for the Mac's health.
struct HubSystemPage: View {
    var body: some View {
        HubPageScaffold(
            title: tr("Système & Cleaner"),
            subtitle: tr("Batterie, réseau, USB et nettoyage du Mac.")
        ) {
            Button {
                SystemMonitorManager.shared.refreshAll()
            } label: {
                Label(tr("Actualiser"), systemImage: "arrow.clockwise")
            }
            .buttonStyle(HubButtonStyle())
        } content: {
            SystemPillarView(embeddedInHub: true)
        }
    }
}

#endif
