import SwiftUI

// MARK: - Dispatch view content by IslandView

struct IslandViewContent: View {
    let view: IslandView
    @ObservedObject var state: AppState
    var isActiveHost: Bool = true

    var body: some View {
        switch view {
        case .overview, .menuGrid: NotchHomeView(state: state)
        case .clipboard:        ClipboardView(state: state, isActiveHost: isActiveHost)
        case .keepass:          NotchPasswordsView(state: state)
        case .passkeyPrompt:    NotchPasskeyView(state: state)
        case .quickTranslate:   QuickTranslateView()
        case .cloudDev:         CloudDevView(state: state)
        case .devTools:         DevCryptoView()
        case .dashboard:        DashboardView(state: state)
        case .activity:         ActivityFeedView()
        case .notes:            NotesView()
        case .audioMixer:       AudioMixerView()
        case .audioDevices:     AudioDevicesView()
        case .audioEQ:          AudioEQView()
        case .replayClip:       ReplayClipView()
        case .systemOverview:   SystemPillarView()
        case .integrationEvent: IntegrationEventView(state: state)
        case .empty:            EmptyStateView(state: state)
        case .approval:         ApprovalView(state: state)
        case .question:         QuestionView(state: state)
        case .error:            ErrorView(state: state)
        case .finished:         FinishedView(state: state)
        case .confused:         ConfusedView()
        case .upload:           UploadView(state: state)
        case .uploading:        UploadingView(state: state)
        case .choose:           ChooseView(state: state)
        case .mail:             MailView(state: state)
        case .prompt:           PromptView(state: state)
        case .searching:        SearchingView(state: state)
        case .result:           ResultView(state: state)
        case .note:             NoteView(state: state)
        case .settings:         SettingsIslandView(state: state)
        case .greeting:         EmptyView()  // GreetingCanvasView overlaid in IslandRootView
        case .wardrobe:         WardrobeView(state: state)
        case .recap:            WeeklyRecapCardView(state: state)
        case .listening:
            #if !APPSTORE
            VoiceListeningView(isActive: state.view == .listening)
            #else
            EmptyView()
            #endif
        case .voiceResult:
            #if !APPSTORE
            VoiceResultView()
            #else
            EmptyView()
            #endif
        case .capture:
            #if !APPSTORE
            CaptureCardView()
            #else
            EmptyView()
            #endif
        case .update:
            #if !APPSTORE
            UpdateCardView()
            #else
            EmptyView()
            #endif
        case .whatsNew:
            #if !APPSTORE
            WhatsNewCardView()
            #else
            EmptyView()
            #endif
        case .launch:
            #if !APPSTORE
            LaunchView(state: state)
            #else
            EmptyView()
            #endif
        case .mochi:
            #if !APPSTORE
            MochiResultCardView()
            #else
            EmptyView()
            #endif
        }
    }
}

