import AppKit
import SwiftUI

struct CloudflareWorkerInfo: Identifiable, Sendable {
    var id: String { name }
    let name: String
    let modifiedOn: Date
}

/// Dedicated Cloud & Dev panel with 1-click Wrangler (Cloudflare) and Vercel CLI auth & live deployments.
struct CloudDevView: View {
    @ObservedObject var state: AppState
    var embeddedInHub: Bool = false
    @ObservedObject private var cli = CloudCLIManager.shared

    var body: some View {
        Group {
            if embeddedInHub {
                cloudDevContent
            } else {
                ScrollView {
                    cloudDevContent
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                        .padding(.bottom, 8)
                }
            }
        }
        .onAppear {
            cli.refreshStatus(runWhoami: true)
            CloudflarePoller.shared.refreshNow()
            VercelPoller.shared.refreshNow()
        }
    }

    private var cloudDevContent: some View {
        VStack(alignment: .leading, spacing: embeddedInHub ? 14 : 10) {
            if !embeddedInHub {
                HStack(spacing: 8) {
                    Text("Cloudflare & Vercel")
                        .font(.system(size: 13.5, weight: .bold))
                    Spacer()
                    if !cli.statusMessage.isEmpty {
                        Text(cli.statusMessage)
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Button(action: {
                        cli.refreshStatus(runWhoami: true)
                        CloudflarePoller.shared.refreshNow()
                        VercelPoller.shared.refreshNow()
                    }) {
                        Label("Actualiser", systemImage: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.08))
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }
            } else if !cli.statusMessage.isEmpty {
                Text(cli.statusMessage)
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
            }

                HStack(alignment: .top, spacing: 10) {
                    // MARK: - Cloudflare / Wrangler card
                    VStack(alignment: .leading, spacing: 7) {
                        let hasManualCF = !(KeychainStore.shared.get("cloudflare-api-key") ?? "").isEmpty
                        let cfReady = cli.wranglerConnected || hasManualCF

                        HStack(spacing: 6) {
                            Circle()
                                .fill(cfReady ? Color(hex: "#F38020") : Color.gray)
                                .frame(width: 8, height: 8)
                            Text("Cloudflare")
                                .font(.system(size: 12.5, weight: .semibold))
                            Spacer()
                            Text(cli.wranglerConnected ? "Wrangler OAuth" : (hasManualCF ? "Clé API" : "Déconnecté"))
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(cfReady ? Color(hex: "#F38020") : .secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(cfReady ? Color(hex: "#F38020").opacity(0.16) : Color.white.opacity(0.06))
                                .clipShape(Capsule())
                        }

                        if let acct = cli.wranglerAccountName ?? cli.wranglerEmail {
                            Text("Compte : \(acct)")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        } else {
                            Text("Connecte-toi via Wrangler sans copier de token manuel.")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                                .lineLimit(2)
                        }

                        HStack(spacing: 6) {
                            Button(action: { cli.connectWrangler() }) {
                                HStack(spacing: 4) {
                                    if cli.isLoggingInWrangler {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "link.badge.plus")
                                    }
                                    Text(cli.wranglerConnected ? "Reconnecter Wrangler" : "Connecter via Wrangler")
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                                .foregroundColor(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Color(hex: "#F38020").opacity(0.85))
                                .cornerRadius(7)
                            }
                            .buttonStyle(.plain)
                            .disabled(cli.isLoggingInWrangler)

                            if cli.wranglerConnected {
                                Button(action: { cli.disconnectWrangler() }) {
                                    Image(systemName: "rectangle.portrait.and.arrow.right")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(.secondary)
                                        .padding(5)
                                        .background(Color.white.opacity(0.06))
                                        .cornerRadius(6)
                                }
                                .buttonStyle(.plain)
                                .help("Déconnecter Wrangler")
                            }

                            Spacer()
                            Button(action: {
                                if let u = URL(string: "https://dash.cloudflare.com") { NSWorkspace.shared.open(u) }
                            }) {
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                                    .padding(5)
                                    .background(Color.white.opacity(0.06))
                                    .cornerRadius(6)
                            }
                            .buttonStyle(.plain)
                            .help("Ouvrir Cloudflare Dashboard")
                        }

                        Divider().opacity(0.12)

                        if state.cloudflareWorkers.isEmpty && state.cloudflareDeployments.isEmpty {
                            Text(cfReady ? "Aucun Worker ou Pages récent détecté." : "En attente de connexion Wrangler.")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        } else {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(state.cloudflareWorkers.prefix(3)) { w in
                                    HStack(spacing: 6) {
                                        Image(systemName: "bolt.fill")
                                            .font(.system(size: 9))
                                            .foregroundColor(Color(hex: "#F38020"))
                                        Text(w.name)
                                            .font(.system(size: 11, weight: .medium))
                                            .lineLimit(1)
                                        Spacer()
                                        Text("Worker")
                                            .font(.system(size: 9.5))
                                            .foregroundColor(.secondary)
                                    }
                                }
                                ForEach(state.cloudflareDeployments.prefix(3)) { dep in
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(dep.isSuccess ? Color.green : Color.red)
                                            .frame(width: 6, height: 6)
                                        Text(dep.projectName)
                                            .font(.system(size: 11, weight: .medium))
                                            .lineLimit(1)
                                        Spacer()
                                        Text(dep.environment)
                                            .font(.system(size: 9.5))
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .background(Color.white.opacity(0.05))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.08), lineWidth: 1))
                    .cornerRadius(12)

                    // MARK: - Vercel CLI card
                    VStack(alignment: .leading, spacing: 7) {
                        let hasManualVC = !(KeychainStore.shared.get("vercel-token") ?? "").isEmpty
                        let vcReady = cli.vercelCliConnected || hasManualVC

                        HStack(spacing: 6) {
                            Circle()
                                .fill(vcReady ? Color(hex: "#7C5CFF") : Color.gray)
                                .frame(width: 8, height: 8)
                            Text("Vercel")
                                .font(.system(size: 12.5, weight: .semibold))
                            Spacer()
                            Text(cli.vercelCliConnected ? "Vercel CLI" : (hasManualVC ? "Token" : "Déconnecté"))
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(vcReady ? Color(hex: "#7C5CFF") : .secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(vcReady ? Color(hex: "#7C5CFF").opacity(0.18) : Color.white.opacity(0.06))
                                .clipShape(Capsule())
                        }

                        if let user = cli.vercelUsername {
                            Text("Compte : \(user)")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        } else {
                            Text("Importe ta session `vercel` CLI locale en un clic.")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                                .lineLimit(2)
                        }

                        HStack(spacing: 6) {
                            Button(action: { cli.connectVercelCLI() }) {
                                HStack(spacing: 4) {
                                    if cli.isLoggingInVercel {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "terminal")
                                    }
                                    Text(cli.vercelCliConnected ? "Sync Vercel CLI" : "Connecter Vercel CLI")
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                                .foregroundColor(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Color(hex: "#7C5CFF").opacity(0.85))
                                .cornerRadius(7)
                            }
                            .buttonStyle(.plain)
                            .disabled(cli.isLoggingInVercel)

                            Spacer()

                            Button(action: {
                                if let u = URL(string: "https://vercel.com/dashboard") { NSWorkspace.shared.open(u) }
                            }) {
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                                    .padding(5)
                                    .background(Color.white.opacity(0.06))
                                    .cornerRadius(6)
                            }
                            .buttonStyle(.plain)
                            .help("Ouvrir Vercel Dashboard")
                        }

                        Divider().opacity(0.12)

                        if state.vercelDeployments.isEmpty {
                            Text(vcReady ? "Aucun déploiement récent trouvé." : "En attente de connexion Vercel.")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        } else {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(state.vercelDeployments.prefix(4)) { dep in
                                    Button(action: {
                                        if !dep.url.isEmpty, let u = URL(string: dep.url.hasPrefix("http") ? dep.url : "https://\(dep.url)") {
                                            NSWorkspace.shared.open(u)
                                        }
                                    }) {
                                        HStack(spacing: 6) {
                                            Circle()
                                                .fill(dep.isSuccess ? Color.green : Color.red)
                                                .frame(width: 6, height: 6)
                                            Text(dep.projectName)
                                                .font(.system(size: 11, weight: .medium))
                                                .lineLimit(1)
                                            Spacer()
                                            Text(dep.branch ?? dep.state)
                                                .font(.system(size: 9.5))
                                                .foregroundColor(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .background(Color.white.opacity(0.05))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.08), lineWidth: 1))
                    .cornerRadius(12)
                }
            }
    }
}
