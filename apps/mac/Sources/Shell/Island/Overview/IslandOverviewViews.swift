import SwiftUI

/// Legacy `OverviewView` wrapper retained for compatibility; renders the unified express Accueil (`MenuGridView`).
struct OverviewView: View {
    @ObservedObject var state: AppState

    var body: some View {
        NotchHomeView(state: state)
    }
}
