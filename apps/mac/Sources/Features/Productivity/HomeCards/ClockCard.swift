import AppKit
import SwiftUI

// MARK: - Clock
// A timer, a stopwatch and alarms that ring in the notch. Apple keeps the Clock app closed to other
// apps (neither its timers nor its alarms can be read); a Shortcut can still start a timer there.

@MainActor
final class NotchClock: ObservableObject {
    static let shared = NotchClock()

    struct Alarm: Codable, Identifiable, Equatable {
        var id = UUID()
        var hour: Int, minute: Int
        var isOn = true
        /// Otherwise it rings once, then turns itself off.
        var everyDay = false

        func next(after date: Date) -> Date? {
            Calendar.current.nextDate(after: date, matching: DateComponents(hour: hour, minute: minute, second: 0), matchingPolicy: .nextTime)
        }
        var label: String { String(format: "%02d:%02d", hour, minute) }
    }

    private struct Saved: Codable {
        var timerLength: TimeInterval = 300
        /// The end of a running timer, or what is left of one that is paused.
        var timerEnd: Date?
        var timerLeft: TimeInterval?
        var watchStart: Date?
        var watchBefore: TimeInterval = 0
        var laps: [TimeInterval] = []
        var alarms: [Alarm] = []
        var shortcut: Bool = false
    }

    @Published private var saved = Saved() { didSet { if saved.alarms != oldValue.alarms || saved.timerEnd != oldValue.timerEnd { plan() }; store() } }
    /// What rings now ("Minuteur terminé"…).
    @Published private(set) var ringing: String?

    private var next: Timer?
    private var sound: NSSound?
    private var silence: Task<Void, Never>?
    private static let key = "nook.clock.v1"
    /// The name of the Shortcut that starts the timer of the Clock app.
    static let shortcutName = "Nook minuteur"

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key), let old = try? JSONDecoder().decode(Saved.self, from: data) { saved = old }
        // Finished while Nook was closed.
        if let end = saved.timerEnd, end < .now { saved.timerEnd = nil }
        plan()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { NotchClock.shared.plan() }
        }
    }

    private func store() { UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: Self.key) }

    // MARK: Timer

    var timerLength: TimeInterval { get { saved.timerLength } set { saved.timerLength = min(86_340, max(60, newValue)) } }
    var timerEnd: Date? { saved.timerEnd }
    var isTimerPaused: Bool { saved.timerLeft != nil }
    var timerIsSet: Bool { saved.timerEnd != nil || saved.timerLeft != nil }
    var usesShortcut: Bool { get { saved.shortcut } set { saved.shortcut = newValue } }

    func timerLeft(at date: Date) -> TimeInterval {
        saved.timerLeft ?? saved.timerEnd.map { max(0, $0.timeIntervalSince(date)) } ?? saved.timerLength
    }

    func startTimer() {
        if usesShortcut, !isTimerPaused { MacShortcuts.run(Self.shortcutName, input: "\(Int(saved.timerLength / 60))") }
        saved.timerEnd = Date().addingTimeInterval(timerLeft(at: .now))
        saved.timerLeft = nil
    }
    func pauseTimer() {
        saved.timerLeft = timerLeft(at: .now)
        saved.timerEnd = nil
    }
    func cancelTimer() { (saved.timerEnd, saved.timerLeft) = (nil, nil) }

    // MARK: Stopwatch

    var isWatchRunning: Bool { saved.watchStart != nil }
    var laps: [TimeInterval] { saved.laps }
    func watch(at date: Date) -> TimeInterval { saved.watchBefore + (saved.watchStart.map { max(0, date.timeIntervalSince($0)) } ?? 0) }

    func toggleWatch() {
        if saved.watchStart == nil { saved.watchStart = .now } else {
            saved.watchBefore = watch(at: .now)
            saved.watchStart = nil
        }
    }
    func lap() { saved.laps.insert(watch(at: .now) - saved.laps.reduce(0, +), at: 0) }
    func resetWatch() { (saved.watchStart, saved.watchBefore, saved.laps) = (nil, 0, []) }

    // MARK: Alarms

    var alarms: [Alarm] { get { saved.alarms } set { saved.alarms = newValue.sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) } } }

    // MARK: Ringing

    /// One timer, for whatever comes first.
    private func plan() {
        next?.invalidate()
        let now = Date()
        var first: (at: Date, ring: @MainActor () -> Void)?
        if let end = saved.timerEnd {
            first = (end, { [weak self] in self?.cancelTimer(); self?.ring(tr("Minuteur terminé")) })
        }
        for alarm in saved.alarms where alarm.isOn {
            guard let at = alarm.next(after: now), at < (first?.at ?? .distantFuture) else { continue }
            first = (at, { [weak self] in
                guard let self else { return }
                if !alarm.everyDay, let index = saved.alarms.firstIndex(where: { $0.id == alarm.id }) { saved.alarms[index].isOn = false }
                ring(tr("Alarme de %1$@", alarm.label))
            })
        }
        guard let first else { next = nil; return }
        let timer = Timer(fire: max(first.at, now), interval: 0, repeats: false) { _ in
            MainActor.assumeIsolated {
                // Asleep at that time: an old alarm no longer rings.
                if Date().timeIntervalSince(first.at) < 600 { first.ring() } else if NotchClock.shared.saved.timerEnd == first.at { NotchClock.shared.cancelTimer() }
                NotchClock.shared.plan()
            }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        next = timer
    }

    private func ring(_ text: String) {
        ringing = text
        let sound = NSSound(contentsOfFile: "/System/Library/Sounds/Glass.aiff", byReference: true)
        sound?.loops = true
        sound?.play()
        self.sound?.stop()
        self.sound = sound
        NotificationCenter.default.post(name: .hookExpand, object: IslandView.overview)
        silence?.cancel()
        silence = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            if !Task.isCancelled { self?.stopRinging() }
        }
    }

    func stopRinging() {
        silence?.cancel()
        sound?.stop()
        (sound, ringing) = (nil, nil)
    }

    static func show(_ time: TimeInterval, hundredths: Bool = false) -> String {
        let total = Int(hundredths ? time : time.rounded(.up)), (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        let base = h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
        return hundredths ? base + String(format: ",%02d", Int(time * 100) % 100) : base
    }
}

struct ClockCard: View {
    private enum Page: String, CaseIterable {
        case timer = "Minuteur", watch = "Chrono", alarm = "Alarmes"
    }
    @ObservedObject private var clock = NotchClock.shared
    @AppStorage("nook.clock.page") private var page = Page.timer
    @State private var newAlarm = Date()

    var body: some View {
        if let ringing = clock.ringing {
            VStack(spacing: 12) {
                Label(ringing, systemImage: "bell.fill").font(.system(size: 14, weight: .semibold))
                RoundKey(text: tr("Arrêter"), tint: orange, wide: true) { clock.stopRinging() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 4) {
                HStack(spacing: 10) {
                    ForEach(Page.allCases, id: \.self) { item in
                        Button { page = item } label: {
                            Text(tr(item.rawValue)).font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(page == item ? orange : .white.opacity(0.5))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                    Button { openClock() } label: { Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .bold)).foregroundColor(.white.opacity(0.5)) }
                        .buttonStyle(.plain)
                        .help(tr("Ouvrir l’app Horloge"))
                }
                .frame(height: 16)
                switch page {
                case .timer: timer
                case .watch: watch
                case .alarm: alarms
                }
            }
            .padding(.vertical, 2)
        }
    }

    private let orange = Color(hex: "#FF9F0A")
    private let green = Color(hex: "#30D158")

    private func openClock() {
        let tab = page == .timer ? "timer" : page == .watch ? "stopwatch" : "alarm"
        let app = URL(fileURLWithPath: "/System/Applications/Clock.app")
        if let url = URL(string: "clock-\(tab):"), NSWorkspace.shared.urlForApplication(toOpen: url) != nil {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.openApplication(at: app, configuration: .init())
        }
    }

    private func number(_ text: String) -> some View {
        Text(text).font(.system(size: 34, weight: .thin).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.4).frame(maxWidth: .infinity)
    }

    private var timer: some View {
        HStack(spacing: 8) {
            if clock.timerIsSet {
                RoundKey(text: tr("Annuler"), tint: .white) { clock.cancelTimer() }
                TimelineView(.periodic(from: .now, by: 1)) { number(NotchClock.show(clock.timerLeft(at: $0.date))) }
                if clock.isTimerPaused { RoundKey(text: tr("Reprendre"), tint: green) { clock.startTimer() } }
                else { RoundKey(text: "Pause", tint: orange) { clock.pauseTimer() } }
            } else {
                VStack(spacing: 4) {
                    HStack(spacing: 4) {
                        step("minus") { clock.timerLength -= clock.timerLength > 600 ? 300 : 60 }
                        number(NotchClock.show(clock.timerLength))
                        step("plus") { clock.timerLength += clock.timerLength >= 600 ? 300 : 60 }
                    }
                    HStack(spacing: 5) {
                        ForEach([1, 5, 10, 25], id: \.self) { minutes in
                            Button("\(minutes) min") { clock.timerLength = Double(minutes) * 60 }
                                .buttonStyle(.plain)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundColor(clock.timerLength == Double(minutes) * 60 ? .white : .white.opacity(0.5))
                                .fixedSize()
                        }
                    }
                }
                RoundKey(text: tr("Démarrer"), tint: green) { clock.startTimer() }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func step(_ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).frame(width: 22, height: 22)
                .background(Circle().fill(Color(hex: "#1C1C1F"))).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
    }

    private var watch: some View {
        HStack(spacing: 8) {
            if clock.isWatchRunning { RoundKey(text: tr("Tour"), tint: .white) { clock.lap() } }
            else { RoundKey(text: tr("Effacer"), tint: .white) { clock.resetWatch() }.disabled(clock.watch(at: .now) == 0).opacity(clock.watch(at: .now) == 0 ? 0.4 : 1) }
            VStack(spacing: 1) {
                TimelineView(.animation(minimumInterval: 0.05, paused: !clock.isWatchRunning)) {
                    number(NotchClock.show(clock.watch(at: $0.date), hundredths: true))
                }
                if let lap = clock.laps.first {
                    Text(tr("Tour %1$@ : %2$@", clock.laps.count, NotchClock.show(lap, hundredths: true)))
                        .font(.system(size: 10).monospacedDigit()).foregroundColor(.white.opacity(0.5)).lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            if clock.isWatchRunning { RoundKey(text: tr("Arrêter"), tint: Color(hex: "#FF453A")) { clock.toggleWatch() } }
            else { RoundKey(text: tr("Démarrer"), tint: green) { clock.toggleWatch() } }
        }
        .frame(maxHeight: .infinity)
    }

    private var alarms: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                DatePicker("", selection: $newAlarm, displayedComponents: .hourAndMinute).datePickerStyle(.stepperField).labelsHidden().controlSize(.small)
                Button(tr("Ajouter")) {
                    let time = Calendar.current.dateComponents([.hour, .minute], from: newAlarm)
                    clock.alarms.append(.init(hour: time.hour ?? 0, minute: time.minute ?? 0))
                }
                .buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundColor(orange)
                Spacer(minLength: 0)
            }
            .frame(height: 22)
            if clock.alarms.isEmpty {
                Text(tr("Aucune alarme")).font(.system(size: 11)).foregroundColor(.white.opacity(0.45)).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 2) { ForEach(clock.alarms) { row($0) } }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func row(_ alarm: NotchClock.Alarm) -> some View {
        func change(_ edit: (inout NotchClock.Alarm) -> Void) {
            guard let index = clock.alarms.firstIndex(where: { $0.id == alarm.id }) else { return }
            var copy = clock.alarms
            edit(&copy[index])
            clock.alarms = copy
        }
        return HStack(spacing: 8) {
            Text(alarm.label).font(.system(size: 16, weight: .light).monospacedDigit()).foregroundColor(.white.opacity(alarm.isOn ? 1 : 0.45))
            Button(alarm.everyDay ? tr("Chaque jour") : tr("Une fois")) { change { $0.everyDay.toggle() } }
                .buttonStyle(.plain).font(.system(size: 10)).foregroundColor(.white.opacity(0.55)).lineLimit(1)
            Spacer(minLength: 0)
            Toggle("", isOn: Binding(get: { alarm.isOn }, set: { on in change { $0.isOn = on } })).toggleStyle(.switch).labelsHidden().controlSize(.mini).tint(green)
            Button { clock.alarms.removeAll { $0.id == alarm.id } } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundColor(.white.opacity(0.5)) }
                .buttonStyle(.plain).help(tr("Supprimer"))
        }
        .frame(height: 22)
    }
}

/// The round keys of Apple's Clock: the colour for the text, the same one darkened behind it.
private struct RoundKey: View {
    let text: String
    let tint: Color
    var wide = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text).font(.system(size: wide ? 12 : 9, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundColor(tint)
                .padding(.horizontal, 3)
                .frame(width: wide ? 110 : 50, height: wide ? 34 : 50)
                .background(Capsule().fill(tint.opacity(0.2)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
