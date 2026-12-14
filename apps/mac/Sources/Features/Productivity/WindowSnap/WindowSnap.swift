#if !APPSTORE
import AppKit
import ApplicationServices
import SwiftUI

// MARK: - WindowSnap
// Drag a window to the notch: the notch grows and shows the ways to arrange it. Let go on one of
// the places and the window goes there. Set in the Hub ("Organiser l'encoche").

/// One way to share the screen. Each zone is a part of it (0…1, y down).
enum SnapLayout: String, CaseIterable, Identifiable {
    case full, halves, stacked, quarters, thirds, twoThirds, oneThird, centered

    var id: String { rawValue }
    var title: String {
        switch self {
        case .full:      return tr("Plein écran")
        case .halves:    return tr("Gauche et droite")
        case .stacked:   return tr("Haut et bas")
        case .quarters:  return tr("Quatre coins")
        case .thirds:    return tr("Trois colonnes")
        case .twoThirds: return tr("Deux tiers et un tiers")
        case .oneThird:  return tr("Un tiers et deux tiers")
        case .centered:  return tr("Au centre")
        }
    }
    var zones: [CGRect] {
        func columns(_ widths: [CGFloat]) -> [CGRect] {
            var x: CGFloat = 0
            return widths.map { width in defer { x += width }; return CGRect(x: x, y: 0, width: width, height: 1) }
        }
        switch self {
        case .full:      return [CGRect(x: 0, y: 0, width: 1, height: 1)]
        case .halves:    return columns([0.5, 0.5])
        case .stacked:   return [CGRect(x: 0, y: 0, width: 1, height: 0.5), CGRect(x: 0, y: 0.5, width: 1, height: 0.5)]
        case .quarters:  return [0, 0.5].flatMap { y in [0, 0.5].map { CGRect(x: $0, y: y, width: 0.5, height: 0.5) } }
        case .thirds:    return columns([1 / 3, 1 / 3, 1 / 3])
        case .twoThirds: return columns([2 / 3, 1 / 3])
        case .oneThird:  return columns([1 / 3, 2 / 3])
        case .centered:  return [CGRect(x: 0.15, y: 0.1, width: 0.7, height: 0.8)]
        }
    }
}

@MainActor
final class WindowSnap: ObservableObject {
    static let shared = WindowSnap()

    struct Target: Equatable { var layout: SnapLayout; var zone: Int }

    @Published var isOn = UserDefaults.standard.object(forKey: "nook.snap.on") as? Bool ?? true {
        didSet { UserDefaults.standard.set(isOn, forKey: "nook.snap.on"); start() }
    }
    @Published var hidden = Set((UserDefaults.standard.stringArray(forKey: "nook.snap.hidden") ?? []).compactMap(SnapLayout.init)) {
        didSet { UserDefaults.standard.set(hidden.map(\.rawValue), forKey: "nook.snap.hidden") }
    }
    /// The grown notch is on screen: the island itself does not open meanwhile.
    private(set) var isOpen = false
    /// The same for the view, one turn later: it grows out of the notch.
    @Published private(set) var isGrown = false
    @Published private(set) var target: Target?

    var layouts: [SnapLayout] { SnapLayout.allCases.filter { !hidden.contains($0) } }
    static var isAllowed: Bool { AXIsProcessTrusted() }

    private struct Dragged { var id: CGWindowID; var pid: pid_t; var start: CGRect }

    private var monitor: Any?
    private var dragged: Dragged?
    /// This press was looked at already and no window was under it.
    private var isIgnored = false
    private var panel: NSPanel?
    private var outline: NSPanel?
    private var screen: NSScreen?

    func start() {
        if isOn, monitor == nil {
            // Only while a button is held: nothing runs the rest of the time.
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { event in
                let isUp = event.type == .leftMouseUp
                MainActor.assumeIsolated { isUp ? WindowSnap.shared.released() : WindowSnap.shared.moved() }
            }
        } else if !isOn, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
            end()
        }
    }

    // MARK: Following the drag

    private func moved() {
        guard !isIgnored else { return }
        let mouse = NSEvent.mouseLocation
        if dragged == nil {
            dragged = Self.window(at: mouse)
            isIgnored = dragged == nil
        }
        guard let dragged else { return }
        if isOpen { return follow(mouse) }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
              mouse.y > screen.frame.maxY - 60 else { return }
        // Right against the notch: a window moved just below the menu bar asks for nothing.
        let notch = Self.notch(of: screen)
        guard abs(mouse.x - screen.frame.midX) < notch.width / 2 + 50, mouse.y > screen.frame.maxY - notch.height - 5 else { return }
        // Text being selected or a file being dragged moves no window.
        guard let now = Self.bounds(of: dragged.id), now.size == dragged.start.size,
              hypot(now.minX - dragged.start.minX, now.minY - dragged.start.minY) > 12 else { return }
        guard Self.isAllowed, !layouts.isEmpty, AppState.shared.mode != .expanded else { return }
        open(on: screen)
        follow(mouse)
    }

    private func released() {
        defer { (dragged, isIgnored) = (nil, false) }
        guard isOpen, let dragged, let screen else { return end() }
        if let target { Self.place(dragged.id, of: dragged.pid, in: Self.frame(target, on: screen)) }
        end()
    }

    private func follow(_ mouse: NSPoint) {
        guard let screen, let panel else { return }
        let area = panel.frame.insetBy(dx: -50, dy: -50)
        guard area.contains(mouse) else { return end(keepDrag: true) }
        let point = CGPoint(x: mouse.x - panel.frame.minX, y: panel.frame.maxY - mouse.y)
        let new = SnapGeometry(count: layouts.count, notch: Self.notch(of: screen).height).target(at: point, in: layouts)
        guard new != target else { return }
        target = new
        if new != nil { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        showOutline(new.map { Self.frame($0, on: screen) })
    }

    // MARK: The grown notch

    private static func notch(of screen: NSScreen) -> CGSize {
        let geometry = IslandWindowController.screenGeometry(for: screen)
        return CGSize(width: geometry.width, height: geometry.height)
    }

    private func open(on screen: NSScreen) {
        self.screen = screen
        let notch = Self.notch(of: screen)
        let size = SnapGeometry(count: layouts.count, notch: notch.height).size
        let panel = panel ?? Self.makePanel()
        self.panel = panel
        panel.contentView = NSHostingView(rootView: SnapPicker(snap: self, notch: notch).preferredColorScheme(.dark))
        panel.setFrame(NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        isOpen = true
        DispatchQueue.main.async { self.isGrown = self.isOpen }
    }

    private func end(keepDrag: Bool = false) {
        if !keepDrag { dragged = nil }
        showOutline(nil)
        target = nil
        guard isOpen else { return }
        (isOpen, isGrown) = (false, false)
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(260))
            if self?.isOpen == false { self?.panel?.orderOut(nil) }
        }
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 4)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }

    /// Where the window would go, drawn on the desktop.
    private func showOutline(_ frame: CGRect?) {
        guard let frame else { outline?.orderOut(nil); return }
        let panel = outline ?? {
            let new = Self.makePanel()
            new.level = .floating
            new.contentView = NSHostingView(rootView: RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.16))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.7), lineWidth: 2)))
            return new
        }()
        outline = panel
        panel.setFrame(frame.insetBy(dx: 4, dy: 4), display: true)
        panel.orderFrontRegardless()
    }

    /// The zone on the screen (AppKit, y up), without the menu bar and the Dock.
    private static func frame(_ target: Target, on screen: NSScreen) -> CGRect {
        let room = screen.visibleFrame, zone = target.layout.zones[target.zone]
        return CGRect(x: room.minX + zone.minX * room.width, y: room.maxY - zone.maxY * room.height,
                      width: zone.width * room.width, height: zone.height * room.height).integral
    }

    // MARK: Windows of the other apps

    /// The first ordinary window under the pointer. Coordinates of the window list: y down.
    private static func window(at mouse: NSPoint) -> Dragged? {
        let point = CGPoint(x: mouse.x, y: IslandWindowController.desktopTop - mouse.y)
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for info in list where info[kCGWindowLayer as String] as? Int == 0 {
            guard let box = info[kCGWindowBounds as String] as? NSDictionary, let bounds = CGRect(dictionaryRepresentation: box),
                  bounds.contains(point), (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let id = info[kCGWindowNumber as String] as? CGWindowID, let pid = info[kCGWindowOwnerPID as String] as? pid_t else { continue }
            return Dragged(id: id, pid: pid, start: bounds)
        }
        return nil
    }

    private static func bounds(of id: CGWindowID) -> CGRect? {
        let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first
        return (info?[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }
    }

    private static func place(_ id: CGWindowID, of pid: pid_t, in frame: CGRect) {
        guard let now = bounds(of: id), let window = element(of: pid, at: now) else { return }
        let origin = CGPoint(x: frame.minX, y: IslandWindowController.desktopTop - frame.maxY)
        Task {
            // Once macOS has let the window go; then again if the app was still moving it.
            for wait in [120, 350] {
                try? await Task.sleep(for: .milliseconds(wait))
                if let there = bounds(of: id), abs(there.minX - origin.x) + abs(there.minY - origin.y) + abs(there.width - frame.width) < 6 { return }
                // The size twice: a window too large for its old place is cut by macOS.
                set(window, kAXSizeAttribute, .cgSize, frame.size)
                set(window, kAXPositionAttribute, .cgPoint, origin)
                set(window, kAXSizeAttribute, .cgSize, frame.size)
            }
        }
    }

    /// The same window for the accessibility calls, recognised by where it is.
    private static func element(of pid: pid_t, at bounds: CGRect) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return nil }
        return windows.first { window in
            var position: CFTypeRef?, size: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &position) == .success,
                  AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &size) == .success,
                  let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return false }
            var point = CGPoint.zero, extent = CGSize.zero
            AXValueGetValue(position as! AXValue, .cgPoint, &point)
            AXValueGetValue(size as! AXValue, .cgSize, &extent)
            return abs(point.x - bounds.minX) < 3 && abs(point.y - bounds.minY) < 3
                && abs(extent.width - bounds.width) < 3 && abs(extent.height - bounds.height) < 3
        }
    }

    private static func set<Value>(_ window: AXUIElement, _ name: String, _ type: AXValueType, _ value: Value) {
        var value = value
        guard let boxed = AXValueCreate(type, &value) else { return }
        AXUIElementSetAttributeValue(window, name as CFString, boxed)
    }
}

// MARK: - The picture

/// Where each small screen is drawn, for the view and for the mouse.
struct SnapGeometry {
    static let tile = CGSize(width: 74, height: 48)
    static let gap: CGFloat = 12
    static let edge: CGFloat = 24
    let count: Int
    let notch: CGFloat

    var perRow: Int { count > 4 ? (count + 1) / 2 : max(1, count) }
    var rows: Int { count > 4 ? 2 : 1 }
    var size: CGSize {
        CGSize(width: max(250, CGFloat(perRow) * (Self.tile.width + Self.gap) - Self.gap + 2 * Self.edge),
               height: notch + 10 + CGFloat(rows) * (Self.tile.height + Self.gap) + 6)
    }

    func frame(of index: Int) -> CGRect {
        let row = index / perRow, column = index % perRow
        let inRow = min(perRow, count - row * perRow)
        let width = CGFloat(inRow) * (Self.tile.width + Self.gap) - Self.gap
        return CGRect(x: (size.width - width) / 2 + CGFloat(column) * (Self.tile.width + Self.gap),
                      y: notch + 10 + CGFloat(row) * (Self.tile.height + Self.gap), width: Self.tile.width, height: Self.tile.height)
    }

    /// `point`: y down from the top of the window.
    func target(at point: CGPoint, in layouts: [SnapLayout]) -> WindowSnap.Target? {
        for (index, layout) in layouts.enumerated() {
            let tile = frame(of: index)
            guard tile.insetBy(dx: -Self.gap / 2, dy: -Self.gap / 2).contains(point) else { continue }
            let x = min(0.999, max(0, (point.x - tile.minX) / tile.width)), y = min(0.999, max(0, (point.y - tile.minY) / tile.height))
            let zones = layout.zones
            return .init(layout: layout, zone: zones.firstIndex { $0.contains(CGPoint(x: x, y: y)) } ?? 0)
        }
        return nil
    }
}

struct SnapPicker: View {
    @ObservedObject var snap: WindowSnap
    let notch: CGSize

    var body: some View {
        let layouts = snap.layouts, geometry = SnapGeometry(count: layouts.count, notch: notch.height)
        let open = snap.isGrown
        ZStack(alignment: .topLeading) {
            ForEach(Array(layouts.enumerated()), id: \.element) { index, layout in
                let frame = geometry.frame(of: index)
                SnapTile(layout: layout, selected: snap.target?.layout == layout ? snap.target?.zone : nil)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
            }
        }
        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        .opacity(open ? 1 : 0)
        .background(alignment: .top) {
            NookNotchShape(topCornerRadius: open ? 12 : 6, bottomCornerRadius: open ? 24 : 12)
                .fill(.black)
                .frame(width: open ? geometry.size.width : notch.width, height: open ? geometry.size.height : notch.height)
        }
        .clipped()
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: open)
        .animation(.easeOut(duration: 0.1), value: snap.target)
        .ignoresSafeArea()
    }
}

/// A small screen with its zones; the one under the pointer is white.
struct SnapTile: View {
    let layout: SnapLayout
    var selected: Int?

    var body: some View {
        GeometryReader { space in
            ForEach(Array(layout.zones.enumerated()), id: \.offset) { index, zone in
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.white.opacity(selected == index ? 0.95 : 0.2))
                    .frame(width: zone.width * space.size.width - 3, height: zone.height * space.size.height - 3)
                    .offset(x: zone.minX * space.size.width + 1.5, y: zone.minY * space.size.height + 1.5)
            }
        }
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 1).padding(-2))
    }
}
#endif
