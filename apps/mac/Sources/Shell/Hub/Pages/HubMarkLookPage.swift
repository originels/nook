#if !APPSTORE
import SwiftUI

/// The Hub page for Mark's look: his name.
struct HubMarkLookPage: View {
    @ObservedObject private var config = FeatureConfigManager.shared

    var body: some View {
        HubPageScaffold(title: tr("Apparence"), subtitle: tr("Le nom de %1$@.", config.displayAvatarName)) {
            EmptyView()
        } content: {
            HubCard(padding: 20) {
                HubRow(title: tr("Nom"), detail: tr("Affiché dans l’encoche au repos et dans les menus.")) {
                    TextField("Mark", text: $config.avatarName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 130)
                }
            }
        }
    }
}

#endif
