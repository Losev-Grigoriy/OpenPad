import Foundation
import Combine
import Carbon

enum LayoutMode: String, Codable, CaseIterable, Identifiable {
    case paged, scroll
    var id: String { rawValue }
    var title: String { self == .paged ? L("Страницы") : L("Прокрутка") }
}

enum BackgroundMode: String, Codable, CaseIterable, Identifiable {
    case wallpaper, glass, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .wallpaper: return L("Размытые обои")
        case .glass: return L("Стекло")
        case .dark: return L("Тёмный")
        }
    }
}

enum ReturnPolicy: String, Codable, CaseIterable, Identifiable {
    case lastPosition, firstPage, afterDelay
    var id: String { rawValue }
    var title: String {
        switch self {
        case .lastPosition: return L("Там, где закрыли")
        case .firstPage: return L("Всегда первую страницу")
        case .afterDelay: return L("Первую страницу после паузы")
        }
    }
}

enum ScreenChoice: String, Codable, CaseIterable, Identifiable {
    case withMouse, active, main
    var id: String { rawValue }
    var title: String {
        switch self {
        case .withMouse: return L("Экран с курсором")
        case .active: return L("Активный экран")
        case .main: return L("Основной экран")
        }
    }
}

enum HotCorner: String, Codable, CaseIterable, Identifiable {
    case none, topLeft, topRight, bottomLeft, bottomRight
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return L("Выключено")
        case .topLeft: return L("Левый верхний")
        case .topRight: return L("Правый верхний")
        case .bottomLeft: return L("Левый нижний")
        case .bottomRight: return L("Правый нижний")
        }
    }
    var systemKey: String? {
        switch self {
        case .none: return nil
        case .topLeft: return "wvous-tl-corner"
        case .topRight: return "wvous-tr-corner"
        case .bottomLeft: return "wvous-bl-corner"
        case .bottomRight: return "wvous-br-corner"
        }
    }
}

enum SortMode: String, Codable, CaseIterable, Identifiable {
    case manual, name, dateAdded, lastOpened, frequency
    var id: String { rawValue }
    var title: String {
        switch self {
        case .manual: return L("Вручную")
        case .name: return L("По имени")
        case .dateAdded: return L("По дате установки")
        case .lastOpened: return L("По последнему запуску")
        case .frequency: return L("По частоте использования")
        }
    }
}

enum DockMenuMode: String, Codable, CaseIterable, Identifiable {
    case recent, all
    var id: String { rawValue }
    var title: String { self == .recent ? L("Недавние приложения") : L("Все приложения по алфавиту") }
}

struct HotKeyCombo: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var display: String

    static let defaultCombo = HotKeyCombo(keyCode: 49,
                                          modifiers: UInt32(controlKey | optionKey),
                                          display: "⌃⌥Space")
}

struct Prefs: Codable, Equatable {
    var columns = 7
    var rows = 5
    var layoutMode: LayoutMode = .paged
    var iconScale: Double = 1.0
    var showNames = true
    var labelFontSize: Double = 12
    var background: BackgroundMode = .wallpaper
    var blurRadius: Double = 30
    var dim: Double = 0.22
    var hideDock = false
    var screenChoice: ScreenChoice = .withMouse

    var closeOnEmptyClick = true
    var returnPolicy: ReturnPolicy = .lastPosition
    var returnDelay: Double = 60
    var sortMode: SortMode = .manual
    var showHiddenInSearch = false
    var optionForEditMode = true
    var rearrangeOnGridChange = false

    var showDockIcon = false
    var launchAtLogin = true
    var showMenuBarIcon = true
    var dockMenuMode: DockMenuMode = .recent

    var hotkeyEnabled = true
    var hotkey: HotKeyCombo = .defaultCombo
    var launchpadKeyEnabled = false
    var interceptPlainF4 = true
    var interceptSearchKey = false
    var gestureEnabled = true
    var gestureFingers = 4
    var replaceSystemGesture = true
    var hotCorner: HotCorner = .none

    var extraSources: [String] = []

    var language: AppLanguage = .system
    var checkUpdates = true
    var skippedVersion = ""
    var lastUpdateCheck: Double = 0

    var onboarded = false
    var prefsVersion = 0

    var perPage: Int { max(1, columns * rows) }
}

final class Settings: ObservableObject {
    static let shared = Settings()

    @Published var p: Prefs {
        didSet {
            guard p != oldValue else { return }
            Loc.lang = p.language
            save()
            changed.send((oldValue, p))
        }
    }

    let changed = PassthroughSubject<(Prefs, Prefs), Never>()

    private init() {
        var loaded = Settings.load()
        if loaded.prefsVersion < 2 {
            loaded.showDockIcon = false
            loaded.prefsVersion = 2
        }
        if loaded.prefsVersion < 3 {
            loaded.gestureEnabled = true
            loaded.gestureFingers = 4
            loaded.replaceSystemGesture = true
            loaded.prefsVersion = 3
        }
        if loaded.prefsVersion < 4 {
            loaded.launchAtLogin = true
            loaded.prefsVersion = 4
        }
        p = loaded
        Loc.lang = loaded.language
        save()
    }

    private static let key = "OpenPadPrefs"

    private static func load() -> Prefs {
        let def = Prefs()
        guard let data = UserDefaults.standard.data(forKey: key),
              let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let defData = try? JSONEncoder().encode(def),
              var dict = try? JSONSerialization.jsonObject(with: defData) as? [String: Any]
        else { return def }
        for (k, v) in saved { dict[k] = v }
        if let merged = try? JSONSerialization.data(withJSONObject: dict),
           let p = try? JSONDecoder().decode(Prefs.self, from: merged) {
            return p
        }
        return def
    }

    private func save() {
        if let data = try? JSONEncoder().encode(p) {
            UserDefaults.standard.set(data, forKey: Settings.key)
        }
    }
}
