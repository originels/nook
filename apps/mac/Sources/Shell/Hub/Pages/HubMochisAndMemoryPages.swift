import SwiftUI

#if !APPSTORE

/// Unified Hub view for Mochis: Team, Results and Mochi Room in one tabbed page.
struct HubMochisUnifiedPage: View {
    enum Tab: String, CaseIterable, HubTabItem {
        case team    = "Agents"
        case results = "Résultats"
        case room    = "Espace"

        var id: String { rawValue }
        var label: String { rawValue }
        var symbol: String {
            switch self {
            case .team:    return "person.2"
            case .results: return "tray.full"
            case .room:    return "bed.double.fill"
            }
        }
    }

    @ObservedObject var router: HubRouter
    @State var tab: Tab = .team

    var body: some View {
        let bar = AnyView(HubSegmentedTabs(tabs: Tab.allCases, selection: $tab))
        switch tab {
        case .team:
            HubMochisTeamPage(router: router)
                .environment(\.hubTopBar, bar)
                .environment(\.hubPage, .mochisTeam)
        case .results:
            HubMochisResultsPage()
                .environment(\.hubTopBar, bar)
                .environment(\.hubPage, .mochisResults)
        case .room:
            HubRoomPage(router: router)
                .environment(\.hubTopBar, bar)
                .environment(\.hubPage, .room)
        }
    }
}

/// Unified Coucou Hub view for Memory & Galaxy: Search, 3D Galaxy, Recurrences and Token/Tool Usage.
struct HubMemoryUnifiedPage: View {
    enum Tab: String, CaseIterable, HubTabItem {
        case search      = "Recherche Mémoire"
        case graph       = "Galaxie 3D"
        case recurrences = "Récurrences"
        case usage       = "Usage & Coûts"

        var id: String { rawValue }
        var label: String { rawValue }
        var symbol: String {
            switch self {
            case .search:      return "magnifyingglass"
            case .graph:       return "point.3.connected.trianglepath.dotted"
            case .recurrences: return "arrow.trianglehead.2.counterclockwise.rotate.90"
            case .usage:       return "chart.bar.xaxis"
            }
        }
    }

    @ObservedObject var router: HubRouter
    @State var tab: Tab = .search

    var body: some View {
        let bar = AnyView(HubSegmentedTabs(tabs: Tab.allCases, selection: $tab))
        switch tab {
        case .search:
            HubMemorySearchPage()
                .environment(\.hubTopBar, bar)
                .environment(\.hubPage, .memorySearch)
        case .graph:
            VStack(spacing: 0) {
                HubSegmentedTabs(tabs: Tab.allCases, selection: $tab)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 14)
                    .background(HubTheme.panel)
                HubMemoryGraphPage()
            }
        case .recurrences:
            HubMemoryRecurrencesPage(router: router)
                .environment(\.hubTopBar, bar)
                .environment(\.hubPage, .memoryRecurrences)
        case .usage:
            HubMemoryUsagePage()
                .environment(\.hubTopBar, bar)
                .environment(\.hubPage, .memoryUsage)
        }
    }
}

/// Unified Coucou Hub view for Flow Analytics & Writing Rules: Insights, Dictionary, Snippets and Styles.
struct HubFlowDirectoryPage: View {
    enum Tab: String, CaseIterable, HubTabItem {
        case insights   = "Statistiques"
        case dictionary = "Dictionnaire"
        case snippets   = "Raccourcis texte"
        case styles     = "Styles d’écriture"

        var id: String { rawValue }
        var label: String { rawValue }
        var symbol: String {
            switch self {
            case .insights:   return "chart.bar"
            case .dictionary: return "book.closed"
            case .snippets:   return "bolt"
            case .styles:     return "textformat"
            }
        }
    }

    @ObservedObject var router: HubRouter
    @State var tab: Tab = .insights

    var body: some View {
        let bar = AnyView(HubSegmentedTabs(tabs: Tab.allCases, selection: $tab))
        switch tab {
        case .insights:
            HubInsightsPage()
                .environment(\.hubTopBar, bar)
                .environment(\.hubPage, .insights)
        case .dictionary:
            HubDictionaryPage()
                .environment(\.hubTopBar, bar)
                .environment(\.hubPage, .dictionary)
        case .snippets:
            HubSnippetsPage()
                .environment(\.hubTopBar, bar)
                .environment(\.hubPage, .snippets)
        case .styles:
            HubStylesPage(router: router)
                .environment(\.hubTopBar, bar)
                .environment(\.hubPage, .styles)
        }
    }
}

#endif
