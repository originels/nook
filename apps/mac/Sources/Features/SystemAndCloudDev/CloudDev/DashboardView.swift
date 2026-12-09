import SwiftUI

struct DashboardView: View {
    @ObservedObject var state: AppState
    var embeddedInHub: Bool = false
    @ObservedObject private var manager = DashboardManager.shared

    var body: some View {
        Group {
            if embeddedInHub {
                dashboardBody
            } else {
                VStack(spacing: 0) {
                    // Header
                    HStack {
                        Text("Dashboard")
                            .font(.system(size: 14, weight: .bold))
                        Spacer()

                        vpnPill
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 12)

                    ScrollView {
                        dashboardBody
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
    }

    private var vpnPill: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(manager.isVpnActive ? Color.green : Color.orange)
                .frame(width: 8, height: 8)
            Text(manager.isVpnActive ? "VPN Actif" : "Réseau Local")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(manager.isVpnActive ? .green : .orange)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.white.opacity(0.1))
        .cornerRadius(12)
    }

    private var dashboardBody: some View {
        VStack(spacing: 16) {
            if embeddedInHub {
                HStack {
                    vpnPill
                    Spacer()
                }
                .padding(.horizontal, 16)
            }
                    // IP Section
                    GroupBox {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Adresse IP Publique")
                                    .font(.system(size: 12, weight: .semibold))
                                if let ip = manager.currentIp {
                                    Text(ip)
                                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                                        .foregroundColor(.primary)
                                } else {
                                    Text("IP masquée par défaut")
                                        .font(.system(size: 10))
                                        .foregroundColor(.secondary)
                                }
                            }
                            Spacer()
                            if manager.currentIp == nil {
                                Button(action: { manager.fetchIp() }) {
                                    if manager.isFetchingIp {
                                        ProgressView().scaleEffect(0.5)
                                    } else {
                                        Text("Afficher")
                                            .font(.system(size: 11, weight: .semibold))
                                    }
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    
                    // Servers Section
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Serveurs SSH")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.secondary)
                            Spacer()
                            
                            if !manager.servers.isEmpty {
                                Button(action: { manager.startPing() }) {
                                    HStack(spacing: 4) {
                                        if manager.isPinging {
                                            ProgressView().scaleEffect(0.5).frame(width: 10, height: 10)
                                        } else {
                                            Image(systemName: "network")
                                        }
                                        Text(manager.hasAuthorizedPing ? "Actualiser" : "Autoriser & Scanner")
                                    }
                                    .font(.system(size: 11, weight: .semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(manager.hasAuthorizedPing ? Color.blue : Color.orange)
                            }
                        }
                        .padding(.horizontal, 16)
                        
                        if manager.servers.isEmpty {
                            Text("Aucun serveur trouvé dans ~/.ssh/config")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 16)
                        } else {
                            LazyVStack(spacing: 6) {
                                ForEach(manager.servers, id: \.id) { server in
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(server.host)
                                                .font(.system(size: 12, weight: .semibold))
                                            Text(server.hostname)
                                                .font(.system(size: 9))
                                                .foregroundColor(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        
                                        if let isOnline = server.isOnline {
                                            HStack(spacing: 4) {
                                                Circle()
                                                    .fill(isOnline ? Color.green : Color.red)
                                                    .frame(width: 8, height: 8)
                                                Text(isOnline ? "En ligne" : "Hors ligne")
                                                    .font(.system(size: 10, weight: .bold))
                                                    .foregroundColor(isOnline ? .green : .red)
                                            }
                                        } else {
                                            Text(manager.hasAuthorizedPing ? "En attente..." : "En pause")
                                                .font(.system(size: 10))
                                                .foregroundColor(.secondary)
                                        }
                                    }
                                    .padding(8)
                                    .background(Color(NSColor.controlBackgroundColor).opacity(0.5))
                                    .cornerRadius(8)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                    
                    // Discord / Telegram placeholder
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Intégrations Sociales")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 16)
                            
                        HStack {
                            Text("Discord / Telegram")
                                .font(.system(size: 12, weight: .semibold))
                            Spacer()
                            Text("Bientôt disponible")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(0.1))
                                .cornerRadius(4)
                        }
                        .padding(8)
                        .background(Color(NSColor.controlBackgroundColor).opacity(0.5))
                        .cornerRadius(8)
                        .padding(.horizontal, 16)
                    }
                }
                .padding(.bottom, embeddedInHub ? 0 : 16)
    }
}
