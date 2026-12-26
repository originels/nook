import AppKit
import SwiftUI

/// The notch's Étagère page: the files waiting, to drag anywhere.
struct ShelfView: View {
    @ObservedObject private var shelf = ShelfStore.shared
    @EnvironmentObject private var state: AppState

    static func openSettings() {
        #if !APPSTORE
        FlowHubController.shared.show(.shelf)
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "tray.full").font(.system(size: 10, weight: .semibold))
                Text(shelf.items.isEmpty ? tr("Étagère") : tr("Étagère · %1$@", shelf.items.count))
                    .font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 4)
                if !shelf.items.isEmpty {
                    Button(tr("Tout afficher")) { shelf.reveal(shelf.items) }
                        .buttonStyle(.plain).font(.system(size: 10, weight: .medium)).foregroundColor(.white.opacity(0.6))
                    Button(tr("Vider")) { withAnimation { shelf.clear() } }
                        .buttonStyle(.plain).font(.system(size: 10, weight: .medium)).foregroundColor(.white.opacity(0.6))
                }
            }
            .foregroundColor(.white.opacity(0.7))

            if shelf.items.isEmpty {
                empty
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(shelf.items) { item in ShelfTile(item: item) }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(state.fileDragOver ? 0.45 : 0), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                .padding(4)
        )
        .onAppear { shelf.prune() }
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: "arrow.down.doc").font(.system(size: 18, weight: .semibold)).foregroundColor(.white.opacity(0.45))
            Text(tr("Glisse des fichiers sur l’encoche pour les garder ici."))
                .font(.system(size: 11)).foregroundColor(.white.opacity(0.55))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One file: its icon and name. Drag it out, double-click to open.
private struct ShelfTile: View {
    let item: ShelfItem
    @ObservedObject private var shelf = ShelfStore.shared
    @State private var hover = false

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: shelf.icon(item))
                .resizable()
                .interpolation(.high)
                .frame(width: 42, height: 42)
            Text(item.name)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundColor(.white.opacity(0.85))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: 70)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(hover ? 0.10 : 0.04)))
        .overlay(alignment: .topTrailing) {
            if hover {
                Button { withAnimation { shelf.remove(item) } } label: {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.black, .white.opacity(0.85))
                        .font(.system(size: 13))
                }
                .buttonStyle(.plain)
                .help(tr("Retirer de l’étagère"))
                .offset(x: 4, y: -4)
            }
        }
        .onHover { hover = $0 }
        .onTapGesture(count: 2) { shelf.open(item) }
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
        .contextMenu {
            Button(tr("Ouvrir")) { shelf.open(item) }
            Button(tr("Afficher dans le Finder")) { shelf.reveal([item]) }
            Divider()
            Button(tr("Retirer de l’étagère")) { shelf.remove(item) }
        }
        .help(item.path)
    }
}
