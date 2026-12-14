import SwiftUI

// MARK: - Claude Plan Card View

// MARK: - Gauge Row

// DateFormatter created once for the weekly reset label
private let weeklyResetFormatter: DateFormatter = {
    let fmt = DateFormatter()
    fmt.dateFormat = "EEE H:mm"
    return fmt
}()
