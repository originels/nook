import Foundation

@MainActor
final class LocalLLMService: ObservableObject {
    static let shared = LocalLLMService()

    @Published var useLocalAI: Bool = UserDefaults.standard.bool(forKey: "mark.useLocalAI") {
        didSet { UserDefaults.standard.set(useLocalAI, forKey: "mark.useLocalAI") }
    }
    @Published var selectedModel: String = UserDefaults.standard.string(forKey: "mark.localAIModel") ?? "llama3.2:1b" {
        didSet { UserDefaults.standard.set(selectedModel, forKey: "mark.localAIModel") }
    }
    @Published private(set) var availableModels: [String] = []
    @Published private(set) var isServerRunning: Bool = false
    @Published private(set) var isBusy: Bool = false
    @Published var statusNote: String = ""

    private init() {
        refreshStatus()
    }

    func refreshStatus() {
        guard let url = URL(string: "http://127.0.0.1:11434/api/tags") else { return }
        let req = URLRequest(url: url, timeoutInterval: 2.0)
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, _ in
            let ok = (resp as? HTTPURLResponse)?.statusCode == 200
            var models: [String] = []
            if let data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let list = json["models"] as? [[String: Any]] {
                models = list.compactMap { $0["name"] as? String }
            }
            Task { @MainActor in
                self?.isServerRunning = ok
                self?.availableModels = models
                if let first = models.first, !models.contains(self?.selectedModel ?? "") {
                    self?.selectedModel = first
                }
            }
        }.resume()
    }

    func ensureReadyInBackground() {
        guard !isBusy else { return }
        guard let url = URL(string: "http://127.0.0.1:11434/api/tags") else { return }
        let req = URLRequest(url: url, timeoutInterval: 1.5)
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, _ in
            let ok = (resp as? HTTPURLResponse)?.statusCode == 200
            var models: [String] = []
            if let data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let list = json["models"] as? [[String: Any]] {
                models = list.compactMap { $0["name"] as? String }
            }
            Task { @MainActor in
                guard let self else { return }
                self.isServerRunning = ok
                self.availableModels = models
                if let first = models.first, !models.contains(self.selectedModel) {
                    self.selectedModel = first
                }
                if !ok || models.isEmpty {
                    self.installAndStartOllama()
                }
            }
        }.resume()
    }

    func installAndStartOllama() {
        guard !isBusy else { return }
        isBusy = true
        statusNote = tr("Préparation de Nook IA locale…")

        Task {
            let resultNote = await Task.detached(priority: .userInitiated) {
                let env = ShellTools.defaultEnv()
                var ollamaPath = ShellTools.findExecutable(["ollama"])?.path

                if ollamaPath == nil, let brew = ShellTools.findExecutable(["brew"])?.path {
                    _ = Self.runSync(brew, ["install", "ollama"], env: env)
                    ollamaPath = ShellTools.findExecutable(["ollama"])?.path
                }
                guard let ollama = ollamaPath else {
                    return tr("❌ Moteur hors-ligne indisponible (Homebrew requis).")
                }

                // Start local inference server detached if not listening
                let pServe = Process()
                pServe.executableURL = URL(fileURLWithPath: ollama)
                pServe.arguments = ["serve"]
                pServe.environment = env
                try? pServe.run()
                try? await Task.sleep(nanoseconds: 1_500_000_000)

                // Pull lightweight local model if needed
                let listOut = Self.runSync(ollama, ["list"], env: env)
                if !listOut.contains("llama3.2:1b") {
                    _ = Self.runSync(ollama, ["pull", "llama3.2:1b"], env: env)
                }
                return tr("✓ Nook IA locale prête.")
            }.value

            self.isBusy = false
            self.statusNote = resultNote
            self.refreshStatus()
        }
    }

    nonisolated private static func runSync(_ path: String, _ args: [String], env: [String: String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do {
            try p.run()
            p.waitUntilExit()
            return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }

    func ask(prompt: String, context: String? = nil) async -> String {
        guard let url = URL(string: "http://127.0.0.1:11434/api/generate") else {
            return tr("URL Ollama invalide.")
        }
        isBusy = true
        defer { isBusy = false }

        var fullPrompt = prompt
        if let context, !context.isEmpty {
            fullPrompt = "Contexte :\n\(context)\n\nQuestion :\n\(prompt)"
        }

        var req = URLRequest(url: url, timeoutInterval: 60)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": selectedModel,
            "prompt": fullPrompt,
            "stream": false
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let response = json["response"] as? String else {
                return tr("Modèle local indisponible (vérifiez qu'Ollama tourne avec `%1$@`).", selectedModel)
            }
            return response.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return tr("Ollama non démarré sur 127.0.0.1:11434 (`ollama serve`).")
        }
    }
}
