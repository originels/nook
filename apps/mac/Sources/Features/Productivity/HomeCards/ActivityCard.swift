import AppKit
import SwiftUI

// MARK: - Activity of the day
// A Mac has no Health data: the iPhone writes the day's figures in a small text file on iCloud
// Drive (a Shortcut run by an automation), and Nook reads the file chosen in the Hub. Nothing leaves
// the Mac.

@MainActor
final class DayActivity: ObservableObject {
    static let shared = DayActivity()

    struct Figures: Equatable {
        var steps: Int?
        var distance: Double?
        var calories: Int?
        var minutes: Int?
        var isEmpty: Bool { steps == nil && distance == nil && calories == nil && minutes == nil }
    }

    @Published private(set) var file = UserDefaults.standard.string(forKey: "nook.activity.file").map { URL(fileURLWithPath: $0) }
    @Published private(set) var figures = Figures()
    @Published private(set) var date: Date?

    var isToday: Bool { date.map(Calendar.current.isDateInToday) ?? false }

    func choose() {
        let panel = NSOpenPanel()
        panel.message = tr("Choisis le fichier écrit par ton iPhone")
        panel.allowedContentTypes = [.plainText]
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        UserDefaults.standard.set(url.path, forKey: "nook.activity.file")
        file = url
        refresh()
    }

    func forget() {
        UserDefaults.standard.removeObject(forKey: "nook.activity.file")
        (file, figures, date) = (nil, Figures(), nil)
    }

    func refresh() {
        guard let file else { return }
        Task.detached(priority: .utility) {
            // Asks iCloud for the latest version, then reads what is there.
            try? FileManager.default.startDownloadingUbiquitousItem(at: file)
            let text = try? String(contentsOf: file, encoding: .utf8)
            let date = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
            let figures = text.map(Self.read) ?? Figures()
            await MainActor.run { (self.figures, self.date) = (figures, date) }
        }
    }

    /// One figure a line, with its name: "pas 8421", "distance: 5,2 km"…
    nonisolated static func read(_ text: String) -> Figures {
        var figures = Figures()
        for line in text.lowercased().split(whereSeparator: \.isNewline) {
            let joined = line.replacingOccurrences(of: #"(?<=\d)[\s  ](?=\d{3}(\D|$))"#, with: "", options: .regularExpression)
            guard let found = joined.range(of: #"\d+([.,]\d+)?"#, options: .regularExpression),
                  let value = Double(joined[found].replacingOccurrences(of: ",", with: ".")), value < 1_000_000 else { continue }
            if line.contains("pas") || line.contains("step") { figures.steps = Int(value) }
            else if line.contains("dist") || line.contains("km") { figures.distance = value }
            else if line.contains("cal") { figures.calories = Int(value) }
            else if line.contains("min") || line.contains("exer") { figures.minutes = Int(value) }
        }
        return figures
    }
}

struct ActivityCard: View {
    @ObservedObject private var activity = DayActivity.shared

    var body: some View {
        Group {
            if activity.file == nil {
                VStack(spacing: 8) {
                    Text(tr("Tes pas et ta distance viennent de ton iPhone")).font(.system(size: 11)).foregroundColor(.white.opacity(0.6)).multilineTextAlignment(.center)
                    #if !APPSTORE
                    Button(tr("Relier")) { FlowHubController.shared.show(.notchHome) }.buttonStyle(HubButtonStyle(primary: true))
                    #endif
                }
            } else if !activity.isToday || activity.figures.isEmpty {
                Text(tr("Pas encore de chiffres aujourd’hui")).font(.system(size: 11.5, weight: .medium)).foregroundColor(.white.opacity(0.5))
            } else {
                let day = activity.figures
                VStack(alignment: .leading, spacing: 10) {
                    if let steps = day.steps { big(steps.formatted(), "pas", "figure.walk") }
                    HStack(spacing: 14) {
                        if let distance = day.distance { small(distance.formatted(.number.precision(.fractionLength(0...1))), "km") }
                        if let calories = day.calories { small("\(calories)", "kcal") }
                        if let minutes = day.minutes { small("\(minutes)", "min") }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { activity.refresh() }
    }

    private func big(_ value: String, _ unit: String, _ symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundColor(Color(hex: "#A3F83E"))
            Text(value).font(.system(size: 30, weight: .semibold, design: .rounded).monospacedDigit())
            Text(unit).font(.system(size: 13, weight: .medium)).foregroundColor(.white.opacity(0.55))
        }
        .lineLimit(1).minimumScaleFactor(0.6)
    }

    private func small(_ value: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value).font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
            Text(unit).font(.system(size: 10.5)).foregroundColor(.white.opacity(0.55))
        }
        .lineLimit(1)
    }
}
