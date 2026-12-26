import AppKit

// MARK: - Moving the notch
// Unlocked, it is dragged by its closed form, or open by its top strip (or anywhere with ⌥).

extension IslandWindowController {
    /// The mouse goes down on the island: maybe the start of a move.
    func prepareMove(_ event: NSEvent) -> Bool {
        guard !NotchPosition.shared.locked else { return false }
        let island = islandPanel.currentIslandFrame(nw: notchW, nh: notchH)
        guard travel == nil else { return false }
        if state.mode == .expanded && !event.modifierFlags.contains(.option) {
            guard event.window === islandPanel else { return false }
            let at = event.locationInWindow
            // Where its buttons are: the top strip, or the two columns on a side edge.
            let onStrip = IslandPlacement.hasRails(state.view, isSplit: state.isSplitMode)
                ? min(at.x - island.minX, island.maxX - at.x) < IslandPlacement.rail + 6
                : island.maxY - at.y < 44 + IslandPlacement.edgeInsets(openWidth: island.width).top
            guard onStrip else { return false }
        }
        moveStart = NSEvent.mouseLocation
        return true
    }

    /// True once the notch is moving.
    func continueMove() -> Bool {
        guard let start = moveStart else { return false }
        let mouse = NSEvent.mouseLocation
        if !NotchPosition.shared.moving {
            guard hypot(mouse.x - start.x, mouse.y - start.y) > 5 else { return false }
            // Held where it was taken when closed; under the pointer when it was open.
            let island = islandPanel.currentIslandFrame(nw: notchW, nh: notchH)
                .offsetBy(dx: islandPanel.frame.minX, dy: islandPanel.frame.minY)
            moveGrab = state.mode == .expanded ? .zero : CGSize(width: island.midX - start.x, height: island.midY - start.y)
            let screen = Self.islandScreen()
            let real = Self.screenGeometry(for: screen)
            let atBottom = state.islandPlacement == .edge && IslandPlacement.spot.edge == .bottom
            let home = NotchTravel.Home(
                size: real.hasNotch ? CGSize(width: real.width, height: real.height)
                    : CGSize(width: ClosedNotchDisplayMode.closedWidth(physicalNotchWidth: real.width, height: real.height), height: real.height),
                lift: real.hasNotch ? 0 : IslandScreenGeometry.islandGap, notch: real.hasNotch)
            travel = NotchTravel(from: Self.goal(for: island, at: currentSpot, on: screen),
                                 lift: atBottom ? IslandPlacement.bottomGap : state.islandPlacement == .notch ? home.lift : 0,
                                 round: atBottom || (state.islandPlacement == .notch && !real.hasNotch) ? 1 : 0,
                                 home: home, on: screen, like: islandPanel)
            islandPanel.alphaValue = 0
            if state.mode == .expanded { collapse() }
            hoverTimer?.cancel()
            pendingIslandClick = false
            NotchPosition.shared.moving = true
        }
        follow(mouse)
        return true
    }

    func endMove() -> Bool {
        moveStart = nil
        guard NotchPosition.shared.moving, let travel, let spot = moveSpot else { return false }
        moveSpot = nil
        let screen = Self.islandScreen(), home = isHome(spot, on: screen)
        // It comes to rest a little away from the corners.
        var rest = spot
        let length = spot.isSide ? screen.frame.height : screen.frame.width
        let closed = spot.isSide ? IslandPlacement.sideSize : CGSize(width: ClosedNotchDisplayMode.closedWidth(
            physicalNotchWidth: IslandScreenGeometry.onEdge.width, height: 0), height: IslandScreenGeometry.onEdge.height)
        let room = (max(closed.width, closed.height) / 2 + NotchTrack.cornerRoom) / length
        rest.along = max(room, min(1 - room, spot.along))
        if !home { travel.goal = goal(at: rest, on: screen) }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        travel.land { [weak self] in
            guard let self else { return }
            if !home { IslandPlacement.spot = rest }
            self.state.islandPlacement = home ? .notch : .edge
            self.relocate(to: screen)
            NotchPosition.shared.moving = false
            NotchPosition.shared.save()
            // The real one is drawn under the other before that one goes.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                self.islandPanel.alphaValue = 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    travel.close()
                    self.travel = nil
                }
            }
        }
        return true
    }

    private func follow(_ mouse: NSPoint) {
        let screen = Self.islandScreen(), f = screen.frame
        let current = moveSpot?.edge ?? currentSpot.edge
        let away: [(edge: NotchSpot.Edge, distance: CGFloat)] = [(.top, f.maxY - mouse.y), (.bottom, mouse.y - f.minY),
                                                                (.left, mouse.x - f.minX), (.right, f.maxX - mouse.x)]
        // The edge it is on keeps it a little longer: no flickering between two of them.
        let nearest = away.min { $0.distance - ($0.edge == current ? 40 : 0) < $1.distance - ($1.edge == current ? 40 : 0) }!.edge
        var spot = NotchSpot(edge: nearest)
        // Where it was held only counts along the same edge.
        let grab = nearest == .top || nearest == .bottom ? moveGrab.width : moveGrab.height
        let held = abs(grab) < 60 ? grab : 0
        spot.along = spot.isSide ? (mouse.y + held - f.minY) / f.height : (mouse.x + held - f.minX) / f.width
        spot.along = max(0, min(1, spot.along))

        if let before = moveSpot, isHome(before, on: screen) != isHome(spot, on: screen) || before.edge != spot.edge {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        moveSpot = spot
        travel?.goal = goal(at: spot, on: screen)
    }

    private var currentSpot: NotchSpot {
        switch state.islandPlacement {
        case .edge: IslandPlacement.spot
        case .notch: NotchSpot()
        case .topLeft: NotchSpot(edge: .top, along: 0)
        case .topRight: NotchSpot(edge: .top, along: 1)
        case .bottomLeft: NotchSpot(edge: .bottom, along: 0)
        case .bottomRight: NotchSpot(edge: .bottom, along: 1)
        }
    }

    /// Near enough to the Mac's notch to go back to it.
    private func isHome(_ spot: NotchSpot, on screen: NSScreen) -> Bool {
        let real = Self.screenGeometry(for: screen), width = screen.frame.width
        return spot.edge == .top && abs(spot.along - 0.5) * width < (real.hasNotch ? real.width / 2 + 60 : 40)
    }

    /// The closed notch at that spot.
    private func goal(at spot: NotchSpot, on screen: NSScreen) -> NotchTravel.Goal {
        let track = NotchTrack(size: screen.frame.size)
        if isHome(spot, on: screen) {
            let real = Self.screenGeometry(for: screen)
            // With nothing to show, it goes back behind the Mac's own.
            let isEmpty = state.mode == .hidden && real.hasNotch && !NotchMediaCenter.shared.closedState.hasTrack
                && !AIUsageManager.shared.isAIPageActive && !NotchBatteryMonitor.shared.lowBatteryAlertVisible
            return .init(place: track.place(of: NotchSpot()),
                         length: isEmpty ? real.width : ClosedNotchDisplayMode.closedWidth(physicalNotchWidth: real.width, height: real.height),
                         depth: real.height, home: real.width)
        }
        if spot.isSide {
            return .init(place: track.place(of: spot), length: IslandPlacement.sideSize.height, depth: IslandPlacement.sideSize.width)
        }
        let free = IslandScreenGeometry.onEdge
        return .init(place: track.place(of: spot), length: ClosedNotchDisplayMode.closedWidth(physicalNotchWidth: free.width, height: free.height),
                     depth: free.height)
    }

    /// The notch as it is now, open or closed.
    private static func goal(for island: CGRect, at spot: NotchSpot, on screen: NSScreen) -> NotchTravel.Goal {
        let f = screen.frame
        var spot = spot
        spot.along = spot.isSide ? (island.midY - f.minY) / f.height : (island.midX - f.minX) / f.width
        return .init(place: NotchTrack(size: f.size).place(of: spot), length: spot.isSide ? island.height : island.width,
                     depth: spot.isSide ? island.width : island.height)
    }
}
