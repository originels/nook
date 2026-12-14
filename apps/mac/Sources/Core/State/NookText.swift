import Foundation

/// A text written in French in the code, shown in the app's language (Localizable.xcstrings).
/// Values go in order in `%1$@`, `%2$@`… so a translation can move them around.
func tr(_ french: String, _ values: Any...) -> String {
    var text = Bundle.main.localizedString(forKey: french, value: french, table: nil)
    for (index, value) in values.enumerated() {
        text = text.replacingOccurrences(of: "%\(index + 1)$@", with: "\(value)")
    }
    return text
}

/// Name of a translation language. "Français" alone stays as is in the app language menus.
func languageName(_ french: String) -> String {
    tr(french == "Français" ? "Français (langue)" : french)
}
