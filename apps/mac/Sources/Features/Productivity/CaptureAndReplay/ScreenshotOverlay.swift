import AppKit
import SwiftUI
import Vision

// MARK: - Annotation Models

enum AnnotationTool: String, CaseIterable, Identifiable {
    case pen = "Stylo"
    case arrow = "Flèche"
    case rect = "Rectangle"
    case highlighter = "Surligneur"
    case text = "Texte"
    case blur = "Flou"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .pen:         return "pencil.tip"
        case .arrow:       return "arrow.up.right"
        case .rect:        return "rectangle"
        case .highlighter: return "highlighter"
        case .text:        return "textformat"
        case .blur:        return "aqi.medium"
        }
    }
}

private enum OverlayInteractionMode: Equatable {
    case crop
    case annotate(AnnotationTool)
}

private enum CropHandle: CaseIterable, Hashable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    func point(in rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft:     return CGPoint(x: rect.minX, y: rect.minY)
        case .top:         return CGPoint(x: rect.midX, y: rect.minY)
        case .topRight:    return CGPoint(x: rect.maxX, y: rect.minY)
        case .right:       return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.maxY)
        case .bottom:      return CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomLeft:  return CGPoint(x: rect.minX, y: rect.maxY)
        case .left:        return CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    func resized(from base: CGRect, translation: CGSize, in bounds: CGSize, minSize: CGFloat = 24) -> CGRect {
        var left = base.minX
        var right = base.maxX
        var top = base.minY
        var bottom = base.maxY

        switch self {
        case .topLeft:
            left = min(max(0, base.minX + translation.width), right - minSize)
            top = min(max(0, base.minY + translation.height), bottom - minSize)
        case .top:
            top = min(max(0, base.minY + translation.height), bottom - minSize)
        case .topRight:
            right = max(min(bounds.width, base.maxX + translation.width), left + minSize)
            top = min(max(0, base.minY + translation.height), bottom - minSize)
        case .right:
            right = max(min(bounds.width, base.maxX + translation.width), left + minSize)
        case .bottomRight:
            right = max(min(bounds.width, base.maxX + translation.width), left + minSize)
            bottom = max(min(bounds.height, base.maxY + translation.height), top + minSize)
        case .bottom:
            bottom = max(min(bounds.height, base.maxY + translation.height), top + minSize)
        case .bottomLeft:
            left = min(max(0, base.minX + translation.width), right - minSize)
            bottom = max(min(bounds.height, base.maxY + translation.height), top + minSize)
        case .left:
            left = min(max(0, base.minX + translation.width), right - minSize)
        }

        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}

struct AnnotationStroke: Identifiable {
    let id = UUID()
    let tool: AnnotationTool
    let color: NSColor
    var points: [CGPoint]
    var text: String = ""
}

// MARK: - Capture Scope & Countdown Settings

enum ScreenCaptureScope: String, CaseIterable, Identifiable {
    case zone = "Zone"
    case currentScreen = "Écran entier"
    case allScreens = "Tous les écrans"

    var id: String { rawValue }
    var shortLabel: String {
        switch self {
        case .zone:          return "Zone"
        case .currentScreen: return tr("Écran")
        case .allScreens:    return tr("Tous")
        }
    }
    var icon: String {
        switch self {
        case .zone:          return "crop"
        case .currentScreen: return "macwindow"
        case .allScreens:    return "rectangle.on.rectangle"
        }
    }
}

// MARK: - ScreenshotOverlayManager

@MainActor
final class ScreenshotOverlayManager: ObservableObject {
    static let shared = ScreenshotOverlayManager()
    static let supportedCountdowns: [Int] = [0, 3, 5, 10]

    private static let countdownKey = "mark.capture.countdownSeconds"
    private static let scopeKey = "mark.capture.defaultScope"

    @Published var countdownSeconds: Int = {
        if UserDefaults.standard.object(forKey: countdownKey) == nil { return 3 }
        let saved = UserDefaults.standard.integer(forKey: countdownKey)
        return supportedCountdowns.contains(saved) ? saved : 3
    }() {
        didSet {
            UserDefaults.standard.set(countdownSeconds, forKey: Self.countdownKey)
        }
    }

    @Published var defaultScope: ScreenCaptureScope = {
        let raw = UserDefaults.standard.string(forKey: scopeKey) ?? ""
        return ScreenCaptureScope(rawValue: raw) ?? .zone
    }() {
        didSet {
            UserDefaults.standard.set(defaultScope.rawValue, forKey: Self.scopeKey)
        }
    }

    @Published private(set) var isPreparingOrCapturing: Bool = false
    @Published var activeScope: ScreenCaptureScope = .zone
    @Published private(set) var countdownRemaining: Int = 0
    @Published private(set) var totalCountdown: Int = 3

    private var overlayWindows: [NSWindow] = []
    private var capturedScreenPairs: [(screen: NSScreen, image: NSImage)] = []
    private var countdownWindow: NSPanel? = nil
    private var captureTask: Task<Void, Never>? = nil
    private var skipCountdownRequested: Bool = false

    private init() {}

    func startCapture(scope: ScreenCaptureScope? = nil, bypassCountdown: Bool = false) {
        #if !APPSTORE
        guard CGPreflightScreenCaptureAccess() else {
            appendAppLog("nb.log", "[Capture] no Screen Recording permission: asking")
            _ = CGRequestScreenCaptureAccess()
            AppState.shared.noteMessage = String(localized: "capture.permission")
            NotificationCenter.default.post(name: .hookExpand, object: IslandView.note)
            return
        }
        #endif

        captureTask?.cancel()
        captureTask = nil
        dismissCountdownWindow()
        closeOverlayWindowsOnly()

        let chosenScope = scope ?? defaultScope
        activeScope = chosenScope
        let delay = bypassCountdown ? 0 : countdownSeconds
        skipCountdownRequested = false
        isPreparingOrCapturing = true

        let wasNotchOpen = AppState.shared.mode == .expanded
        NotificationCenter.default.post(name: .islandCollapse, object: true)

        #if !APPSTORE
        let wasHubOpen = FlowHubController.shared.isWindowVisible
        if wasHubOpen {
            FlowHubController.shared.hideForCapture()
        }
        #else
        let wasHubOpen = false
        #endif

        captureTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let settleMs = wasNotchOpen ? 440 : (wasHubOpen ? 160 : 60)
            try? await Task.sleep(for: .milliseconds(settleMs))
            guard !Task.isCancelled else { return }

            if delay > 0 {
                self.totalCountdown = delay
                self.countdownRemaining = delay
                self.presentCountdownWindow()

                for sec in stride(from: delay, through: 1, by: -1) {
                    guard !Task.isCancelled else {
                        self.dismissCountdownWindow()
                        return
                    }
                    self.countdownRemaining = sec
                    SoundEngine.shared.play("tick")
                    for _ in 0..<10 {
                        if self.skipCountdownRequested || Task.isCancelled { break }
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    if self.skipCountdownRequested || Task.isCancelled { break }
                }
                guard !Task.isCancelled else {
                    self.dismissCountdownWindow()
                    return
                }
                self.dismissCountdownWindow()
                // Let WindowServer remove the countdown HUD cleanly before screenshotting.
                try? await Task.sleep(for: .milliseconds(140))
                guard !Task.isCancelled else { return }
            }

            await self.executeCapture(for: self.activeScope)
        }
    }

    func triggerNowFromCountdown() {
        skipCountdownRequested = true
    }

    func cancelCountdown() {
        captureTask?.cancel()
        captureTask = nil
        dismissCountdownWindow()
        closeAll(restoreHub: true)
    }

    func closeAll(restoreHub: Bool = true) {
        captureTask?.cancel()
        captureTask = nil
        dismissCountdownWindow()
        closeOverlayWindowsOnly()
        capturedScreenPairs.removeAll()
        isPreparingOrCapturing = false
        #if !APPSTORE
        if restoreHub {
            FlowHubController.shared.restoreAfterCaptureIfNeeded()
        } else {
            FlowHubController.shared.clearHiddenCaptureState()
        }
        #endif
    }

    private func closeOverlayWindowsOnly() {
        for w in overlayWindows {
            w.orderOut(nil)
            w.close()
        }
        overlayWindows.removeAll()
    }

    private func presentCountdownWindow() {
        dismissCountdownWindow()
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        let panelSize = NSSize(width: 370, height: 82)
        let rect: NSRect
        if let vf = screen?.visibleFrame {
            rect = NSRect(x: vf.midX - panelSize.width / 2, y: vf.maxY - panelSize.height - 14, width: panelSize.width, height: panelSize.height)
        } else {
            rect = NSRect(x: 400, y: 600, width: panelSize.width, height: panelSize.height)
        }

        let panel = NSPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let hosting = NSHostingView(rootView: ScreenCountdownView(manager: self))
        hosting.frame = NSRect(origin: .zero, size: panelSize)
        panel.contentView = hosting
        panel.orderFrontRegardless()
        countdownWindow = panel
    }

    private func dismissCountdownWindow() {
        countdownWindow?.orderOut(nil)
        countdownWindow?.close()
        countdownWindow = nil
    }

    private func executeCapture(for scope: ScreenCaptureScope) async {
        let screens = NSScreen.screens
        guard let primary = screens.first else {
            closeAll(restoreHub: true)
            return
        }

        switch scope {
        case .zone:
            var pairs: [(screen: NSScreen, image: NSImage)] = []
            for (idx, screen) in screens.enumerated() {
                if let img = await captureScreenImage(screen: screen, primary: primary, tag: idx) {
                    pairs.append((screen, img))
                }
            }
            guard !pairs.isEmpty else {
                closeAll(restoreHub: true)
                return
            }
            capturedScreenPairs = pairs
            for (screen, nsImg) in pairs {
                let win = ScreenshotOverlayWindow(
                    screen: screen,
                    image: nsImg,
                    screenCount: pairs.count,
                    onClose: { [weak self] restore in self?.closeAll(restoreHub: restore) },
                    onCaptureAllScreens: { [weak self] in self?.captureAllScreensFromOverlay() }
                )
                overlayWindows.append(win)
                win.makeKeyAndOrderFront(nil)
            }
            NSApp.activate(ignoringOtherApps: true)

        case .currentScreen:
            let mouse = NSEvent.mouseLocation
            let target = screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? primary
            if let img = await captureScreenImage(screen: target, primary: primary, tag: 0) {
                finalizeFullCapture(img, on: target, prefix: "Nook-Ecran", hudTitle: tr("Écran entier capturé"), subtitle: "\(Int(target.frame.width)) × \(Int(target.frame.height))")
            }
            closeAll(restoreHub: true)

        case .allScreens:
            var pairs: [(screen: NSScreen, image: NSImage)] = []
            for (idx, screen) in screens.enumerated() {
                if let img = await captureScreenImage(screen: screen, primary: primary, tag: idx) {
                    pairs.append((screen, img))
                }
            }
            if let stitched = Self.stitchScreens(pairs) {
                let count = pairs.count
                let label = count > 1 ? tr("Tous les écrans capturés (%1$@)", count) : tr("Écran entier capturé")
                finalizeFullCapture(stitched, on: primary, prefix: count > 1 ? "Nook-Ecrans" : "Nook-Ecran", hudTitle: label, subtitle: "\(Int(stitched.size.width)) × \(Int(stitched.size.height))")
            }
            closeAll(restoreHub: true)
        }
    }

    private func captureAllScreensFromOverlay() {
        let pairs = capturedScreenPairs
        closeOverlayWindowsOnly()
        if let stitched = Self.stitchScreens(pairs), let primary = pairs.first?.screen ?? NSScreen.screens.first {
            let count = pairs.count
            let label = count > 1 ? tr("Tous les écrans capturés (%1$@)", count) : tr("Écran entier capturé")
            finalizeFullCapture(stitched, on: primary, prefix: count > 1 ? "Mark-Ecrans" : "Mark-Ecran", hudTitle: label, subtitle: "\(Int(stitched.size.width)) × \(Int(stitched.size.height))")
        }
        closeAll(restoreHub: true)
    }

    private func captureScreenImage(screen: NSScreen, primary: NSScreen, tag: Int) async -> NSImage? {
        let f = screen.frame
        let rect = [f.minX, primary.frame.maxY - f.maxY, f.width, f.height]
            .map { String(Int($0.rounded())) }
            .joined(separator: ",")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mark_cap_\(tag)_\(Int(Date().timeIntervalSince1970 * 1000)).png")
        try? FileManager.default.removeItem(at: tmp)
        let ok = await Task.detached(priority: .userInitiated) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-R", rect, "-t", "png", tmp.path]
            try? p.run()
            p.waitUntilExit()
            return p.terminationStatus == 0
        }.value
        guard ok, let nsImg = NSImage(contentsOf: tmp) else {
            try? FileManager.default.removeItem(at: tmp)
            return nil
        }
        try? FileManager.default.removeItem(at: tmp)
        return nsImg
    }

    private func finalizeFullCapture(_ img: NSImage, on screen: NSScreen, prefix: String, hudTitle: String, subtitle: String) {
        #if !APPSTORE
        guard let png = CapturePaste.pngData(img) else { return }
        let file = CaptureHistory.file(prefix)
        do {
            try png.write(to: file, options: .atomic)
            QuickScreenshot.shared.presentSavedFile(file, png: png, image: img, corner: screen.visibleFrame)
            SoundEngine.shared.play("pop")
            AudioManager.shared.showHUD(
                icon: "camera.viewfinder",
                title: hudTitle,
                subtitle: MarkFolderPicker.friendlyPath(for: file),
                level: 1,
                isMuted: false
            )
        } catch {
            appendAppLog("nb.log", "[Capture] finalizeFullCapture failed: \(error)")
        }
        #else
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([img])
        AudioManager.shared.showHUD(
            icon: "camera.viewfinder",
            title: hudTitle,
            subtitle: subtitle,
            level: 1,
            isMuted: false
        )
        #endif
    }

    private static func stitchScreens(_ pairs: [(screen: NSScreen, image: NSImage)]) -> NSImage? {
        guard !pairs.isEmpty else { return nil }
        if pairs.count == 1 { return pairs[0].image }

        let unionFrame = pairs.reduce(CGRect.null) { $0.union($1.screen.frame) }
        guard !unionFrame.isEmpty else { return pairs[0].image }
        let scale = pairs.map { $0.screen.backingScaleFactor }.max() ?? 2.0
        let pxW = max(1, Int((unionFrame.width * scale).rounded()))
        let pxH = max(1, Int((unionFrame.height * scale).rounded()))

        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return pairs[0].image
        }

        ctx.setFillColor(CGColor.black)
        ctx.fill(CGRect(x: 0, y: 0, width: pxW, height: pxH))
        ctx.scaleBy(x: scale, y: scale)

        for (screen, img) in pairs {
            guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            let drawRect = CGRect(
                x: screen.frame.minX - unionFrame.minX,
                y: screen.frame.minY - unionFrame.minY,
                width: screen.frame.width,
                height: screen.frame.height
            )
            ctx.draw(cg, in: drawRect)
        }

        guard let outCG = ctx.makeImage() else { return pairs[0].image }
        return NSImage(cgImage: outCG, size: unionFrame.size)
    }
}

private struct ScreenCountdownView: View {
    @ObservedObject var manager: ScreenshotOverlayManager

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.15), lineWidth: 2.5)
                        .frame(width: 28, height: 28)
                    Circle()
                        .trim(from: 0, to: CGFloat(manager.countdownRemaining) / CGFloat(max(1, manager.totalCountdown)))
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 28, height: 28)
                        .animation(.easeInOut(duration: 0.25), value: manager.countdownRemaining)
                    Text("\(manager.countdownRemaining)")
                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                        .foregroundColor(.white)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(tr("Capture dans %1$@s", manager.countdownRemaining))
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                    Text(tr("Préparez votre écran"))
                        .font(.system(size: 10))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                }

                Spacer(minLength: 4)

                Button {
                    manager.triggerNowFromCountdown()
                } label: {
                    Text(tr("Maintenant"))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.accentColor)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    manager.cancelCountdown()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help(tr("Annuler"))
            }

            HStack(spacing: 6) {
                ForEach(ScreenCaptureScope.allCases) { scope in
                    let selected = manager.activeScope == scope
                    Button {
                        manager.activeScope = scope
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: scope.icon)
                                .font(.system(size: 10, weight: .semibold))
                            Text(tr(scope.rawValue))
                                .font(.system(size: 10.5, weight: selected ? .bold : .medium))
                        }
                        .foregroundColor(selected ? .white : Color(hex: "#9CA3AF"))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .background(selected ? Color.white.opacity(0.16) : Color.white.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(hex: "#111318").opacity(0.96))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.16), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Fullscreen Overlay Window

private final class ScreenshotOverlayWindow: NSWindow {
    private let onClose: (Bool) -> Void

    init(screen: NSScreen, image: NSImage, screenCount: Int, onClose: @escaping (Bool) -> Void, onCaptureAllScreens: @escaping () -> Void) {
        self.onClose = onClose
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let root = ScreenshotOverlayView(
            backgroundImage: image,
            screenSize: screen.frame.size,
            screenCount: screenCount,
            onClose: onClose,
            onCaptureAllScreens: onCaptureAllScreens
        )
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: screen.frame.size)
        contentView = hosting
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onClose(true)
        } else {
            super.keyDown(with: event)
        }
    }
}

// MARK: - Lightshot-style Interactive Canvas

private struct ScreenshotOverlayView: View {
    let backgroundImage: NSImage
    let screenSize: CGSize
    let screenCount: Int
    let onClose: (Bool) -> Void
    let onCaptureAllScreens: () -> Void

    @State private var selectionRect: CGRect? = nil
    @State private var dragStart: CGPoint? = nil
    @State private var moveStartRect: CGRect? = nil
    @State private var handleStartRect: CGRect? = nil
    @State private var mode: OverlayInteractionMode = .crop
    @State private var activeColor: NSColor = .systemRed
    @State private var strokes: [AnnotationStroke] = []
    @State private var currentStroke: AnnotationStroke? = nil
    @State private var pendingText: String = "Note"
    @State private var ocrResultText: String? = nil

    private let palette: [NSColor] = [.systemRed, .systemYellow, .systemGreen, .systemBlue, .white, .black]

    var body: some View {
        ZStack(alignment: .topLeading) {
            Image(nsImage: backgroundImage)
                .resizable()
                .frame(width: screenSize.width, height: screenSize.height)

            // Dimmed backdrop with cutout
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.45)))
                if let rect = selectionRect {
                    ctx.blendMode = .destinationOut
                    ctx.fill(Path(rect), with: .color(.black))
                }
            }
            .compositingGroup()
            .allowsHitTesting(false)

            // Initial interactive bar when no selection exists yet (Zone / Écran entier / Tous les écrans)
            if selectionRect == nil {
                HStack(spacing: 8) {
                    Image(systemName: "crop")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.accentColor)
                    Text(tr("Glissez pour cadrer"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)

                    Divider().frame(height: 15)

                    Button {
                        selectionRect = CGRect(origin: .zero, size: screenSize)
                        mode = .crop
                    } label: {
                        Label(tr("Écran entier"), systemImage: "macwindow")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.14))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    if screenCount > 1 {
                        Button {
                            onCaptureAllScreens()
                        } label: {
                            Label(tr("Tous les écrans (%1$@)", screenCount), systemImage: "rectangle.on.rectangle")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color.accentColor.opacity(0.85))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        onClose(true)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.red)
                            .frame(width: 22, height: 22)
                            .background(Color.white.opacity(0.08))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(tr("Annuler (Échap)"))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color(hex: "#121418").opacity(0.95))
                .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 1))
                .clipShape(Capsule())
                .position(x: screenSize.width / 2, y: 44)
                .zIndex(5)
            }

            // Selection border + dimensions badge
            if let rect = selectionRect {
                Rectangle()
                    .stroke(Color.white.opacity(0.92), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .allowsHitTesting(false)

                // Rule-of-thirds / subtle crop grid when recadrage mode is active and resizing/moving
                if mode == .crop {
                    Rectangle()
                        .stroke(Color.accentColor.opacity(0.55), lineWidth: 1)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                        .allowsHitTesting(false)
                }

                Text("\(Int(rect.width)) × \(Int(rect.height))")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundColor(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.78))
                    .cornerRadius(5)
                    .position(x: min(max(46, rect.minX + 42), screenSize.width - 46), y: max(16, rect.minY - 14))
                    .allowsHitTesting(false)
            }

            // Drawn annotations (clipped strictly to current crop rect for WYSIWYG parity)
            if let rect = selectionRect {
                Canvas { ctx, _ in
                    for stroke in strokes + (currentStroke.map { [$0] } ?? []) {
                        Self.drawStroke(stroke, originOffset: .zero, in: &ctx)
                    }
                }
                .mask(
                    Rectangle()
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                )
                .allowsHitTesting(false)
            }

            // Main gesture layer: initial crop draw, frame drag/redraw in .crop mode, or annotations
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            let pt = clampPoint(val.location)
                            let startPt = clampPoint(val.startLocation)

                            if let rect = selectionRect {
                                switch mode {
                                case .crop:
                                    if dragStart == nil && (moveStartRect != nil || rect.contains(startPt)) {
                                        let base = moveStartRect ?? rect
                                        if moveStartRect == nil { moveStartRect = rect }
                                        let nx = min(max(0, base.minX + val.translation.width), max(0, screenSize.width - base.width))
                                        let ny = min(max(0, base.minY + val.translation.height), max(0, screenSize.height - base.height))
                                        selectionRect = CGRect(x: nx, y: ny, width: base.width, height: base.height)
                                    } else {
                                        if dragStart == nil {
                                            dragStart = startPt
                                            strokes.removeAll()
                                        }
                                        let s = dragStart ?? startPt
                                        selectionRect = normalizedRect(from: s, to: pt)
                                    }
                                case .annotate(let tool):
                                    guard rect.contains(startPt), tool != .text else { return }
                                    let clamped = clampPoint(val.location, to: rect)
                                    if currentStroke == nil {
                                        currentStroke = AnnotationStroke(tool: tool, color: activeColor, points: [clampPoint(startPt, to: rect)])
                                    }
                                    currentStroke?.points.append(clamped)
                                }
                            } else {
                                if dragStart == nil { dragStart = startPt }
                                let s = dragStart ?? startPt
                                selectionRect = normalizedRect(from: s, to: pt)
                            }
                        }
                        .onEnded { val in
                            let endPt = clampPoint(val.location)
                            let startPt = clampPoint(val.startLocation)

                            if case .annotate(let tool) = mode {
                                if tool == .text, let rect = selectionRect, rect.contains(startPt) {
                                    let label = pendingText.trimmingCharacters(in: .whitespacesAndNewlines)
                                    let pt = clampPoint(endPt, to: rect)
                                    strokes.append(AnnotationStroke(
                                        tool: .text,
                                        color: activeColor,
                                        points: [pt],
                                        text: label.isEmpty ? "Note" : label
                                    ))
                                } else if let finished = currentStroke {
                                    strokes.append(finished)
                                }
                                currentStroke = nil
                                dragStart = nil
                                moveStartRect = nil
                                return
                            }

                            dragStart = nil
                            moveStartRect = nil
                            if let rect = selectionRect, rect.width >= 20, rect.height >= 20 {
                                mode = .crop
                            } else {
                                selectionRect = nil
                            }
                        }
                )

            // 8 Interactive Crop Resize Handles (always draggable to recrop at any time)
            if let rect = selectionRect, dragStart == nil, moveStartRect == nil, rect.width >= 20, rect.height >= 20 {
                ForEach(CropHandle.allCases, id: \.self) { handle in
                    let p = handle.point(in: rect)
                    ZStack {
                        Color.clear.frame(width: 22, height: 22)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.white)
                            .frame(width: 9, height: 9)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .stroke(Color.black.opacity(0.75), lineWidth: 1.2)
                            )
                            .shadow(color: .black.opacity(0.45), radius: 2)
                    }
                    .contentShape(Rectangle())
                    .position(x: p.x, y: p.y)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { val in
                                let base = handleStartRect ?? rect
                                if handleStartRect == nil { handleStartRect = rect }
                                selectionRect = handle.resized(from: base, translation: val.translation, in: screenSize)
                            }
                            .onEnded { _ in
                                handleStartRect = nil
                            }
                    )
                }

                // Floating Toolbar + optional Text Stamp bar
                toolbarContainer(for: rect)
                    .position(toolbarPosition(for: rect))
            }

            // OCR Result Banner
            if let ocr = ocrResultText {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label(tr("Texte extrait (copié)"), systemImage: "text.viewfinder")
                            .font(.system(size: 12, weight: .bold))
                        Spacer()
                        Button(tr("Fermer")) { onClose(true) }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                    Text(ocr)
                        .font(.system(size: 11.5))
                        .lineLimit(5)
                }
                .padding(12)
                .frame(width: 380)
                .background(.ultraThickMaterial)
                .cornerRadius(12)
                .position(x: screenSize.width / 2, y: 80)
            }
        }
        .frame(width: screenSize.width, height: screenSize.height)
        .onExitCommand { onClose(true) }
    }

    private func clampPoint(_ pt: CGPoint) -> CGPoint {
        CGPoint(x: min(max(0, pt.x), screenSize.width), y: min(max(0, pt.y), screenSize.height))
    }

    private func clampPoint(_ pt: CGPoint, to rect: CGRect) -> CGPoint {
        CGPoint(x: min(max(rect.minX, pt.x), rect.maxX), y: min(max(rect.minY, pt.y), rect.maxY))
    }

    private func normalizedRect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    private func toolbarPosition(for rect: CGRect) -> CGPoint {
        let extraHeight: CGFloat = (mode == .annotate(.text)) ? 34 : 0
        let halfW: CGFloat = min(315, max(200, (screenSize.width - 24) / 2))
        let x = min(max(halfW + 12, rect.midX), max(halfW + 12, screenSize.width - halfW - 12))
        let yBelow = rect.maxY + 28 + extraHeight / 2
        let yAbove = rect.minY - 28 - extraHeight / 2
        let y: CGFloat
        if rect.maxY + 56 + extraHeight <= screenSize.height {
            y = yBelow
        } else if rect.minY - 56 - extraHeight >= 0 {
            y = yAbove
        } else {
            y = max(34 + extraHeight / 2, screenSize.height - 34 - extraHeight / 2)
        }
        return CGPoint(x: x, y: y)
    }

    @ViewBuilder
    private func toolbarContainer(for rect: CGRect) -> some View {
        VStack(spacing: 6) {
            if mode == .annotate(.text) {
                HStack(spacing: 6) {
                    Image(systemName: "textformat")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.accentColor)
                    TextField(tr("Texte à placer (cliquez dans la zone)…"), text: $pendingText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundColor(.white)
                        .frame(width: 240)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color(hex: "#121418").opacity(0.95))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.18), lineWidth: 1))
                .cornerRadius(8)
            }

            toolbarView(for: rect)
        }
    }

    private func toolbarView(for rect: CGRect) -> some View {
        HStack(spacing: 5) {
            Button {
                mode = .crop
            } label: {
                Label(tr("Recadrer"), systemImage: "crop")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(mode == .crop ? .white : .secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(mode == .crop ? Color.accentColor : Color.white.opacity(0.08))
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help(tr("Déplacer, recadrer par les bords ou retracer une zone"))

            Button {
                selectionRect = CGRect(origin: .zero, size: screenSize)
                mode = .crop
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Color.white.opacity(0.06))
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help(tr("Tout l'écran (puis recadrer)"))

            Divider().frame(height: 16)

            ForEach(AnnotationTool.allCases) { tool in
                let isSelected = (mode == .annotate(tool))
                Button(action: { mode = .annotate(tool) }) {
                    Image(systemName: tool.icon)
                        .font(.system(size: 12))
                        .foregroundColor(isSelected ? .white : .secondary)
                        .frame(width: 25, height: 24)
                        .background(isSelected ? Color.accentColor : Color.clear)
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)
                .help(tr(tool.rawValue))
            }

            Divider().frame(height: 16)

            ForEach(palette, id: \.self) { c in
                Button(action: { activeColor = c }) {
                    Circle()
                        .fill(Color(nsColor: c))
                        .frame(width: 13, height: 13)
                        .overlay(Circle().stroke(Color.white, lineWidth: activeColor == c ? 2 : 0))
                }
                .buttonStyle(.plain)
            }

            Button(action: { if !strokes.isEmpty { strokes.removeLast() } }) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 11.5))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help(tr("Annuler"))

            Divider().frame(height: 16)

            Button(action: { copySelection(rect) }) {
                Label(tr("Copier"), systemImage: "doc.on.doc")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.accentColor)
                    .foregroundColor(.white)
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)

            Button(action: { saveSelection(rect) }) {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 12))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help(tr("Enregistrer PNG dans %1$@", CaptureHistory.shared.displayFolderPath))

            Button(action: { runOCR(rect) }) {
                Label("OCR", systemImage: "text.viewfinder")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.14))
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)

            Button(action: { onClose(true) }) {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(.red)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(hex: "#121418").opacity(0.95))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.15), lineWidth: 1))
        .cornerRadius(10)
        .shadow(radius: 10)
    }

    private static func drawStroke(_ stroke: AnnotationStroke, originOffset: CGPoint, in ctx: inout GraphicsContext) {
        guard let rawFirst = stroke.points.first, let rawLast = stroke.points.last else { return }
        let pts = stroke.points.map { CGPoint(x: $0.x - originOffset.x, y: $0.y - originOffset.y) }
        let first = CGPoint(x: rawFirst.x - originOffset.x, y: rawFirst.y - originOffset.y)
        let last = CGPoint(x: rawLast.x - originOffset.x, y: rawLast.y - originOffset.y)
        let c = Color(nsColor: stroke.color)
        switch stroke.tool {
        case .pen:
            var path = Path()
            path.move(to: first)
            for pt in pts.dropFirst() { path.addLine(to: pt) }
            ctx.stroke(path, with: .color(c), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        case .highlighter:
            var path = Path()
            path.move(to: first)
            for pt in pts.dropFirst() { path.addLine(to: pt) }
            ctx.stroke(path, with: .color(c.opacity(0.38)), style: StrokeStyle(lineWidth: 14, lineCap: .round, lineJoin: .round))
        case .rect:
            let r = CGRect(x: min(first.x, last.x), y: min(first.y, last.y), width: abs(last.x - first.x), height: abs(last.y - first.y))
            ctx.stroke(Path(r), with: .color(c), lineWidth: 2.5)
        case .blur:
            let r = CGRect(x: min(first.x, last.x), y: min(first.y, last.y), width: abs(last.x - first.x), height: abs(last.y - first.y))
            ctx.fill(Path(r), with: .color(.black.opacity(0.75)))
        case .arrow:
            var path = Path()
            path.move(to: first)
            path.addLine(to: last)
            let angle = atan2(last.y - first.y, last.x - first.x)
            let headLen: CGFloat = 12
            path.move(to: last)
            path.addLine(to: CGPoint(x: last.x - headLen * cos(angle - .pi / 6), y: last.y - headLen * sin(angle - .pi / 6)))
            path.move(to: last)
            path.addLine(to: CGPoint(x: last.x - headLen * cos(angle + .pi / 6), y: last.y - headLen * sin(angle + .pi / 6)))
            ctx.stroke(path, with: .color(c), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        case .text:
            ctx.draw(Text(stroke.text.isEmpty ? "Note" : stroke.text).font(.system(size: 14, weight: .bold)).foregroundColor(c), at: last)
        }
    }

    private func renderCroppedImage(_ rect: CGRect) -> NSImage {
        guard let cg = backgroundImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return NSImage(size: rect.size)
        }
        let scaleX = CGFloat(cg.width) / max(1, screenSize.width)
        let scaleY = CGFloat(cg.height) / max(1, screenSize.height)
        let pixelRect = CGRect(
            x: rect.minX * scaleX,
            y: rect.minY * scaleY,
            width: rect.width * scaleX,
            height: rect.height * scaleY
        ).integral.intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))

        guard !pixelRect.isEmpty, let croppedCG = cg.cropping(to: pixelRect) else {
            return NSImage(size: rect.size)
        }
        let scale = max(1, (scaleX + scaleY) / 2)
        let capturedStrokes = strokes
        let view = Canvas { ctx, size in
            ctx.draw(Image(decorative: croppedCG, scale: scale), in: CGRect(origin: .zero, size: size))
            for stroke in capturedStrokes {
                Self.drawStroke(stroke, originOffset: rect.origin, in: &ctx)
            }
        }
        .frame(width: rect.width, height: rect.height)

        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        if let renderedCG = renderer.cgImage {
            return NSImage(cgImage: renderedCG, size: rect.size)
        }
        return NSImage(cgImage: croppedCG, size: rect.size)
    }

    private func copySelection(_ rect: CGRect) {
        let img = renderCroppedImage(rect)
        #if !APPSTORE
        if let png = CapturePaste.pngData(img) {
            CapturePaste.put(png: png, image: img, transient: false)
        } else {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.writeObjects([img])
        }
        #else
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([img])
        #endif
        AudioManager.shared.showHUD(
            icon: "doc.on.doc",
            title: tr("Capture copiée"),
            subtitle: "\(Int(rect.width)) × \(Int(rect.height)) px",
            level: 1,
            isMuted: false
        )
        onClose(false)
    }

    private func saveSelection(_ rect: CGRect) {
        let img = renderCroppedImage(rect)
        #if !APPSTORE
        guard let png = CapturePaste.pngData(img) else { return }
        let outURL = CaptureHistory.file("Nook-Capture")
        do {
            try png.write(to: outURL, options: .atomic)
            CaptureHistory.shared.added(keeping: [outURL])
            AudioManager.shared.showHUD(
                icon: "photo.fill",
                title: tr("Capture enregistrée"),
                subtitle: MarkFolderPicker.friendlyPath(for: outURL),
                level: 1,
                isMuted: false
            )
        } catch {
            appendAppLog("nb.log", "[Capture] saveSelection failed: \(error)")
        }
        #else
        guard let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        let folder = MarkFolderPicker.resolvedDirectory(customPath: "", defaultURL: FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0])
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let url = folder.appendingPathComponent("Nook-Capture-\(formatter.string(from: Date())).png")
        try? png.write(to: url)
        #endif
        onClose(true)
    }

    private func runOCR(_ rect: CGRect) {
        let img = renderCroppedImage(rect)
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let req = VNRecognizeTextRequest { request, _ in
            let obs = request.results as? [VNRecognizedTextObservation] ?? []
            let text = obs.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            DispatchQueue.main.async {
                if !text.isEmpty {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    self.ocrResultText = text
                } else {
                    self.ocrResultText = tr("Aucun texte détecté dans cette zone.")
                }
            }
        }
        req.recognitionLevel = .accurate
        req.recognitionLanguages = ["fr-FR", "en-US"]
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        DispatchQueue.global(qos: .userInitiated).async {
            try? handler.perform([req])
        }
    }
}
