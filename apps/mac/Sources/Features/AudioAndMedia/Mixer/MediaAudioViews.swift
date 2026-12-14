import AppKit
import SwiftUI

// MARK: - 1. Per-App Volume Mixer (FineTune inside Mark)

struct AudioMixerView: View {
    @ObservedObject private var audio = AudioManager.shared
    @State private var showIgnored = false
    @State private var showAllApps = false
    @Environment(\.notchSize) private var notchSize
    private var narrow: Bool { notchSize != .large }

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
        VStack(spacing: 6) {
            // Compact Dual Master Bar: Son (Output) + Micro (Input)
            VStack(spacing: 5) {
                compactDeviceControlRow(
                    isOutput: true,
                    activeDevice: audio.defaultOutputDevice,
                    devices: audio.outputDevices,
                    accent: Color(hex: "#F5F6F8"),
                    emptyLabel: "Aucune sortie audio",
                    badgeText: nil,
                    onSelectDevice: { audio.setDefaultOutput($0) }
                )
                compactDeviceControlRow(
                    isOutput: false,
                    activeDevice: audio.defaultInputDevice,
                    devices: audio.inputDevices,
                    accent: Color(hex: "#D1D5DB"),
                    emptyLabel: "Aucun microphone",
                    badgeText: audio.isMicInUse ? "ACTIF" : nil,
                    onSelectDevice: { audio.setDefaultInput($0) }
                )
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(MarkTheme.cardSurface)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(MarkTheme.hairline))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            // Compact Per-App Header
            HStack(spacing: 6) {
                Text("Apps (\(visibleApps.count))")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(MarkTheme.textSecondary)
                    .lineLimit(1)
                    .fixedSize()

                if audio.isFineTuneRunning {
                    Button(narrow ? "Libérer" : "Libérer autre mixeur") {
                        audio.quitExternalFineTune()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(Color(hex: "#D1D5DB"))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.black)
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75))
                    .clipShape(Capsule())
                }

                Spacer()

                Toggle(String(localized: "nook.mixer.all"), isOn: $showAllApps)
                    .lineLimit(1)
                    .fixedSize()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(Color.white.opacity(0.42))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)

                #if !APPSTORE
                Button {
                    NotificationCenter.default.post(name: .islandCollapse, object: nil)
                    FlowHubController.shared.show(.markAudioMixer)
                } label: {
                    HStack(spacing: 3) {
                        Text("EQ & BT").lineLimit(1).fixedSize()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 8.5, weight: .bold))
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Color(hex: "#E5E7EB"))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.black)
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                #endif

                Button(action: {
                    audio.refreshDevices()
                    audio.refreshProcesses()
                }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help("Actualiser Son, Micro et Apps")
            }

            if let err = audio.lastError {
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield")
                        .foregroundColor(Color(hex: "#F5F6F8"))
                        .font(.system(size: 10.5))
                    Text(err)
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.85))
                        .lineLimit(1)
                    Spacer()
                    Button("Réglages") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(6)
                .background(Color.white.opacity(0.09))
                .cornerRadius(7)
            }

            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(spacing: 4) {
                    if visibleApps.isEmpty {
                        Text("Aucune application audio active — les réglages Son & Micro ci-dessus restent disponibles.")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 10)
                    } else {
                        ForEach(visibleApps) { app in
                            AppAudioRow(
                                app: app,
                                level: audio.audioLevels[app.pid] ?? 0
                            )
                        }
                    }
                }
                .padding(.vertical, 1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 10)
        .padding(.top, 4)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            audio.setVUMeteringActive(true)
            audio.refreshDevices()
            audio.refreshProcesses()
        }
        .onDisappear {
            audio.setVUMeteringActive(false)
        }
    }

    @ViewBuilder
    private func compactDeviceControlRow(
        isOutput: Bool,
        activeDevice: AudioDeviceInfo?,
        devices: [AudioDeviceInfo],
        accent: Color,
        emptyLabel: String,
        badgeText: String?,
        onSelectDevice: @escaping (AudioDeviceInfo) -> Void
    ) -> some View {
        let muted = activeDevice?.isMuted ?? false
        let iconName = isOutput
            ? (muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            : (muted ? "mic.slash.fill" : "mic.fill")

        HStack(spacing: 7) {
            Button {
                if let activeDevice { audio.toggleDeviceMute(activeDevice) }
            } label: {
                Image(systemName: iconName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(muted ? Color(hex: "#F5F6F8") : accent)
                    .frame(width: 24, height: 22)
                    .background(muted ? Color(hex: "#141416") : Color.black)
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.white.opacity(muted ? 0.20 : 0.09), lineWidth: 0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(activeDevice == nil)
            .help(muted ? "Réactiver" : "Couper")

            Menu {
                ForEach(devices) { dev in
                    Button {
                        onSelectDevice(dev)
                    } label: {
                        let current = (dev.id == activeDevice?.id)
                        Label(dev.name, systemImage: current ? "checkmark" : dev.transport.sfSymbol)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(activeDevice?.name ?? emptyLabel)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(MarkTheme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(MarkTheme.textSecondary)
                }
                .frame(width: narrow ? 84 : 155, alignment: .leading)
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(Color.black)
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .menuStyle(.borderlessButton)

            if let badgeText, !narrow {
                Text(badgeText)
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundColor(Color(hex: "#F5F6F8"))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.14))
                    .clipShape(Capsule())
            }

            if let dev = activeDevice {
                Slider(
                    value: Binding(
                        get: { Double(dev.volume) },
                        set: { audio.setDeviceVolume(dev, volume: Float($0)) }
                    ),
                    in: 0...1
                )
                .controlSize(.mini)
                .tint(muted ? Color.white.opacity(0.35) : Color(hex: "#F5F6F8"))

                Text(muted ? "MUTE" : "\(Int(round(dev.volume * 100)))%")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(muted ? Color(hex: "#9CA3AF") : MarkTheme.textSecondary)
                    .frame(width: 36, alignment: .trailing)
            } else {
                Spacer()
            }
        }
    }
}

private struct AppAudioRow: View {
    let app: AudioAppInfo
    let level: Float
    @ObservedObject private var audio = AudioManager.shared
    @Environment(\.notchSize) private var notchSize
    private var narrow: Bool { notchSize != .large }

    private var cfg: SavedAppAudioSettings { audio.settings(for: app) }
    private var ignored: Bool { audio.isIgnored(app.persistenceKey) }

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 8) {
                Image(nsImage: app.icon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 22, height: 22)
                    .cornerRadius(5)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(app.name)
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                        if app.isRunningAudio {
                            Circle()
                                .fill(Color.white.opacity(0.90))
                                .frame(width: 5, height: 5)
                        }
                    }

                    // Mini VU bar
                    GeometryReader { geo in
                        let safeLevel = level.isFinite ? min(1, max(0, CGFloat(level))) : 0
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.08))
                            Capsule()
                                .fill(safeLevel > 0.88 ? Color(hex: "#F5F6F8") : Color.white.opacity(0.72))
                                .frame(width: max(0, geo.size.width * safeLevel))
                        }
                    }
                    .frame(height: 3)
                }
                .frame(width: narrow ? 74 : nil)
                .frame(maxWidth: 135, alignment: .leading)

                // Mute button
                Button(action: { audio.toggleAppMute(for: app) }) {
                    Image(systemName: cfg.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11))
                        .foregroundColor(cfg.isMuted ? Color(hex: "#F5F6F8") : .white.opacity(0.85))
                        .frame(width: 22, height: 22)
                        .background(cfg.isMuted ? Color.white.opacity(0.18) : Color.white.opacity(0.07))
                        .cornerRadius(5)
                }
                .buttonStyle(.plain)

                // Volume slider
                Slider(
                    value: Binding(
                        get: { Double(cfg.volume) },
                        set: { audio.setAppVolume(Float($0), for: app) }
                    ),
                    in: 0...1
                )
                .controlSize(.mini)
                .tint(Color(hex: "#F5F6F8"))
                .disabled(ignored)

                if !narrow {
                    Text("\(Int(round(cfg.volume * cfg.boost.rawValue * 100)))%")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(cfg.boost != .x1 ? Color(hex: "#F5F6F8") : .secondary)
                        .frame(width: 38, alignment: .trailing)
                }

                if narrow {
                    // Boost, output and ignore, in one menu.
                    Menu {
                        Menu("Boost \(cfg.boost.label)") { boosts }
                        Menu("Sortie") { outputs }
                        Button(ignored ? "Réactiver dans Nook" : "Ignorer cette app") { audio.toggleIgnore(for: app) }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(.secondary)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                } else {

                // Boost selector
                Menu { boosts } label: {
                    Text(cfg.boost.label)
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(cfg.boost != .x1 ? Color(hex: "#F5F6F8") : Color.white.opacity(0.08))
                        .foregroundColor(cfg.boost != .x1 ? Color(hex: "#0A0B0E") : .secondary)
                        .cornerRadius(5)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                // Per-app output routing
                Menu { outputs } label: {
                    Image(systemName: cfg.outputDeviceUID == nil ? "arrow.triangle.branch" : "headphones")
                        .font(.system(size: 10.5))
                        .foregroundColor(cfg.outputDeviceUID == nil ? .secondary : Color(hex: "#F5F6F8"))
                        .frame(width: 22, height: 22)
                        .background(cfg.outputDeviceUID == nil ? Color.white.opacity(0.07) : Color.white.opacity(0.16))
                        .cornerRadius(5)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Router vers une sortie audio spécifique")

                Button(action: { audio.toggleIgnore(for: app) }) {
                    Image(systemName: ignored ? "eye" : "eye.slash")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help(ignored ? "Réactiver dans Nook" : "Ignorer cette app")
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color.black)
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(ignored ? 0.04 : 0.08), lineWidth: 0.75))
        .opacity(ignored ? 0.55 : 1.0)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var boosts: some View {
        ForEach(BoostLevel.allCases) { lvl in
            Button(lvl.label) { audio.setAppBoost(lvl, for: app) }
        }
    }

    @ViewBuilder private var outputs: some View {
        Button {
            audio.setAppOutputDevice(nil, for: app)
        } label: {
            Text(cfg.outputDeviceUID == nil ? "✓ Défaut système" : "Défaut système")
        }
        Divider()
        ForEach(audio.outputDevices) { dev in
            Button {
                audio.setAppOutputDevice(dev.uid, for: app)
            } label: {
                Text(cfg.outputDeviceUID == dev.uid ? "✓ \(dev.name)" : dev.name)
            }
        }
    }
}

// MARK: - 2. Output Switcher + Microphone Manager + Bluetooth

struct AudioDevicesView: View {
    @ObservedObject private var audio = AudioManager.shared
    @ObservedObject private var tools = QuickToolsManager.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Output devices
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("Sorties Audio (Casque / HP)", systemImage: "speaker.wave.2.fill")
                            .font(.system(size: 12, weight: .bold))
                        Spacer()
                        Button(action: { audio.refreshDevices() }) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    ForEach(audio.outputDevices) { dev in
                        DeviceControlRow(device: dev, onSelect: {
                            audio.setDefaultOutput(dev)
                        })
                    }
                }

                // Input devices (Microphone Manager)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("Microphones (Entrées)", systemImage: audio.isMicInUse ? "mic.badge.plus" : "mic.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(audio.isMicInUse ? Color(hex: "#F5F6F8") : .primary)
                        if audio.isMicInUse {
                            Text("EN COURS")
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color.white.opacity(0.16))
                                .foregroundColor(Color(hex: "#F5F6F8"))
                                .clipShape(Capsule())
                        }
                        Spacer()
                        HStack(spacing: 5) {
                            Text("Push-to-Talk (⌃⌥)")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(tools.isTalking ? Color(hex: "#F5F6F8") : .secondary)
                            Toggle("", isOn: $tools.pushToTalkEnabled)
                                .labelsHidden()
                                .controlSize(.mini)
                                .tint(Color.white.opacity(0.42))
                                .toggleStyle(.switch)
                        }
                    }

                    ForEach(audio.inputDevices) { dev in
                        DeviceControlRow(device: dev, onSelect: {
                            audio.setDefaultInput(dev)
                        })
                    }
                }

                // Paired Bluetooth Audio
                if !audio.bluetoothDevices.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label("Audio Bluetooth appairés", systemImage: "airpodspro")
                                .font(.system(size: 12, weight: .bold))
                            Spacer()
                            Button(action: { audio.refreshBluetoothDevices() }) {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(audio.bluetoothDevices) { bt in
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(bt.isConnected ? Color(hex: "#F5F6F8") : Color.secondary.opacity(0.4))
                                    .frame(width: 7, height: 7)
                                Text(bt.name)
                                    .font(.system(size: 11.5, weight: .medium))
                                Spacer()
                                Button(bt.isConnected ? "Déconnecter" : "Connecter") {
                                    audio.toggleBluetoothConnection(address: bt.address)
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5, weight: .semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .foregroundColor(bt.isConnected ? Color(hex: "#D1D5DB") : Color(hex: "#0A0B0E"))
                                .background(bt.isConnected ? Color.white.opacity(0.12) : Color(hex: "#F5F6F8"))
                                .cornerRadius(5)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(Color.black)
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            audio.refreshDevices()
            audio.refreshBluetoothDevices()
        }
    }
}

private struct DeviceControlRow: View {
    let device: AudioDeviceInfo
    let onSelect: () -> Void
    @ObservedObject private var audio = AudioManager.shared

    private var isActive: Bool {
        device.isOutput ? device.isDefaultOutput : device.isDefaultInput
    }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onSelect) {
                HStack(spacing: 7) {
                    Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 12))
                        .foregroundColor(isActive ? Color(hex: "#F5F6F8") : .secondary)
                    Image(systemName: device.transport.sfSymbol)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Text(device.name)
                        .font(.system(size: 11.5, weight: isActive ? .semibold : .regular))
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .frame(maxWidth: 210, alignment: .leading)

            Spacer(minLength: 4)

            Button(action: { audio.toggleDeviceMute(device) }) {
                Image(systemName: device.isMuted
                      ? (device.isOutput ? "speaker.slash.fill" : "mic.slash.fill")
                      : (device.isOutput ? "speaker.wave.2" : "mic"))
                    .font(.system(size: 10.5))
                    .foregroundColor(device.isMuted ? Color(hex: "#F5F6F8") : .secondary)
                    .frame(width: 22, height: 20)
            }
            .buttonStyle(.plain)

            Slider(
                value: Binding(
                    get: { Double(device.volume) },
                    set: { audio.setDeviceVolume(device, volume: Float($0)) }
                ),
                in: 0...1
            )
            .frame(width: 115)
            .controlSize(.mini)
            .tint(Color(hex: "#F5F6F8"))

            Text("\(Int(round(device.volume * 100)))%")
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(.secondary)
                .frame(width: 32, alignment: .trailing)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(isActive ? Color(hex: "#0A0A0C") : Color.black)
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(isActive ? 0.16 : 0.07), lineWidth: 0.75))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - 3. 10-Band Equalizer

struct AudioEQView: View {
    @ObservedObject private var audio = AudioManager.shared

    private var eq: EQSettings { audio.store.globalEQ }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Toggle("Égaliseur 10 bandes", isOn: Binding(
                    get: { eq.isEnabled },
                    set: { val in
                        var copy = eq
                        copy.isEnabled = val
                        audio.updateGlobalEQ(copy)
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(Color.white.opacity(0.45))
                .font(.system(size: 12.5, weight: .bold))

                Spacer()

                Button("Réinitialiser") {
                    audio.applyPreset(EQPresetItem.builtIn[0])
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
            }

            // Presets
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(EQPresetItem.builtIn) { preset in
                        let selected = eq.presetName == preset.name && (preset.name == "Plat" ? !eq.isEnabled : eq.isEnabled)
                        Button(preset.name) {
                            audio.applyPreset(preset)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(selected ? Color(hex: "#F5F6F8") : Color.white.opacity(0.07))
                        .foregroundColor(selected ? Color(hex: "#0A0B0E") : .secondary)
                        .clipShape(Capsule())
                    }
                }
            }

            // 10 vertical sliders
            HStack(spacing: 8) {
                ForEach(Array(EQBand.allCases.enumerated()), id: \.offset) { idx, band in
                    let gain = eq.gains.indices.contains(idx) ? eq.gains[idx] : 0
                    VStack(spacing: 4) {
                        Text(String(format: "%+.0f", gain))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundColor(abs(gain) > 0.2 ? .white : .secondary)

                        EQVerticalSlider(
                            value: Binding(
                                get: { gain },
                                set: { audio.setEQBand(index: idx, db: $0) }
                            ),
                            range: EQSettings.minGainDB...EQSettings.maxGainDB
                        )
                        .frame(width: 24, height: 115)

                        Text(band.label)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
            .background(Color.black)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .opacity(eq.isEnabled ? 1 : 0.55)
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct EQVerticalSlider: View {
    @Binding var value: Float
    let range: ClosedRange<Float>

    var body: some View {
        GeometryReader { geo in
            let rawSpan = range.upperBound - range.lowerBound
            let span = CGFloat(rawSpan > 0 ? rawSpan : 1)
            let safeVal = value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : 0
            let normalized = CGFloat(safeVal - range.lowerBound) / span
            let h = max(1, geo.size.height)
            let knobY = h * (1 - normalized)
            let midY = h * 0.5

            ZStack {
                Capsule()
                    .fill(Color.white.opacity(0.12))
                    .frame(width: 4)

                // Fill from 0 dB center line
                Rectangle()
                    .fill(Color(hex: "#F5F6F8").opacity(0.85))
                    .frame(width: 4, height: abs(knobY - midY))
                    .position(x: geo.size.width / 2, y: (knobY + midY) / 2)

                Circle()
                    .fill(Color.white)
                    .frame(width: 12, height: 12)
                    .shadow(radius: 2)
                    .position(x: geo.size.width / 2, y: knobY)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        guard geo.size.height > 1 else { return }
                        let clampedY = max(0, min(geo.size.height, g.location.y))
                        let ratio = Float(1 - (clampedY / geo.size.height))
                        let raw = range.lowerBound + ratio * (range.upperBound - range.lowerBound)
                        if raw.isFinite {
                            value = (raw * 2).rounded() / 2 // 0.5 dB steps
                        }
                    }
            )
        }
    }
}

// MARK: - 4. Notch Audio HUD Pill

struct AudioHUDView: View {
    let payload: AudioHUDPayload

    var body: some View {
        HStack(spacing: 8) {
            if let provider = payload.provider {
                AIProviderLogoView(provider: provider, size: 13)
            } else {
                Image(systemName: payload.iconName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white)
            }

            Text(payload.title)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: payload.hasLevel ? 110 : 200, alignment: .leading)
                .fixedSize(horizontal: !payload.hasLevel, vertical: false)

            if payload.hasLevel { GeometryReader { geo in
                let safeLevel = payload.level.isFinite ? min(1, max(0, CGFloat(payload.level))) : 0
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.16))
                    Capsule()
                        .fill(payload.isMuted ? Color.white.opacity(0.28) : Color.white)
                        .frame(width: max(0, geo.size.width * (payload.isMuted ? 0 : safeLevel)))
                }
            }
            .frame(width: 72, height: 4) }

            Text(payload.subtitle)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.black)
        .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
        .clipShape(Capsule())
        .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
    }
}
