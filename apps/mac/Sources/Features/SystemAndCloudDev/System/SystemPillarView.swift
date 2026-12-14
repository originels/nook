import SwiftUI

private enum SystemTab: String, CaseIterable, Identifiable {
    case energy  = "Énergie & Apps"
    case battery = "Batterie & Disque"
    case network = "Réseau & USB"
    case privacy = "Micro & Caméra"
    case mole    = "Cleaner"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .energy:  return "bolt.fill"
        case .battery: return "battery.75"
        case .network: return "network"
        case .privacy: return "hand.raised.fill"
        case .mole:    return "sparkles"
        }
    }
}

struct SystemPillarView: View {
    var embeddedInHub: Bool = false
    @ObservedObject private var sys = SystemMonitorManager.shared
    @ObservedObject private var audio = AudioManager.shared
    @State private var selectedTab: SystemTab = .energy
    /// The Hub window is on screen (always true in the notch).
    @Environment(\.hubVisible) private var visible

    var body: some View {
        VStack(alignment: .leading, spacing: embeddedInHub ? 14 : 8) {
            // Sub-navigation segmented bar
            HStack(spacing: 6) {
                ForEach(SystemTab.allCases) { tab in
                    let on = selectedTab == tab
                    Button(action: { selectedTab = tab }) {
                        HStack(spacing: 5) {
                            Image(systemName: tab.icon)
                                .font(.system(size: embeddedInHub ? 11.5 : 10))
                            Text(tr(tab.rawValue))
                                .font(.system(size: embeddedInHub ? 12.5 : 10.5, weight: on ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .foregroundColor(on ? .white : Color(hex: "#8E939C"))
                        .padding(.horizontal, embeddedInHub ? 12 : 9)
                        .padding(.vertical, embeddedInHub ? 6 : 4)
                        .background(on ? Color.accentColor.opacity(0.25) : Color.white.opacity(0.04))
                        .overlay(Capsule().stroke(on ? Color.accentColor.opacity(0.45) : Color.white.opacity(0.05), lineWidth: 0.75))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                if !embeddedInHub {
                    Button(action: { sys.refreshAll() }) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                            .padding(5)
                            .background(Color.white.opacity(0.06))
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                    .help(tr("Actualiser"))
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
        .onAppear { sys.setWatched(visible) }
        .onDisappear { sys.setWatched(false) }
        .onChange(of: visible) { _, on in sys.setWatched(on) }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .energy:
            energyAndAutoLaunchSection
        case .battery:
            batteryAndStorageSection
        case .network:
            networkAndUSBSection
        case .privacy:
            privacySection
        case .mole:
            moleSection
        }
    }

    // MARK: - 1. Énergie & Auto App Launch

    private var energyAndAutoLaunchSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Smart Sleep card (Closed-Lid toggle now lives directly in the Notch Express actions)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "moon.zzz.fill")
                        .foregroundColor(sys.smartSleepActive ? Color(hex: "#F59E0B") : .secondary)
                    Text(tr("Smart Sleep (Anti-veille)"))
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if sys.smartSleepActive && sys.smartSleepRemainingSeconds > 0 {
                        Text("\(sys.smartSleepRemainingSeconds / 60)m\(sys.smartSleepRemainingSeconds % 60)s")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundColor(Color(hex: "#F59E0B"))
                    }
                }
                Text(tr("Empêche la veille pendant un téléchargement ou rendu (le mode Capot fermé est accessible en 1 clic dans l’encoche)."))
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)

                HStack(spacing: 6) {
                    Button(action: { sys.toggleSmartSleep(minutes: 0) }) {
                        Text(sys.smartSleepActive ? tr("Désactiver") : tr("Activer"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(sys.smartSleepActive ? Color.orange : Color.white.opacity(0.12))
                            .cornerRadius(7)
                    }
                    .buttonStyle(.plain)

                    if !sys.smartSleepActive {
                        ForEach([15, 60], id: \.self) { min in
                            Button("\(min) min") { sys.toggleSmartSleep(minutes: min) }
                                .font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Color.white.opacity(0.06))
                                .cornerRadius(7)
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(Color.white.opacity(0.05))
            .cornerRadius(12)

            // Auto App Launch
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(tr("Auto App Launch (au lancement de Nook)"))
                        .font(.system(size: 11.5, weight: .semibold))
                    Spacer()
                    Button(action: { sys.addAutoLaunchApp() }) {
                        Label(tr("Ajouter"), systemImage: "plus")
                            .font(.system(size: 10.5, weight: .medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.10))
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }

                if sys.autoLaunchApps.isEmpty {
                    Text(tr("Aucune application configurée."))
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                } else {
                    ForEach(sys.autoLaunchApps) { app in
                        HStack(spacing: 8) {
                            Toggle("", isOn: Binding(
                                get: { app.enabled },
                                set: { _ in sys.toggleAutoLaunchApp(app) }
                            ))
                            .labelsHidden()
                            .controlSize(.mini)
                            .toggleStyle(.switch)

                            Text(app.name)
                                .font(.system(size: 11, weight: .medium))
                            Spacer()
                            Button(action: { sys.removeAutoLaunchApp(app) }) {
                                Image(systemName: "trash")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(10)
            .background(Color.white.opacity(0.05))
            .cornerRadius(10)
        }
    }

    // MARK: - 2. Battery Health & Storage Monitor

    private var batteryAndStorageSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Battery Health
            HStack(spacing: 8) {
                StatPill(
                    icon: sys.battery.isCharging ? "battery.100.bolt" : "battery.75",
                    color: "#22C55E",
                    title: tr("Charge"),
                    value: sys.battery.hasBattery ? "\(sys.battery.percentage)%" : tr("Secteur")
                )
                StatPill(
                    icon: "heart.fill",
                    color: "#38BDF8",
                    title: tr("Santé Batterie"),
                    value: sys.battery.hasBattery ? "\(sys.battery.healthPercent)%" : "N/A"
                )
                StatPill(
                    icon: "arrow.triangle.2.circlepath",
                    color: "#A78BFA",
                    title: "Cycles",
                    value: sys.battery.hasBattery ? "\(sys.battery.cycleCount)" : "0"
                )
                StatPill(
                    icon: "thermometer.medium",
                    color: "#F97316",
                    title: tr("Température"),
                    value: sys.battery.temperatureC > 0 ? String(format: "%.1f °C", sys.battery.temperatureC) : "—"
                )
            }

            // Storage Monitor
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(tr("Stockage Mac"))
                        .font(.system(size: 11.5, weight: .semibold))
                    Spacer()
                    if sys.diskTotalBytes > 0 {
                        Text("\(SystemMonitorManager.formatBytes(sys.diskFreeBytes)) \(tr("libres")) / \(SystemMonitorManager.formatBytes(sys.diskTotalBytes))")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                    }
                    Button(action: { sys.scanStorageFolders() }) {
                        Text(sys.isScanningStorage ? tr("Analyse…") : tr("Analyser dossiers"))
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.10))
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                    .disabled(sys.isScanningStorage)
                }

                if !sys.storageFolders.isEmpty {
                    ForEach(sys.storageFolders) { folder in
                        HStack {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 10))
                                .foregroundColor(Color(hex: "#38BDF8"))
                            Text(folder.name)
                                .font(.system(size: 11))
                            Spacer()
                            Text(SystemMonitorManager.formatBytes(folder.bytes))
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            .padding(10)
            .background(Color.white.opacity(0.05))
            .cornerRadius(10)
        }
    }

    // MARK: - 3. Network Monitor, App Connections & USB

    private var networkAndUSBSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                StatPill(
                    icon: "arrow.down.circle.fill",
                    color: "#22C55E",
                    title: "Download",
                    value: SystemMonitorManager.formatRate(sys.downloadBytesPerSec)
                )
                StatPill(
                    icon: "arrow.up.circle.fill",
                    color: "#38BDF8",
                    title: "Upload",
                    value: SystemMonitorManager.formatRate(sys.uploadBytesPerSec)
                )
                StatPill(
                    icon: "cable.connector",
                    color: "#F59E0B",
                    title: tr("USB Connectés"),
                    value: "\(sys.usbDevices.count)"
                )
            }

            HStack(alignment: .top, spacing: 8) {
                // USB list
                VStack(alignment: .leading, spacing: 5) {
                    Text(tr("Périphériques USB"))
                        .font(.system(size: 11, weight: .semibold))
                    if sys.usbDevices.isEmpty {
                        Text(tr("Aucun périphérique USB externe."))
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(sys.usbDevices.prefix(5)) { dev in
                            HStack(spacing: 5) {
                                Image(systemName: "cable.connector")
                                    .font(.system(size: 9.5))
                                    .foregroundColor(Color(hex: "#F59E0B"))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(dev.name).font(.system(size: 10.5, weight: .medium)).lineLimit(1)
                                    Text(dev.vendor).font(.system(size: 9)).foregroundColor(.secondary).lineLimit(1)
                                }
                            }
                        }
                    }
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(Color.white.opacity(0.05))
                .cornerRadius(10)

                // App Network Connections
                VStack(alignment: .leading, spacing: 5) {
                    Text(tr("Connexions par App"))
                        .font(.system(size: 11, weight: .semibold))
                    if sys.appConnections.isEmpty {
                        Text(tr("Aucune connexion active détectée."))
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(sys.appConnections.prefix(6)) { conn in
                            HStack(spacing: 4) {
                                Text(conn.processName)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .lineLimit(1)
                                Spacer()
                                Text(conn.remote)
                                    .font(.system(size: 9.5).monospacedDigit())
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(Color.white.opacity(0.05))
                .cornerRadius(10)
            }
        }
    }

    // MARK: - 4. Microphone & Camera Indicators

    private var privacySection: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(audio.isMicInUse ? Color.orange : Color(hex: "#22C55E"))
                        .frame(width: 8, height: 8)
                    Text("Microphone")
                        .font(.system(size: 12, weight: .semibold))
                }
                Text(audio.isMicInUse ? tr("Micro actuellement utilisé") : tr("Micro inactif"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(audio.isMicInUse ? .orange : .secondary)
                Text(tr("Entrée : %1$@", audio.defaultInputDevice?.name ?? tr("Aucune")))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(Color.white.opacity(0.05))
            .cornerRadius(10)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(sys.isCameraInUse ? Color.green : Color.gray)
                        .frame(width: 8, height: 8)
                    Text(tr("Caméra"))
                        .font(.system(size: 12, weight: .semibold))
                }
                Text(sys.isCameraInUse ? tr("Caméra active") : tr("Caméra inactive"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(sys.isCameraInUse ? .green : .secondary)
                Text(tr("Surveillance CoreMediaIO en direct"))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(Color.white.opacity(0.05))
            .cornerRadius(10)
        }
    }

    // MARK: - 5. Mole Cleaner (tw93/Mole)

    private var moleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Mac Cleaner", systemImage: "sparkles")
                    .font(.system(size: 12, weight: .bold))
                Spacer()
                if !sys.moleInstalled {
                    Button(sys.moleBusy ? tr("Installation…") : tr("Installer Cleaner")) {
                        sys.installMole()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(sys.moleBusy)
                } else {
                    Text(tr("Prêt ✓"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.green)
                }
            }

            HStack(spacing: 6) {
                Button(tr("Aperçu (dry-run)")) { sys.runMole(["clean", "--dry-run"]) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!sys.moleInstalled || sys.moleBusy)

                Button(tr("Nettoyer Mac")) { sys.runMole(["clean"]) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!sys.moleInstalled || sys.moleBusy)

                Button(tr("Purger Projets")) { sys.runMole(["purge"]) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!sys.moleInstalled || sys.moleBusy)

                Button(tr("Optimiser")) { sys.runMole(["optimize"]) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!sys.moleInstalled || sys.moleBusy)
            }

            if !sys.moleOutput.isEmpty {
                Text(sys.moleOutput)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(6)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.04))
                    .cornerRadius(8)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.05))
        .cornerRadius(10)
    }
}

private struct StatPill: View {
    let icon: String
    let color: String
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                    .foregroundColor(Color(hex: color))
                Text(title)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(size: 13, weight: .bold).monospacedDigit())
                .foregroundColor(Color(hex: "#F5F6F8"))
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05))
        .cornerRadius(10)
    }
}
