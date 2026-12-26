#if !APPSTORE
import AppKit
import SwiftUI

/// Hides the menu bar icons you do not want to see. The work is done by a small program inside Nook
/// (MenuBar/), which only runs while this is on: it starts with Nook, and the icons come
/// back as soon as it stops.
@MainActor
final class MenuBarManager: ObservableObject {
    static let shared = MenuBarManager()

    @Published private(set) var isOn = UserDefaults.standard.bool(forKey: "nook.menuBar.on")
    @Published private(set) var report: MenuBarReport?
    @Published private(set) var failure: String?

    /// The program needs macOS 26, and is left out of builds made without it.
    static var program: URL? {
        guard #available(macOS 26, *) else { return nil }
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/NookMenuBar.app/Contents/MacOS/NookMenuBar")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var crashes = 0
    private var editing: (visible: Bool, key: Bool) = (false, false)
    private var wantsRelaunch = false

    func start() { if isOn { run() } }

    func set(_ on: Bool) {
        isOn = on
        UserDefaults.standard.set(on, forKey: "nook.menuBar.on")
        (failure, crashes) = (nil, 0)
        if on { run() } else { stop() }
    }

    /// The program quits by itself once nobody speaks to it any more.
    func stop() {
        try? input?.close()
        (input, process, report) = (nil, nil, nil)
    }

    func send(_ command: MenuBarCommand) {
        guard let input, var line = try? JSONEncoder().encode(command) else { return }
        line.append(0x0A)
        try? input.write(contentsOf: line)
    }

    /// The page is shown, and its window is in front.
    func edit(visible: Bool, key: Bool) {
        editing = (visible, key)
        send(.edit(visible, isKey: key))
    }

    private func run() {
        guard process == nil, PluginRegistry.shared.isInstalled("menubar"), let program = Self.program else { return }
        let process = Process(), toProgram = Pipe(), fromProgram = Pipe()
        process.executableURL = program
        process.standardInput = toProgram
        process.standardOutput = fromProgram
        process.standardError = FileHandle.nullDevice
        buffer = Data()
        fromProgram.fileHandleForReading.readabilityHandler = { file in
            let data = file.availableData
            if data.isEmpty { file.readabilityHandler = nil; return }
            DispatchQueue.main.async { MainActor.assumeIsolated { MenuBarManager.shared.received(data, from: process) } }
        }
        process.terminationHandler = { ended in
            DispatchQueue.main.async { MainActor.assumeIsolated { MenuBarManager.shared.ended(ended) } }
        }
        do {
            try process.run()
        } catch {
            failure = tr("La barre des menus n’a pas pu démarrer.")
            return
        }
        // Its end must not be held open by other programs Nook starts.
        _ = fcntl(toProgram.fileHandleForWriting.fileDescriptor, F_SETFD, FD_CLOEXEC)
        self.process = process
        input = toProgram.fileHandleForWriting
        _ = fcntl(toProgram.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        if editing.visible { send(.edit(true, isKey: editing.key)) }
    }

    private func received(_ data: Data, from sender: Process) {
        guard sender === process else { return }
        buffer.append(data)
        while let end = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[..<end])
            buffer = Data(buffer[(end + 1)...])
            guard let event = try? JSONDecoder().decode(MenuBarEvent.self, from: line) else { continue }
            switch event {
            case .report(let new): report = new
            case .openHub:         FlowHubController.shared.show(.menuBar)
            case .turnOff:         set(false)
            case .relaunch:        wantsRelaunch = true
            }
        }
    }

    private func ended(_ old: Process) {
        guard old === process else { return }
        (process, input, report) = (nil, nil, nil)
        guard isOn else { return }
        if wantsRelaunch { wantsRelaunch = false; return run() }
        crashes += 1
        guard crashes < 3 else {
            failure = tr("La barre des menus s’est arrêtée plusieurs fois. Désactive puis réactive-la pour réessayer.")
            return
        }
        Task { try? await Task.sleep(for: .seconds(2)); if isOn { run() } }
    }
}
#endif
