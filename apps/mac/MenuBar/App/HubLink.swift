import Foundation

/// The line to Nook: its commands come in on standard input, the events go out on standard output.
@MainActor
final class HubLink {
    static let shared = HubLink()

    private let encoder = JSONEncoder()
    private var buffer = Data()

    func send(_ event: MenuBarEvent) {
        guard var line = try? encoder.encode(event) else { return }
        line.append(0x0A)
        try? FileHandle.standardOutput.write(contentsOf: line)
    }

    /// `ended` is called once Nook is gone.
    func listen(_ handle: @escaping @MainActor (MenuBarCommand) -> Void, ended: @escaping @MainActor () -> Void) {
        FileHandle.standardInput.readabilityHandler = { file in
            let data = file.availableData
            if data.isEmpty { file.readabilityHandler = nil }
            Task { @MainActor in
                guard !data.isEmpty else { return ended() }
                self.buffer.append(data)
                while let end = self.buffer.firstIndex(of: 0x0A) {
                    let line = self.buffer[..<end]
                    self.buffer = Data(self.buffer[(end + 1)...])
                    if let command = try? JSONDecoder().decode(MenuBarCommand.self, from: line) { handle(command) }
                }
            }
        }
    }
}
