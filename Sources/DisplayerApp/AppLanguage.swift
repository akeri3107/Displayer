import DisplayAppCore
import InputConfiguration
import SwiftUI

enum AppLanguage: String, CaseIterable {
    case korean = "ko"
    case english = "en"

    static let preference = "interfaceLanguage"

    var locale: Locale { Locale(identifier: rawValue) }

    func title(_ key: String) -> String {
        guard let url = Bundle.main.url(forResource: rawValue, withExtension: "lproj"),
              let bundle = Bundle(url: url) else { return key }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }
}

@Observable @MainActor
final class InterfacePreferences {
    static let shared = InterfacePreferences()
    var language: AppLanguage {
        didSet {
            if !readOnly { UserDefaults.standard.set(language.rawValue, forKey: AppLanguage.preference) }
        }
    }
    private let readOnly = ProcessInfo.processInfo.environment["DISPLAYER_DISABLE_WRITES"] == "1"

    private init() {
        language = UserDefaults.standard.string(forKey: AppLanguage.preference).flatMap(AppLanguage.init(rawValue:)) ?? .korean
    }
}

struct AppLocale: ViewModifier {

    func body(content: Content) -> some View {
        content.environment(\.locale, InterfacePreferences.shared.language.locale)
    }
}

extension DisplayCoordinator {
    func monitorTitle(for display: ConnectedDisplay) -> String {
        if let key = display.key { return monitorTitle(for: key) }
        return display.name == "외부 디스플레이" ? InterfacePreferences.shared.language.title(display.name) : display.name
    }

    func monitorTitle(for key: DisplayKey) -> String {
        let name = monitorName(for: key)
        guard appSettings.preferences(for: key).name.isEmpty,
              name == "저장된 모니터" || name == "외부 디스플레이" else { return name }
        return InterfacePreferences.shared.language.title(name)
    }
}
