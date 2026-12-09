import AppKit
import SwiftUI

private enum DevCryptoTab: String, CaseIterable, Identifiable {
    case github = "GitHub"
    case docker = "Docker"
    case ssh    = "SSH"
    case crypto = "Crypto"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .github: return "chevron.left.forwardslash.chevron.right"
        case .docker: return "shippingbox.fill"
        case .ssh:    return "terminal.fill"
        case .crypto: return "bitcoinsign.circle.fill"
        }
    }
}

struct DevCryptoView: View {
    var embeddedInHub: Bool = false
    @ObservedObject private var mgr = DevCryptoManager.shared
    @State private var selectedTab: DevCryptoTab = .github
    @State private var newLabel: String = ""
    @State private var newChain: CryptoChain = .eth
    @State private var newAddress: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: embeddedInHub ? 14 : 8) {
            HStack(spacing: 6) {
                ForEach(DevCryptoTab.allCases) { tab in
                    let on = selectedTab == tab
                    Button(action: { selectedTab = tab }) {
                        HStack(spacing: 5) {
                            Image(systemName: tab.icon).font(.system(size: embeddedInHub ? 11.5 : 10))
                            Text(tab.rawValue).font(.system(size: embeddedInHub ? 12.5 : 10.5, weight: on ? .semibold : .medium))
                        }
                        .foregroundColor(on ? .white : Color(hex: "#8E939C"))
                        .padding(.horizontal, embeddedInHub ? 12 : 9)
                        .padding(.vertical, embeddedInHub ? 6 : 4)
                        .background(on ? Color.accentColor.opacity(0.25) : Color.white.opacity(0.04))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                if !embeddedInHub {
                    Button(action: { mgr.refreshAll() }) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                            .padding(5)
                            .background(Color.white.opacity(0.06))
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }
            }

            Group {
                if embeddedInHub {
                    tabContent
                } else {
                    ScrollView {
                        tabContent
                    }
                }
            }
        }
        .padding(.horizontal, embeddedInHub ? 0 : 12)
        .padding(.top, embeddedInHub ? 0 : 4)
        .padding(.bottom, embeddedInHub ? 0 : 6)
        .onAppear { mgr.refreshAll() }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .github: githubSection
        case .docker: dockerSection
        case .ssh:    sshSection
        case .crypto: cryptoSection
        }
    }

    private var githubSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(mgr.ghUsername.map { "Connecté : @\($0)" } ?? "GitHub CLI (gh)")
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                Button("Ouvrir GitHub") {
                    if let u = URL(string: "https://github.com") { NSWorkspace.shared.open(u) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            ForEach(mgr.ghRepos) { repo in
                Button(action: {
                    if let u = URL(string: repo.url) { NSWorkspace.shared.open(u) }
                }) {
                    HStack {
                        Image(systemName: repo.isPrivate ? "lock.fill" : "book.closed")
                            .font(.system(size: 10))
                            .foregroundColor(repo.isPrivate ? .orange : Color(hex: "#38BDF8"))
                        Text(repo.name)
                            .font(.system(size: 11.5, weight: .medium))
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9.5))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(8)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var dockerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Circle().fill(mgr.dockerRunning ? Color.green : Color.red).frame(width: 7, height: 7)
                Text(mgr.dockerRunning ? "Docker / Colima actif" : "Docker arrêté")
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                Button(mgr.isBusyDocker ? "…" : (mgr.dockerRunning ? "Arrêter Colima" : "Démarrer Colima")) {
                    mgr.toggleColima()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(mgr.isBusyDocker)
            }
            if mgr.containers.isEmpty {
                Text("Aucun conteneur Docker.")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            } else {
                ForEach(mgr.containers) { c in
                    HStack {
                        Circle().fill(c.isRunning ? Color.green : Color.gray).frame(width: 6, height: 6)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.name).font(.system(size: 11.5, weight: .medium))
                            Text(c.image).font(.system(size: 9.5)).foregroundColor(.secondary)
                        }
                        Spacer()
                        Button(c.isRunning ? "Stop" : "Start") {
                            mgr.toggleContainer(c)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(8)
                }
            }
        }
    }

    private var sshSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if mgr.sshHosts.isEmpty {
                Text("Aucun hôte trouvé dans ~/.ssh/config.")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            } else {
                ForEach(mgr.sshHosts) { host in
                    HStack {
                        Image(systemName: "terminal.fill")
                            .font(.system(size: 10.5))
                            .foregroundColor(Color(hex: "#38BDF8"))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(host.alias).font(.system(size: 11.5, weight: .semibold))
                            if let hn = host.hostName {
                                Text("\(host.user ?? "root")@\(hn)").font(.system(size: 9.5)).foregroundColor(.secondary)
                            }
                        }
                        Spacer()
                        Button("Connecter") { mgr.openSSHInTerminal(host) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(8)
                }
            }
        }
    }

    private var cryptoSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Picker("", selection: $newChain) {
                    ForEach(CryptoChain.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .frame(width: 68)
                .controlSize(.small)

                TextField("Nom", text: $newLabel)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 80)
                    .controlSize(.small)

                TextField("Adresse publique", text: $newAddress)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)

                Button("Ajouter") {
                    mgr.addWallet(label: newLabel, chain: newChain, address: newAddress)
                    newLabel = ""
                    newAddress = ""
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            if mgr.wallets.isEmpty {
                Text("Ajoutez une adresse publique ETH, SOL ou BTC pour voir le solde.")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            } else {
                ForEach(mgr.wallets) { w in
                    HStack {
                        Text(w.chain.rawValue)
                            .font(.system(size: 9.5, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.2))
                            .foregroundColor(.orange)
                            .cornerRadius(4)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(w.label).font(.system(size: 11.5, weight: .semibold))
                            Text(w.address).font(.system(size: 9)).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Text(w.balanceText)
                            .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                        Button(action: { mgr.removeWallet(w) }) {
                            Image(systemName: "trash").font(.system(size: 10)).foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(8)
                }
            }
        }
    }
}
