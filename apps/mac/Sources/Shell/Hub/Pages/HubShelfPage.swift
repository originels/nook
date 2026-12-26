import SwiftUI

/// The files waiting on the Étagère, and how it opens.
struct HubShelfPage: View {
    @ObservedObject private var shelf = ShelfStore.shared
    @ObservedObject private var layout = NotchLayout.shared

    var body: some View {
        HubPageScaffold(title: tr("Étagère"), subtitle: tr("Pose des fichiers sur l’encoche, reprends-les plus tard pour les glisser ailleurs.")) {
            if !shelf.items.isEmpty {
                Button(tr("Vider")) { shelf.clear() }.buttonStyle(HubButtonStyle())
            }
        } content: {
            HubLabel(tr("Dans l’encoche"))
            HubCard {
                HubRow(title: tr("Page Étagère"), detail: tr("Une page de l’encoche ouverte avec tes fichiers.")) {
                    Toggle("", isOn: Binding(get: { !layout.hiddenTabs.contains(.shelf) },
                                             set: { on in if on { layout.hiddenTabs.remove(.shelf) } else { layout.hiddenTabs.insert(.shelf) } }))
                        .toggleStyle(.switch).labelsHidden()
                }
                HubDivider()
                HubRow(title: tr("S’ouvre quand tu glisses un fichier"), detail: tr("L’encoche montre l’étagère dès qu’un fichier passe dessus.")) {
                    Toggle("", isOn: $shelf.opensOnDrag).toggleStyle(.switch).labelsHidden()
                }
            }

            HubLabel(shelf.items.isEmpty ? tr("Sur l’étagère") : tr("Sur l’étagère · %1$@", shelf.items.count))
            HubCard {
                if shelf.items.isEmpty {
                    Text(tr("Rien pour l’instant. Glisse un fichier sur l’encoche."))
                        .font(.system(size: 12)).foregroundColor(HubTheme.secondary)
                }
                ForEach(shelf.items) { item in
                    HStack(spacing: 10) {
                        Image(nsImage: shelf.icon(item)).resizable().frame(width: 26, height: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                            Text((item.path as NSString).deletingLastPathComponent.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                .font(.system(size: 11)).foregroundColor(HubTheme.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 8)
                        HubIconButton(symbol: "magnifyingglass", help: tr("Afficher dans le Finder")) { shelf.reveal([item]) }
                        HubIconButton(symbol: "xmark", help: tr("Retirer de l’étagère")) { shelf.remove(item) }
                    }
                    .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
                }
            }

            Text(tr("Les fichiers restent où ils sont : l’étagère garde seulement le chemin. Un fichier supprimé ou déplacé la quitte tout seul."))
                .font(.system(size: 11)).foregroundColor(HubTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { shelf.prune() }
    }
}
