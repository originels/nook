import AppKit
import ObjectiveC
import SwiftUI

/// Changing Nook's language without relaunching it.
///
/// Every text of Nook is looked up in `Bundle.main` (`tr`, `String(localized:)`, `Text("key")`,
/// `NSLocalizedString`). Once the user picks a language, `Bundle.main` answers from that language's
/// folder (`fr.lproj`…) instead of the one macOS chose at launch, the open windows are drawn again
/// (`.liveLanguage()`), the menu under Nook's icon is built again, and the menus at the top of the
/// screen take the new words, Apple's own items included (from the tables macOS ships them with).
@MainActor
final class LiveLanguage: ObservableObject {
    static let shared = LiveLanguage()

    /// Changes each time the language does: the windows that read it are drawn again.
    @Published private(set) var epoch = 0
    /// The language Nook speaks now ("fr", "en", "de", "es").
    @Published private(set) var code: String

    var locale: Locale { Locale(identifier: code) }

    private init() {
        code = Self.resolve(AppState.storedLanguage)
        #if !APPSTORE
        LiveBundle.install()
        LiveBundle.chosen = Self.folder(for: code)
        #endif
    }

    /// The user picked a language ("" follows the Mac's).
    func apply(_ choice: String) {
        let next = Self.resolve(choice)
        #if APPSTORE
        // Sandboxed build: the language comes with the next launch.
        _ = next
        #else
        guard next != code else { return }
        let previous = code
        LiveBundle.chosen = Self.folder(for: next)
        code = next
        epoch += 1
        appendAppLog("nb.log", "[Language] \(previous) → \(next), without relaunching")
        (NSApp.delegate as? AppDelegate)?.buildStatusMenu()
        // SwiftUI builds its menus again on later passes: Apple's items are translated after it,
        // and each time a menu of the bar opens.
        SystemMenus.follow(self)
        DispatchQueue.main.async { SystemMenus.translate(to: next) }
        for delay in [0.4, 1.5, 4.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { SystemMenus.translate(to: next) }
        }
        #endif
    }

    /// "" means the Mac's language, among the ones Nook has.
    static func resolve(_ choice: String) -> String {
        let available = Bundle.main.localizations.filter { $0 != "Base" }
        if !choice.isEmpty, available.contains(choice) { return choice }
        let global = UserDefaults(suiteName: ".GlobalPreferences")?.stringArray(forKey: "AppleLanguages")
            ?? Locale.preferredLanguages
        return Bundle.preferredLocalizations(from: available, forPreferences: global).first ?? "en"
    }

    private static func folder(for code: String) -> Bundle? {
        Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:))
    }
}

extension View {
    /// Draws this window again, in the new language, when the user changes it.
    func liveLanguage() -> some View { modifier(LiveLanguageModifier()) }
}

private struct LiveLanguageModifier: ViewModifier {
    @ObservedObject private var language = LiveLanguage.shared

    func body(content: Content) -> some View {
        content
            .environment(\.locale, language.locale)
            .id(language.epoch)
    }
}

#if !APPSTORE
/// `Bundle.main` with the chosen language's folder in front.
private final class LiveBundle: Bundle, @unchecked Sendable {
    nonisolated(unsafe) static var chosen: Bundle?
    nonisolated(unsafe) private static var installed = false

    override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        if let chosen = Self.chosen { return chosen.localizedString(forKey: key, value: value, table: tableName) }
        return super.localizedString(forKey: key, value: value, table: tableName)
    }

    /// `String(localized:)` goes through these two, not the method above.
    static func install() {
        guard !installed else { return }
        installed = true
        typealias Lookup = @convention(c) (AnyObject, Selector, NSString, NSString?, NSString?, NSArray?) -> NSString
        for name in ["localizedStringForKey:value:table:localizations:", "_localizedStringForKey:value:table:localizations:"] {
            let selector = NSSelectorFromString(name)
            guard let original = class_getInstanceMethod(Bundle.self, selector) else { continue }
            let call = unsafeBitCast(method_getImplementation(original), to: Lookup.self)
            let block: @convention(block) (AnyObject, NSString, NSString?, NSString?, NSArray?) -> NSString = { me, key, value, table, languages in
                if let chosen = LiveBundle.chosen {
                    return chosen.localizedString(forKey: key as String, value: value as String?, table: table as String?) as NSString
                }
                return call(me, selector, key, value, table, languages)
            }
            class_addMethod(LiveBundle.self, selector, imp_implementationWithBlock(block), method_getTypeEncoding(original))
        }
        object_setClass(Bundle.main, LiveBundle.self)
    }
}

/// Apple's own menu items (Edit, Window, Services…) are written by AppKit and SwiftUI in the language
/// of the launch. Their words come from tables macOS ships in every language: an item whose title is
/// a word of the old language takes the same word in the new one.
enum SystemMenus {
    private static let tables = [
        "/System/Library/Frameworks/SwiftUI.framework/Resources/MainMenu.loctable",
        "/System/Library/Frameworks/AppKit.framework/Resources/MenuCommands.loctable",
        "/System/Library/Frameworks/AppKit.framework/Resources/Menus.loctable"
    ]
    nonisolated(unsafe) private static var loaded: [[String: [String: String]]]?

    private static var all: [[String: [String: String]]] {
        if let loaded { return loaded }
        let read = tables.compactMap { path -> [String: [String: String]]? in
            guard let data = FileManager.default.contents(atPath: path),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
            return plist.compactMapValues { $0 as? [String: String] }
        }
        loaded = read
        return read
    }

    /// The languages Nook speaks: a word of any of them takes the chosen one's.
    private static let spoken = ["en", "fr", "de", "es"]
    nonisolated(unsafe) private static var watching = false

    /// After a change of language, Apple's items are translated again whenever a menu of the bar opens.
    @MainActor
    static func follow(_ language: LiveLanguage) {
        guard !watching else { return }
        watching = true
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { translate(to: language.code) }
        }
        // SwiftUI puts its items back in the menus a moment after a change: translate once it is done.
        NotificationCenter.default.addObserver(forName: NSMenu.didAddItemNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                guard !pending else { return }
                pending = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    pending = false
                    translate(to: language.code)
                }
            }
        }
    }
    nonisolated(unsafe) private static var pending = false

    @MainActor
    static func translate(to new: String) {
        guard let menu = NSApp.mainMenu else { return }
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Nook"
        // A word of another language → the same word in the new one, "%@" filled with the app's name.
        var words: [String: String] = [:]
        for table in all {
            guard let after = table[new] else { continue }
            for old in spoken where old != new {
                guard let before = table[old] else { continue }
                for (key, was) in before {
                    guard let now = after[key], was != now else { continue }
                    let a = was.replacingOccurrences(of: "%@", with: name), b = now.replacingOccurrences(of: "%@", with: name)
                    if words[a] == nil { words[a] = b }
                }
            }
        }
        guard !words.isEmpty else { return }
        func walk(_ menu: NSMenu) {
            if let title = words[menu.title] { menu.title = title }
            for item in menu.items {
                if let title = words[item.title] { item.title = title }
                if let sub = item.submenu { walk(sub) }
            }
        }
        walk(menu)
    }
}
#endif
