import AppKit
import SwiftUI

#if !APPSTORE

/// Unified Coucou Hub Audio Studio: Per-App Mixer, Output/Mic/Bluetooth Devices, and 10-Band EQ on one spacious page.
struct HubAudioStudioPage: View {
    enum Tab: String, CaseIterable, HubTabItem {
        case mixer   = "Mixeur par App"
        case devices = "Sorties, Micro & Bluetooth"
        case eq      = "Égaliseur 10 bandes"

        var id: String { rawValue }
        var label: String { rawValue }
        var symbol: String {
            switch self {
            case .mixer:   return "slider.horizontal.3"
            case .devices: return "speaker.wave.2.fill"
            case .eq:      return "dial.medium.fill"
            }
        }
    }

    @State var tab: Tab = .mixer
    @State private var showAllApps = false
    @State private var showIgnored = false
    @ObservedObject private var audio = AudioManager.shared
    @ObservedObject private var nowPlaying = NowPlayingManager.shared

    private var visibleApps: [AudioAppInfo] {
        audio.activeApps.filter { app in
            if audio.isIgnored(app.persistenceKey) && !showIgnored { return false }
            if showAllApps { return true }
            let cfg = audio.settings(for: app)
            let customized = cfg.isMuted || cfg.outputDeviceUID != nil || cfg.volume != 1.0 || cfg.boost != .x1
            return app.isRunningAudio || audio.isPinned(app.persistenceKey) || customized
        }
    }

    var body: some View {
        HubPageScaffold(
            title: "Audio Studio",
            subtitle: "Contrôle par application, périphériques de sortie, Bluetooth et égaliseur 10 bandes."
        ) {
            HStack(spacing: 8) {
                if let mic = audio.defaultInputDevice {
                    Button {
                        audio.toggleDeviceMute(mic)
                    } label: {
                        Label(mic.isMuted ? "Micro coupé" : "Couper micro",
                              systemImage: mic.isMuted ? "mic.slash.fill" : "mic.fill")
                    }
                    .buttonStyle(HubButtonStyle(primary: mic.isMuted))
                }
                Button {
                    audio.refreshProcesses()
                    audio.refreshDevices()
                    audio.refreshBluetoothDevices()
                } label: {
                    Label("Actualiser", systemImage: "arrow.clockwise")
                }
                .buttonStyle(HubButtonStyle())
            }
        } content: {
            if nowPlaying.isPlaying {
                HubCard(padding: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "music.note")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(HubTheme.text)
                            .frame(width: 26, height: 26)
                            .background(Color.white.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(nowPlaying.trackTitle.isEmpty ? nowPlaying.sourceName : nowPlaying.trackTitle)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(HubTheme.text)
                            Text("Lecture en cours · \(nowPlaying.sourceName)")
                                .font(.system(size: 10.5))
                                .foregroundColor(HubTheme.secondary)
                        }
                        Spacer()
                    }
                }
            }

            if audio.isFineTuneRunning {
                HubCard(padding: 14) {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(HubTheme.accent)
                        Text("Un autre mixeur audio système est actif (double flux évité).")
                            .font(.system(size: 13))
                        Spacer()
                        Button("Fermer l’autre mixeur") { audio.quitExternalFineTune() }
                            .buttonStyle(HubButtonStyle(primary: true))
                    }
                }
            }

            HubSegmentedTabs(tabs: Tab.allCases, selection: $tab)

            switch tab {
            case .mixer:   mixerSection
            case .devices: devicesSection
            case .eq:      eqSection
            }
        }
        .onAppear {
            audio.setVUMeteringActive(true)
            audio.refreshProcesses()
            audio.refreshDevices()
        }
        .onDisappear { audio.setVUMeteringActive(false) }
    }

    // MARK: - Mixer

    @ViewBuilder
    private var mixerSection: some View {
        HStack {
            HubLabel("Applications actives (\(visibleApps.count))")
            Spacer()
            Toggle("Afficher silencieuses", isOn: $showAllApps)
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 12))
                .foregroundColor(HubTheme.secondary)
            Toggle("Ignorées", isOn: $showIgnored)
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 12))
                .foregroundColor(HubTheme.secondary)
        }

        if visibleApps.isEmpty {
            HubCard {
                HubEmptyState(
                    text: "Aucune application ne joue d’audio actuellement. Lancez Spotify, YouTube ou Discord pour ajuster leur volume individuellement.",
                    color: "#22C55E"
                )
            }
        } else {
            HubCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(visibleApps.enumerated()), id: \.element.id) { idx, app in
                        if idx > 0 { HubDivider() }
                        hubAppRow(app)
                    }
                }
            }
        }

        if let defOut = audio.defaultOutputDevice {
            HubLabel("Sortie principale")
            HubCard {
                HStack(spacing: 14) {
                    Image(systemName: defOut.transport.sfSymbol)
                        .font(.system(size: 16))
                        .foregroundColor(HubTheme.accent)
                    Text(defOut.name)
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 180, alignment: .leading)
                        .lineLimit(1)
                    Slider(
                        value: Binding(
                            get: { Double(defOut.volume) },
                            set: { audio.setDeviceVolume(defOut, volume: Float($0)) }
                        ),
                        in: 0...1
                    )
                    Text("\(Int(round(defOut.volume * 100)))%")
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundColor(HubTheme.secondary)
                        .frame(width: 44, alignment: .trailing)
                    Button(defOut.isMuted ? "Rétablir" : "Muet") {
                        audio.toggleDeviceMute(defOut)
                    }
                    .buttonStyle(HubButtonStyle())
                }
            }
        }
    }

    private func hubAppRow(_ app: AudioAppInfo) -> some View {
        let cfg = audio.settings(for: app)
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(nsImage: app.icon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(HubTheme.text)
                    Text(app.isRunningAudio ? "Audio actif" : "En veille")
                        .font(.system(size: 10.5))
                        .foregroundColor(app.isRunningAudio ? HubTheme.text : HubTheme.muted)
                }

                Spacer()

                Picker("Sortie", selection: Binding(
                    get: { cfg.outputDeviceUID ?? "" },
                    set: { audio.setAppOutputDevice($0.isEmpty ? nil : $0, for: app) }
                )) {
                    Text("Sortie par défaut").tag("")
                    ForEach(audio.outputDevices) { dev in
                        Text(dev.name).tag(dev.uid)
                    }
                }
                .labelsHidden()
                .frame(width: 180)

                Picker("Boost", selection: Binding(
                    get: { cfg.boost },
                    set: { audio.setAppBoost($0, for: app) }
                )) {
                    ForEach(BoostLevel.allCases) { b in
                        Text(b.label).tag(b)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 140)
            }

            HStack(spacing: 12) {
                Button {
                    audio.toggleAppMute(for: app)
                } label: {
                    Image(systemName: cfg.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11.5))
                        .foregroundColor(cfg.isMuted ? Color(hex: "#F5F6F8") : Color(hex: "#D1D5DB"))
                        .frame(width: 24, height: 24)
                        .background(cfg.isMuted ? Color.white.opacity(0.16) : Color.white.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)

                Slider(
                    value: Binding(
                        get: { Double(cfg.volume) },
                        set: { audio.setAppVolume(Float($0), for: app) }
                    ),
                    in: 0...1
                )

                Text("\(Int(round(cfg.volume * 100)))%")
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundColor(HubTheme.secondary)
                    .frame(width: 44, alignment: .trailing)

                Button {
                    audio.togglePin(key: app.persistenceKey)
                } label: {
                    Image(systemName: audio.isPinned(app.persistenceKey) ? "pin.fill" : "pin")
                        .foregroundColor(audio.isPinned(app.persistenceKey) ? HubTheme.accent : HubTheme.muted)
                }
                .buttonStyle(.plain)
            }
        }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
    }

    // MARK: - Devices & Bluetooth

    @ViewBuilder
    private var devicesSection: some View {
        HubLabel("Sorties Audio")
        HubCard(padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(audio.outputDevices.enumerated()), id: \.element.id) { idx, dev in
                    if idx > 0 { HubDivider() }
                    deviceRow(dev, isOutput: true)
                }
            }
        }

        HubLabel("Microphones & Entrées")
        HubCard(padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(audio.inputDevices.enumerated()), id: \.element.id) { idx, dev in
                    if idx > 0 { HubDivider() }
                    deviceRow(dev, isOutput: false)
                }
            }
        }

        if !audio.bluetoothDevices.isEmpty {
            HubLabel("Périphériques Bluetooth appairés")
            HubCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(audio.bluetoothDevices.enumerated()), id: \.element.id) { idx, bt in
                        if idx > 0 { HubDivider() }
                        HStack {
                            Image(systemName: "airpodspro")
                                .foregroundColor(bt.isConnected ? HubTheme.green : HubTheme.muted)
                            Text(bt.name).font(.system(size: 13.5, weight: .medium))
                            Spacer()
                            Button(bt.isConnected ? "Déconnecter" : "Connecter") {
                                audio.toggleBluetoothConnection(address: bt.address)
                            }
                            .buttonStyle(HubButtonStyle(primary: !bt.isConnected))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    }
                }
            }
        }
    }

    private func deviceRow(_ dev: AudioDeviceInfo, isOutput: Bool) -> some View {
        let active = isOutput ? dev.isDefaultOutput : dev.isDefaultInput
        return HStack(spacing: 10) {
            Image(systemName: dev.transport.sfSymbol)
                .font(.system(size: 12))
                .foregroundColor(active ? HubTheme.text : HubTheme.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(dev.name)
                    .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                    .foregroundColor(HubTheme.text)
                if active {
                    Text(isOutput ? "Sortie active" : "Micro actif")
                        .font(.system(size: 10.5))
                        .foregroundColor(HubTheme.secondary)
                }
            }
            Spacer()
            if !active {
                Button("Sélectionner") {
                    if isOutput { audio.setDefaultOutput(dev) }
                    else { audio.setDefaultInput(dev) }
                }
                .buttonStyle(HubButtonStyle())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - Equalizer

    @ViewBuilder
    private var eqSection: some View {
        let eq = audio.store.globalEQ
        HubCard {
            HubRow(title: "Activer l’égaliseur global 10 bandes",
                   detail: "Appliqué en temps réel à vos sorties audio") {
                Toggle("", isOn: Binding(
                    get: { eq.isEnabled },
                    set: { val in
                        var copy = eq
                        copy.isEnabled = val
                        audio.updateGlobalEQ(copy)
                    }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
            }
        }

        HubLabel("Préréglages")
        HubWrap(spacing: 8) {
            ForEach(EQPresetItem.builtIn) { preset in
                let selected = eq.presetName == preset.name && (preset.name == "Plat" ? !eq.isEnabled : eq.isEnabled)
                Button(preset.name) { audio.applyPreset(preset) }
                    .buttonStyle(HubButtonStyle(primary: selected))
            }
        }

        HubLabel("Bandes de fréquences (-12 dB à +12 dB)")
        HubCard {
            HStack(spacing: 14) {
                ForEach(Array(EQBand.allCases.enumerated()), id: \.offset) { idx, band in
                    let gain = eq.gains.indices.contains(idx) ? eq.gains[idx] : 0
                    VStack(spacing: 8) {
                        Text(String(format: "%+.0f", gain))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(abs(gain) > 0.2 ? HubTheme.text : HubTheme.muted)

                        Slider(
                            value: Binding(
                                get: { Double(gain) },
                                set: { audio.setEQBand(index: idx, db: Float($0)) }
                            ),
                            in: Double(EQSettings.minGainDB)...Double(EQSettings.maxGainDB)
                        )
                        .rotationEffect(.degrees(-90))
                        .frame(width: 110, height: 28)
                        .frame(width: 34, height: 118)

                        Text(band.label)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(HubTheme.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 8)
            .opacity(eq.isEnabled ? 1 : 0.55)
        }
    }
}

#endif
