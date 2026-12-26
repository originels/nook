import AppKit
import SwiftUI

// The installer, before Nook is used for the first time: choose the plugins, give the
// permissions they ask for (or not: those features stay off), install, done.

@MainActor
final class PluginInstallerController: NSObject, NSWindowDelegate {
    static let shared = PluginInstallerController()

    private var window: NSWindow?

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: NSSize(width: 900, height: 600)),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = tr("Installer Nook")
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isMovableByWindowBackground = true
        win.appearance = NSAppearance(named: .darkAqua)
        win.backgroundColor = .black
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentView = NSHostingView(rootView: PluginInstallerView(onFinish: { [weak self] in self?.finish() }))
        win.center()
        window = win
        NSApp.setActivationPolicy(.regular)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func finish() {
        FeatureConfigManager.shared.hasCompletedSetup = true
        let win = window
        window = nil
        win?.delegate = nil
        win?.close()
        FlowHubController.shared.show(.explorer)
    }

    /// Closed before the end: Nook keeps the plugins it has, and the installer comes back
    /// at the next launch.
    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        window = nil
    }
}

struct PluginInstallerView: View {
    let onFinish: () -> Void

    @ObservedObject private var plugins = PluginRegistry.shared
    @State private var step = 0
    @State private var chosen: Set<String> = Set(PluginCatalog.all.filter(\.suggestedAtInstall).map(\.id))
    @State private var progress: [String: Int] = [:]   // 0 waiting, 1 working, 2 done
    @State private var baseDone = false
    @State private var lastStepAt = Date.distantPast

    private let steps = [tr("Bienvenue"), tr("Plugins"), tr("Autorisations"), tr("Installation"), tr("Prêt")]
    private var chosenManifests: [PluginManifest] { PluginCatalog.all.filter { chosen.contains($0.id) } }

    var body: some View {
        VStack(spacing: 0) {
            stepper
                .padding(.top, 30)
                .padding(.horizontal, 32)
            Group {
                switch step {
                case 0: welcome
                case 1: choose
                case 2: permissions
                case 3: install
                default: ready
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 32)
            .padding(.top, 18)
            footer
                .padding(.horizontal, 32)
                .padding(.bottom, 22)
        }
        .frame(width: 900, height: 600)
        .background(Color.black)
        .foregroundColor(HubTheme.text)
        .preferredColorScheme(.dark)
        .liveLanguage()
    }

    // MARK: Stepper

    private var stepper: some View {
        HStack(spacing: 8) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, name in
                HStack(spacing: 6) {
                    Text(index < step ? "✓" : "\(index + 1)")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(index <= step ? .black : HubTheme.secondary)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(index <= step ? HubTheme.text : Color.white.opacity(0.08)))
                    Text(name)
                        .font(.system(size: 12, weight: index == step ? .semibold : .regular))
                        .foregroundColor(index == step ? HubTheme.text : HubTheme.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
                if index < steps.count - 1 {
                    Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
                }
            }
        }
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer(minLength: 20)
            Text(tr("Bienvenue dans Nook"))
                .font(.system(size: 30, weight: .bold))
            Text(tr("Nook vit dans l’encoche de ton Mac. Tu choisis ce qu’il sait faire : chaque outil est un plugin, que tu ajoutes ou retires quand tu veux."))
                .font(.system(size: 14))
                .foregroundColor(HubTheme.secondary)
                .frame(maxWidth: 560, alignment: .leading)
            VStack(alignment: .leading, spacing: 8) {
                bullet("square.grid.2x2", tr("Choisis tes plugins : Nook reste léger."))
                bullet("hand.raised", tr("Chaque plugin dit ce qu’il demande. Sans ton accord, la fonction reste éteinte."))
                bullet("lock", tr("Rien ne quitte ton Mac sans que tu le saches."))
            }
            .padding(.top, 10)
            Spacer()
        }
    }

    private func bullet(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).frame(width: 20)
            Text(text).font(.system(size: 13))
        }
    }

    private var choose: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(tr("Quels plugins veux-tu ?")).font(.system(size: 20, weight: .bold))
                Text(tr("Tu pourras en ajouter ou en retirer plus tard dans le Hub."))
                    .font(.system(size: 12)).foregroundColor(HubTheme.secondary)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)], spacing: 0) {
                    ForEach(PluginCatalog.all) { m in pluginRow(m) }
                }
            }
        }
    }

    /// One line per plugin, no box: tick, icon, name, what it does, size and what it asks for.
    private func pluginRow(_ m: PluginManifest) -> some View {
        let on = chosen.contains(m.id)
        return Button {
            if on { chosen.remove(m.id) } else { chosen.insert(m.id) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundColor(on ? HubTheme.text : HubTheme.muted)
                VStack(alignment: .leading, spacing: 0) {
                    PluginRowContent(manifest: m, showsLive: false)
                    Text(perms(m).isEmpty ? HubPluginPage.size(m.sizeKB)
                                          : HubPluginPage.size(m.sizeKB) + " · " + tr("Demande : %1$@", perms(m)))
                        .font(.system(size: 10.5))
                        .foregroundColor(HubTheme.muted)
                        .lineLimit(1)
                        .padding(.leading, 48)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 66)
            .overlay(alignment: .bottom) { Rectangle().fill(HubTheme.line).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(m.name)
        .accessibilityValue(on ? tr("Choisi") : tr("Pas choisi"))
    }

    private func perms(_ m: PluginManifest) -> String {
        m.allPermissions.filter { $0 != .keychain }.map(\.displayName).joined(separator: ", ")
    }

    /// The permissions the chosen plugins ask for, each once, with the features that need it.
    private var neededPermissions: [(PluginPermission, [String])] {
        var order: [PluginPermission] = []
        var users: [PluginPermission: [String]] = [:]
        for m in chosenManifests {
            for f in m.features where f.onByDefault {
                for p in f.permissions where p != .keychain {
                    if users[p] == nil { order.append(p) }
                    users[p, default: []].append("\(m.name) · \(f.name)")
                }
            }
        }
        return order.map { ($0, users[$0] ?? []) }
    }

    private var permissions: some View {
        let _ = plugins.permissionsEpoch
        let list = neededPermissions
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(tr("Autorisations")).font(.system(size: 20, weight: .bold))
                Text(tr("macOS te demande ton accord pour chacune. Si tu dis non, seules les fonctions qui en ont besoin restent éteintes. Tu pourras autoriser plus tard."))
                    .font(.system(size: 12)).foregroundColor(HubTheme.secondary)
            }
            if list.isEmpty {
                Text(tr("Tes plugins n’ont besoin d’aucune autorisation."))
                    .font(.system(size: 13)).foregroundColor(HubTheme.secondary).padding(.top, 20)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.element.0) { index, item in
                            permissionRow(item.0, item.1)
                            if index < list.count - 1 { HubDivider() }
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(HubTheme.line))
                }
            }
        }
    }

    private func permissionRow(_ p: PluginPermission, _ users: [String]) -> some View {
        let status = PluginPermissions.status(p)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(p.displayName).font(.system(size: 13, weight: .semibold))
                Text(tr("Pour : %1$@", users.joined(separator: ", ")))
                    .font(.system(size: 11)).foregroundColor(HubTheme.secondary).lineLimit(2)
            }
            Spacer(minLength: 10)
            switch status {
            case .granted:
                Text(tr("✓ Autorisé")).font(.system(size: 12, weight: .medium)).foregroundColor(Color(hex: "#7EE2A8"))
            case .unknown:
                Text(tr("Demandé à la première utilisation")).font(.system(size: 11)).foregroundColor(HubTheme.secondary)
            default:
                Button(tr("Autoriser…")) {
                    Task {
                        await PluginPermissions.request(p)
                        plugins.refreshPermissions()
                    }
                }
                .buttonStyle(HubButtonStyle(primary: true))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var install: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Installation")).font(.system(size: 20, weight: .bold))
            ScrollView {
                VStack(spacing: 0) {
                    installRow(tr("Nook (la base, avec Mark)"), state: baseDone ? 2 : 1)
                    ForEach(chosenManifests) { m in
                        HubDivider()
                        installRow(m.name, state: progress[m.id] ?? 0)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(HubTheme.line))
            }
        }
        .onAppear(perform: runInstall)
    }

    private func installRow(_ name: String, state: Int) -> some View {
        HStack {
            Text(name).font(.system(size: 13, weight: .medium))
            Spacer()
            switch state {
            case 2:  Text(tr("✓ Prêt")).foregroundColor(Color(hex: "#7EE2A8"))
            case 1:  HStack(spacing: 6) { ProgressView().controlSize(.small); Text(tr("Activation…")) }.foregroundColor(HubTheme.secondary)
            default: Text(tr("En attente")).foregroundColor(HubTheme.muted)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 14)
        .frame(height: 40)
    }

    /// The plugins come with Nook for now: installing turns them on, one after the other.
    /// Later, the same rows show the download from GitHub and the signature check.
    private func runInstall() {
        guard !baseDone else { return }
        plugins.replaceInstalled(chosenManifests.map(\.id))
        let ids = chosenManifests.map(\.id)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            baseDone = true
            for id in ids {
                progress[id] = 1
                try? await Task.sleep(for: .milliseconds(220))
                progress[id] = 2
            }
        }
    }

    private var installDone: Bool { baseDone && chosenManifests.allSatisfy { progress[$0.id] == 2 } }

    private var ready: some View {
        let _ = plugins.permissionsEpoch
        let waiting = chosenManifests.flatMap { m in
            m.features.filter { plugins.isOn(m.id, $0.id) && !plugins.missingPermissions(m.id, $0.id).isEmpty }
                .map { "\(m.name) · \($0.name)" }
        }
        return VStack(alignment: .leading, spacing: 12) {
            Spacer(minLength: 10)
            Text(tr("Nook est prêt")).font(.system(size: 28, weight: .bold))
            Text(tr("%1$@ plugins installés. Tu les retrouves dans le Hub, où tu peux en ajouter, en retirer ou couper une fonction.", chosen.count))
                .font(.system(size: 13.5)).foregroundColor(HubTheme.secondary)
            if !waiting.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("En attente d’une autorisation")).font(.system(size: 12, weight: .semibold))
                    Text(waiting.joined(separator: " · ")).font(.system(size: 11.5)).foregroundColor(Color(hex: "#FFB38A"))
                }
                .padding(.top, 6)
            }
            Spacer()
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            if step > 0 && step < 3 {
                Button(tr("Retour")) { go(-1) }.buttonStyle(HubButtonStyle())
            }
            Spacer()
            if step == 1 {
                Text(tr("%1$@ plugins · %2$@", chosen.count, HubPluginPage.size(chosenManifests.reduce(0) { $0 + $1.sizeKB })))
                    .font(.system(size: 12)).foregroundColor(HubTheme.secondary)
                    .padding(.trailing, 8)
            }
            Button(nextTitle) { next() }
                .buttonStyle(HubButtonStyle(primary: true))
                .keyboardShortcut(.defaultAction)
                .disabled(step == 3 && !installDone)
        }
    }

    private var nextTitle: String {
        switch step {
        case 0: return tr("Commencer")
        case 2:
            let missing = neededPermissions.contains { !PluginPermissions.status($0.0).allowsFeature }
            return missing ? tr("Continuer sans les autres") : tr("Continuer")
        case 3: return installDone ? tr("Continuer") : tr("Installation…")
        case 4: return tr("Ouvrir Nook")
        default: return tr("Continuer")
        }
    }

    private func next() {
        if step >= 4 { onFinish(); return }
        go(1)
    }

    /// One step at a time: a second press in the same instant (the button and Return
    /// together) doesn't skip a page.
    private func go(_ delta: Int) {
        guard Date().timeIntervalSince(lastStepAt) > 0.35 else { return }
        lastStepAt = Date()
        step = min(4, max(0, step + delta))
    }
}
