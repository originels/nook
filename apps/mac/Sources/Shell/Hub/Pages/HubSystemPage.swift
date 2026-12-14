import AppKit
import SwiftUI

#if !APPSTORE

/// Hub page for the Mac's health.
struct HubSystemPage: View {
    var body: some View {
        HubPageScaffold(
            title: "Système & Cleaner",
            subtitle: "Batterie, réseau, USB et nettoyage du Mac."
        ) {
            Button {
                SystemMonitorManager.shared.refreshAll()
            } label: {
                Label("Actualiser", systemImage: "arrow.clockwise")
            }
            .buttonStyle(HubButtonStyle())
        } content: {
            SystemPillarView(embeddedInHub: true)
        }
    }
}

#endif
