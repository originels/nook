import SwiftUI

#if !APPSTORE

// MARK: - The notch preview, made to be arranged by hand
// The preview is the notch in edit mode (NotchEditing.swift): crosses, "+" and rows that take a
// drop. Laid over it here: the cards, and a row of buttons with nothing in it, which the notch no
// longer draws.

/// The places the notch itself cannot take a click on: its cards, and an empty row at the bottom.
struct NotchEditZones: View {
    @ObservedObject private var layout = NotchLayout.shared
    /// The height of the row at the top, the notch's own.
    let header: CGFloat

    var body: some View {
        let edge: CGFloat = layout.size == .large ? 12 : 6
        VStack(spacing: 0) {
            Color.clear.frame(height: header + 4)

            HStack(spacing: 14) {
                if layout.size == .large {
                    NotchEditZone(place: .leftCard)
                    NotchEditZone(place: .rightCard)
                } else {
                    NotchEditZone(place: .middleCard)
                }
            }
            .frame(height: 152)
            .padding(.horizontal, edge)

            HStack(spacing: 4) {
                bottom(.bottomLeft, left: true)
                bottom(.bottomRight, left: false)
            }
            .padding(.horizontal, edge)
            .padding(.top, 5)
            .padding(.bottom, 4)
        }
    }

    /// A row with nothing in it is gone from the notch: here it still takes a drop.
    @ViewBuilder private func bottom(_ place: NotchPlace, left: Bool) -> some View {
        if layout.bottom(left: left).isEmpty && layout.bottomSlots(left: left) == 0 {
            NotchEditZone(place: place)
        } else {
            Color.clear
        }
    }
}

private struct NotchEditZone: View {
    let place: NotchPlace
    @ObservedObject private var layout = NotchLayout.shared
    @ObservedObject private var editor = NotchEditor.shared
    @State private var hover = false
    @State private var targeted = false

    var body: some View {
        let lit = hover || editor.hovered == place
        GeometryReader { geo in
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(targeted ? 0.14 : lit ? 0.04 : 0))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(targeted ? 0.75 : lit ? 0.45 : 0),
                                      style: StrokeStyle(lineWidth: 1.2, dash: targeted ? [] : [4, 3]))
                }
                .overlay(alignment: place.isCard ? .topLeading : .center) {
                    if lit || isEmptyCard { label }
                }
                .contentShape(Rectangle())
                .onHover { inside in
                    hover = inside
                    if inside { editor.hovered = place } else if editor.hovered == place { editor.hovered = nil }
                }
                .onTapGesture {
                    if let card = place.shown(layout).first { editor.selected = card }
                }
                .contextMenu { NotchPlaceMenu(place: place) }
                .dropDestination(for: String.self) { ids, location in
                    NotchEditDrop.take(ids, in: place, x: location.x, width: geo.size.width, step: 31)
                } isTargeted: { targeted = $0 }
        }
        .animation(.easeOut(duration: 0.15), value: lit)
        .animation(.easeOut(duration: 0.15), value: targeted)
    }

    private var isEmptyCard: Bool { place.isCard && place.shown(layout).isEmpty }

    /// The place's name, and for an empty card what to do.
    private var label: some View {
        HStack(spacing: 5) {
            Image(systemName: isEmptyCard ? "plus" : "square.dashed").font(.system(size: 9, weight: .bold))
            Text(isEmptyCard ? tr("%1$@ : clic droit pour choisir", place.title) : place.title)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundColor(.white)
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(Capsule().fill(Color.black.opacity(0.85)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.75))
        .padding(6)
    }
}

/// The places of the notch, with how many are taken: pointing at one lights it up in the preview.
struct NotchPlaceLegend: View {
    @ObservedObject private var layout = NotchLayout.shared
    @ObservedObject private var editor = NotchEditor.shared
    @ObservedObject private var state = AppState.shared

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(NotchPlace.current(layout.size)) { place in
                let lit = editor.hovered == place
                HStack(spacing: 6) {
                    Circle().fill(Color.white.opacity(lit ? 1 : 0.35)).frame(width: 6, height: 6)
                    Text(place.title).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(count(place)).font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundColor(HubTheme.secondary).lineLimit(1)
                }
                .foregroundColor(HubTheme.text)
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(lit ? 0.1 : 0.04)))
                .contentShape(Rectangle())
                .onHover { inside in if inside { editor.hovered = place } else if editor.hovered == place { editor.hovered = nil } }
                .contextMenu { NotchPlaceMenu(place: place) }
            }
        }
    }

    /// "3 / 5", "2 + 1 vide / 5", "Musique"…
    private func count(_ place: NotchPlace) -> String {
        if place.isCard { return place.shown(layout).first?.title ?? tr("Vide") }
        let shown = place.shown(layout).count
        if place == .pages { return tr("%1$@ pages", String(shown + 1)) }
        let room = place.room(layout, notch: state.notchWidth)
        let empty = layout.slots(place)
        let taken = empty > 0 ? tr("%1$@ + %2$@ vides", String(min(shown, room)), String(empty)) : String(min(shown, room))
        return room == .max ? taken : "\(taken) / \(room)"
    }
}

/// Every piece, to drag onto the preview; a click shows what it does, a right click adds it.
struct NotchPieceTray: View {
    @ObservedObject private var layout = NotchLayout.shared
    @ObservedObject private var plugins = PluginRegistry.shared

    private var everyPiece: [(String, [NotchPiece])] {
        [(tr("Pages"), layout.tabs.map(NotchPiece.page)),
         (tr("Boutons"), (HomeButton.bottom + HomeButton.top + [.volume]).map(NotchPiece.button)),
         (tr("Cartes"), HomeCard.allCases.filter { $0 != .none }.map(NotchPiece.card))]
    }

    /// Only what Nook and the installed plugins bring: the tray follows the plugins.
    private var groups: [(String, [NotchPiece])] {
        everyPiece.map { ($0.0, $0.1.filter(\.isAvailable)) }
    }

    /// « page », « bouton » or « carte », so two pieces with one name stay apart.
    static func kind(_ piece: NotchPiece) -> String {
        switch piece {
        case .page:   return tr("page")
        case .button: return tr("bouton")
        case .card:   return tr("carte")
        }
    }

    /// What a plugin not yet installed would add, grouped by plugin.
    private var fromPlugins: [(PluginManifest, [NotchPiece])] {
        let missing = everyPiece.flatMap(\.1).filter { !$0.isAvailable }
        return PluginCatalog.all.compactMap { m in
            let pieces = missing.filter { $0.pluginID == m.id }
            return pieces.isEmpty ? nil : (m, pieces)
        }
    }

    var body: some View {
        HubCard {
            ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                if index > 0 { HubDivider() }
                VStack(alignment: .leading, spacing: 8) {
                    Text(group.0).font(.system(size: 11, weight: .semibold)).foregroundColor(HubTheme.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(group.1) { NotchPieceChip(piece: $0) }
                        if index == 1 { NotchSlotChip() }
                    }
                }
                .padding(.vertical, 4)
            }
            if !fromPlugins.isEmpty {
                HubDivider()
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("Avec un plugin")).font(.system(size: 11, weight: .semibold)).foregroundColor(HubTheme.secondary)
                    ForEach(fromPlugins, id: \.0.id) { m, pieces in
                        HStack(spacing: 8) {
                            Image(systemName: m.icon).frame(width: 18)
                            Text(m.name).font(.system(size: 12, weight: .medium))
                            Text(pieces.map { $0.title + " (" + Self.kind($0) + ")" }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: " · "))
                                .font(.system(size: 11)).foregroundColor(HubTheme.secondary).lineLimit(1)
                            Spacer(minLength: 6)
                            Button(tr("Ajouter")) { withAnimation { plugins.install(m.id) } }
                                .buttonStyle(HubButtonStyle())
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }
}

private struct NotchPieceChip: View {
    let piece: NotchPiece
    @ObservedObject private var layout = NotchLayout.shared
    @ObservedObject private var editor = NotchEditor.shared
    @State private var hover = false

    var body: some View {
        let shown = layout.isShown(piece)
        chip(shown: shown)
            .onHover { hover = $0 }
            .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { editor.selected = piece } }
            .draggable(piece.id) { chip(shown: shown).frame(width: 150) }
            .contextMenu {
                let places = NotchPlace.current(layout.size).filter { $0.accepts(piece, layout) }
                Section(tr("Ajouter")) {
                    ForEach(places) { place in
                        Button(place.title) {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { layout.put(piece, in: place) }
                        }
                    }
                }
            }
            .help("\(piece.detail) \(tr("Glisse-le sur l’encoche"))")
    }

    private func chip(shown: Bool) -> some View {
        NotchChipLabel(symbol: piece.symbol, title: piece.title, checked: shown,
                       selected: editor.selected == piece, hover: hover)
    }
}

/// An empty place, to drag into a row of buttons: it keeps room there for later.
private struct NotchSlotChip: View {
    @State private var hover = false

    var body: some View {
        label(hover: hover)
            .onHover { hover = $0 }
            .draggable(NotchEditor.slotId) { label(hover: false).frame(width: 150) }
            .help(tr("Glisse-le dans une rangée de boutons : il garde une place libre, à remplir plus tard."))
    }

    private func label(hover: Bool) -> some View {
        NotchChipLabel(symbol: "plus.circle.dashed", title: tr("Emplacement vide"), checked: false,
                       selected: false, hover: hover, dashed: true)
    }
}

private struct NotchChipLabel: View {
    let symbol: String
    let title: String
    let checked: Bool
    let selected: Bool
    let hover: Bool
    var dashed = false

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 11.5)).frame(width: 16)
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            Spacer(minLength: 0)
            if checked {
                Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundColor(HubTheme.muted)
            }
        }
        .foregroundColor(HubTheme.text)
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(selected ? 0.14 : hover ? 0.1 : 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(selected ? Color.white.opacity(0.6) : HubTheme.line, style: StrokeStyle(lineWidth: 1, dash: dashed ? [4, 3] : [])))
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// What the picked piece does, where it is, and its settings.
struct NotchPieceInspector<Settings: View>: View {
    let piece: NotchPiece
    @ViewBuilder var settings: () -> Settings
    @ObservedObject private var layout = NotchLayout.shared
    @ObservedObject private var editor = NotchEditor.shared

    var body: some View {
        HubCard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: piece.symbol)
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 38, height: 38)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.08)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(piece.title).font(.system(size: 14, weight: .semibold))
                    Text(piece.detail).font(.system(size: 12)).foregroundColor(HubTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                HubIconButton(symbol: "xmark", help: tr("Fermer")) { withAnimation(.easeOut(duration: 0.15)) { editor.selected = nil } }
            }
            .foregroundColor(HubTheme.text)
            .padding(.vertical, 4)

            HubDivider()
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("Où l’afficher")).font(.system(size: 11, weight: .semibold)).foregroundColor(HubTheme.secondary)
                HStack(spacing: 8) {
                    ForEach(NotchPlace.current(layout.size).filter { $0.accepts(piece, layout) }) { place in
                        let on = place.shown(layout).contains(piece)
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                if on { layout.remove(piece, from: place) } else { layout.put(piece, in: place) }
                            }
                        } label: {
                            Label(place.title, systemImage: on ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(on ? HubTheme.text : HubTheme.secondary)
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(on ? 0.1 : 0.04)))
                        }
                        .buttonStyle(.plain)
                        .onHover { inside in if inside { editor.hovered = place } else if editor.hovered == place { editor.hovered = nil } }
                    }
                }
            }
            .padding(.vertical, 4)

            settings()
        }
    }
}

#endif
