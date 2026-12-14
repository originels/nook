#if !APPSTORE
import AppKit
import SwiftUI

// MARK: - List

// MARK: - States

// MARK: - A noted call

/// Who writes the summaries: Claude, Apple Intelligence, or nobody.
struct HubSummaryEnginePicker: View {
    @ObservedObject private var taker = NoteTaker.shared

    var body: some View {
        HubRow(title: String(localized: "notes.engine")) {
            Picker("", selection: $taker.summaryEngine) {
                ForEach(NoteSummaryEngine.allCases) { engine in
                    Text(engine.label).tag(engine)
                }
            }
            .labelsHidden()
            .fixedSize()
        }
    }
}
#endif
