import SwiftUI

// MARK: - The open notch in edit mode (the Hub's preview)
// Each button shows a cross and takes no action; empty places show a "+" that lists what can go
// there; a row takes what is dragged onto it from the Hub's list.

/// What is being arranged in the Hub: the piece picked to read about, the place pointed at.
@MainActor
final class NotchEditor: ObservableObject {
    static let shared = NotchEditor()
    @Published var selected: NotchPiece?
    @Published var hovered: NotchPlace?
    /// The id an empty place is dragged with, from the Hub's list.
    static let slotId = "slot"
}

/// A button of a row in edit mode: no action, a cross to take it away (its room stays as an
/// empty place), a click to read about it, a right click to swap it.
struct NotchEditableButton: ViewModifier {
    let piece: NotchPiece
    let place: NotchPlace
    @Environment(\.notchEditing) private var editing
    @ObservedObject private var editor = NotchEditor.shared

    func body(content: Content) -> some View {
        if editing {
            content
                .allowsHitTesting(false)
                .overlay {
                    Circle()
                        .strokeBorder(Color.white.opacity(editor.selected == piece ? 0.85 : 0), lineWidth: 1.2)
                        .padding(-2)
                }
                .overlay {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { editor.selected = piece } }
                        .contextMenu { NotchPieceMenu(piece: piece, place: place) }
                        .help("\(piece.title) : \(piece.detail)")
                }
                .overlay(alignment: .topTrailing) {
                    NotchEditCross(help: tr("Retirer")) {
                        NotchLayout.shared.remove(piece, from: place, keepingSlot: place.hasSlots)
                        if editor.selected == piece { editor.selected = nil }
                    }
                    .offset(x: 5, y: -5)
                }
        } else {
            content
        }
    }
}

/// The small cross of edit mode.
struct NotchEditCross: View {
    let help: String
    let action: () -> Void

    var body: some View {
        Button { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { action() } } label: {
            Image(systemName: "xmark")
                .font(.system(size: 6.5, weight: .heavy))
                .foregroundColor(.black)
                .frame(width: 13, height: 13)
                .background(Circle().fill(Color.white))
                .overlay(Circle().strokeBorder(Color.black, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// An empty place of a row. Outside edit mode its room stays free; in edit mode it is a "+".
/// `kept` for one the user added (a cross takes it away), not for the "+" that shows while a row
/// still has room.
struct NotchEmptySlot: View {
    let place: NotchPlace
    let size: CGFloat
    var kept = true
    @Environment(\.notchEditing) private var editing
    @ObservedObject private var layout = NotchLayout.shared

    var body: some View {
        if editing {
            let addable = place.addable(layout)
            Menu {
                if addable.isEmpty {
                    Text(tr("Tout est déjà affiché"))
                } else {
                    Section(tr("Mettre ici")) {
                        ForEach(addable) { piece in
                            Button {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { layout.put(piece, in: place) }
                            } label: { Label(piece.title, systemImage: piece.symbol) }
                        }
                    }
                }
                NotchPluginSection(place: place)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: max(8, size * 0.38), weight: .semibold))
                    .foregroundColor(.white.opacity(kept ? 0.9 : 0.55))
                    .frame(width: size, height: size)
                    .background(Circle().fill(Color.white.opacity(kept ? 0.08 : 0.03)))
                    .overlay(Circle().strokeBorder(Color.white.opacity(kept ? 0.6 : 0.3), style: StrokeStyle(lineWidth: 1, dash: [3, 2.5])))
                    .contentShape(Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(kept ? tr("Emplacement vide : clique pour y mettre un bouton") : tr("Ajouter un bouton ici"))
            .overlay(alignment: .topTrailing) {
                if kept {
                    NotchEditCross(help: tr("Retirer l’emplacement")) { layout.removeSlot(place) }
                        .offset(x: 5, y: -5)
                }
            }
        } else {
            Color.clear.frame(width: size, height: size)
        }
    }
}

/// A row of buttons in edit mode: an outline when pointed at, and what is dropped on it goes in.
struct NotchEditableRow: ViewModifier {
    let place: NotchPlace
    /// The room of one button, gap included: where a drop goes.
    let step: CGFloat
    @Environment(\.notchEditing) private var editing
    @ObservedObject private var editor = NotchEditor.shared
    @State private var targeted = false

    func body(content: Content) -> some View {
        if editing {
            content
                .padding(3)
                .background {
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.white.opacity(targeted ? 0.12 : 0))
                            .overlay {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(Color.white.opacity(targeted ? 0.75 : editor.hovered == place ? 0.45 : 0),
                                                  style: StrokeStyle(lineWidth: 1.1, dash: targeted ? [] : [4, 3]))
                            }
                            .contentShape(Rectangle())
                            .dropDestination(for: String.self) { ids, location in
                                NotchEditDrop.take(ids, in: place, x: location.x, width: geo.size.width, step: step)
                            } isTargeted: { targeted = $0 }
                    }
                }
                .padding(-3)
                .onHover { inside in if inside { editor.hovered = place } else if editor.hovered == place { editor.hovered = nil } }
                .animation(.easeOut(duration: 0.15), value: targeted)
        } else {
            content
        }
    }
}

/// A drop on a place: a piece goes in before the one under it, an empty place goes at the end.
@MainActor
enum NotchEditDrop {
    static func take(_ ids: [String], in place: NotchPlace, x: CGFloat, width: CGFloat, step: CGFloat) -> Bool {
        let layout = NotchLayout.shared
        guard let id = ids.first else { return false }
        if id == NotchEditor.slotId {
            guard place.hasSlots else { return false }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { layout.addSlot(place) }
            return true
        }
        guard let piece = NotchPiece(id: id), place.accepts(piece, layout) else { return false }
        let index: Int? = {
            guard !place.isCard else { return nil }
            let count = place.shown(layout).count
            if place.isTrailing {
                let fromRight = Int(((width - x) / step).rounded())
                return min(max(count - fromRight, 0), count)
            }
            return min(max(Int((x / step).rounded()), 0), count)
        }()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            layout.put(piece, in: place, at: index)
            NotchEditor.shared.selected = piece
        }
        return true
    }
}

/// The right click on a piece in the preview: swap it, take it away.
struct NotchPieceMenu: View {
    let piece: NotchPiece
    let place: NotchPlace
    @ObservedObject private var layout = NotchLayout.shared

    var body: some View {
        Text(piece.title)
        let others = place.addable(layout)
        if !others.isEmpty {
            Menu(tr("Remplacer par")) {
                ForEach(others) { other in
                    Button {
                        change {
                            let index = place.shown(layout).firstIndex(of: piece)
                            layout.remove(piece, from: place)
                            layout.put(other, in: place, at: index, fillingSlot: false)
                        }
                    } label: { Label(other.title, systemImage: other.symbol) }
                }
            }
        }
        Divider()
        if place.hasSlots {
            Button(tr("Retirer et garder la place")) { change { layout.remove(piece, from: place, keepingSlot: true) } }
        }
        Button(tr("Retirer")) { change { layout.remove(piece, from: place) } }
    }

    private func change(_ edit: () -> Void) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { edit() }
    }
}

/// The right click on a place: what can go there, what is there.
struct NotchPlaceMenu: View {
    let place: NotchPlace
    @ObservedObject private var layout = NotchLayout.shared

    var body: some View {
        Text(place.title)
        let shown = place.shown(layout), addable = place.addable(layout)
        if place.isCard {
            ForEach(addable) { piece in
                Button { change { layout.put(piece, in: place) } } label: { Label(piece.title, systemImage: piece.symbol) }
            }
            NotchPluginSection(place: place)
            if let card = shown.first {
                Divider()
                Button { change { layout.remove(card, from: place) } } label: { Label(tr("Retirer"), systemImage: "xmark") }
            }
        } else {
            if addable.isEmpty {
                Text(tr("Tout est déjà affiché"))
            } else {
                Section(tr("Ajouter")) {
                    ForEach(addable) { piece in
                        Button { change { layout.put(piece, in: place) } } label: { Label(piece.title, systemImage: piece.symbol) }
                    }
                }
            }
            NotchPluginSection(place: place)
            if !shown.isEmpty {
                Menu(tr("Retirer")) {
                    ForEach(shown) { piece in
                        Button { change { layout.remove(piece, from: place) } } label: { Label(piece.title, systemImage: piece.symbol) }
                    }
                }
            }
            if place.hasSlots {
                Divider()
                Button(tr("Ajouter un emplacement vide")) { change { layout.addSlot(place) } }
                if layout.slots(place) > 0 {
                    Button(tr("Retirer un emplacement vide")) { change { layout.removeSlot(place) } }
                }
            }
        }
    }

    private func change(_ edit: () -> Void) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { edit() }
    }
}

/// In the notch editor's menus: what a plugin not yet installed would bring here. Choosing one
/// adds the plugin and puts the piece at once. The list changes with the plugins installed.
struct NotchPluginSection: View {
    let place: NotchPlace
    @ObservedObject private var layout = NotchLayout.shared
    @ObservedObject private var plugins = PluginRegistry.shared

    var body: some View {
        let pieces = place.withPlugin(layout)
        if !pieces.isEmpty {
            Section(tr("Avec un plugin")) {
                ForEach(pieces) { piece in
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { layout.putWithPlugin(piece, in: place) }
                    } label: {
                        Label(tr("%1$@ · ajoute le plugin %2$@", piece.title, piece.missingPlugin?.name ?? ""),
                              systemImage: piece.symbol)
                    }
                }
            }
        }
    }
}
