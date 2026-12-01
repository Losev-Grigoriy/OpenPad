import SwiftUI
import AppKit
import Combine
import ServiceManagement
import UniformTypeIdentifiers

final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private(set) var window: NSWindow?
    private var windowTitleObserver: AnyCancellable?

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600),
                             styleMask: [.titled, .closable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.title = L("Настройки OpenPad")
            windowTitleObserver = Settings.shared.changed.sink { [weak w] old, new in
                if old.language != new.language { w?.title = L("Настройки OpenPad") }
            }
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: SettingsView())
            w.center()
            window = w
        }
        LauncherController.shared.hide(restoreFocus: false)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @ObservedObject var settings = Settings.shared
    @ObservedObject var vm = LauncherVM.shared

    var body: some View {
        TabView {
            GeneralTab(settings: settings)
                .tabItem { Label(L("Основные"), systemImage: "gearshape") }
            TriggersTab(settings: settings)
                .tabItem { Label(L("Вызов"), systemImage: "hand.point.up.left") }
            AppearanceTab(settings: settings)
                .tabItem { Label(L("Вид"), systemImage: "paintbrush") }
            AppsTab(settings: settings, vm: vm)
                .tabItem { Label(L("Приложения"), systemImage: "square.grid.3x3") }
            DataTab(vm: vm)
                .tabItem { Label(L("Данные"), systemImage: "externaldrive") }
            AboutTab()
                .tabItem { Label(L("О программе"), systemImage: "info.circle") }
        }
        .padding(12)
        .frame(width: 700, height: 600)
    }
}

struct GeneralTab: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Form {
            Section(L("Запуск")) {
                Toggle(L("Запускать при входе в систему"), isOn: $settings.p.launchAtLogin)
                TimelineView(.periodic(from: .now, by: 2)) { _ in
                    Text(L("Статус: %@", LoginItem.statusText))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle(L("Иконка в Dock (OpenPad будет виден как программа и в ⌘Tab)"), isOn: $settings.p.showDockIcon)
                Toggle(L("Иконка в строке меню"), isOn: $settings.p.showMenuBarIcon)
                if !settings.p.showDockIcon && !settings.p.showMenuBarIcon {
                    Label(L("Открыть OpenPad можно будет только сочетанием клавиш, жестом или углом."), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .font(.callout)
                }
                Picker(L("Меню по правому клику на иконке в Dock"), selection: $settings.p.dockMenuMode) {
                    ForEach(DockMenuMode.allCases) { Text($0.title).tag($0) }
                }
            }
            Section(L("Язык")) {
                Picker(L("Язык интерфейса"), selection: $settings.p.language) {
                    ForEach(AppLanguage.allCases) { Text($0.title).tag($0) }
                }
            }
            Section(L("Поведение")) {
                Toggle(L("Закрывать по клику на пустое место"), isOn: $settings.p.closeOnEmptyClick)
                Picker(L("При открытии показывать"), selection: $settings.p.returnPolicy) {
                    ForEach(ReturnPolicy.allCases) { Text($0.title).tag($0) }
                }
                if settings.p.returnPolicy == .afterDelay {
                    Stepper(L("Пауза: %@ с", "\(Int(settings.p.returnDelay))"), value: $settings.p.returnDelay, in: 5...3600, step: 5)
                }
                Picker(L("На каком экране открывать"), selection: $settings.p.screenChoice) {
                    ForEach(ScreenChoice.allCases) { Text($0.title).tag($0) }
                }
                Toggle(L("Удержание ⌥ Option — режим удаления (крестики на иконках)"), isOn: $settings.p.optionForEditMode)
            }
            Section(L("Подсказки")) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("• Перетащите иконку на другую — получится папка."))
                    Text(L("• ⌘ + клик или ⌘ + рамка — выделение нескольких приложений."))
                    Text(L("• Долгое нажатие на иконку — режим редактирования."))
                    Text(L("• ←↑→↓ — навигация, ↩ — открыть, ⌘←/⌘→ — страницы, Esc — закрыть."))
                    Text(L("• Перетащите иконку на Dock, чтобы закрепить приложение."))
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct LoginItemToggle: View {
    @State private var enabled = SMAppService.mainApp.status == .enabled
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(L("Запускать при входе в систему"), isOn: Binding(get: { enabled }, set: { v in
                do {
                    if v { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    error = nil
                } catch {
                    self.error = error.localizedDescription
                }
                enabled = SMAppService.mainApp.status == .enabled
                if SMAppService.mainApp.status == .requiresApproval {
                    error = L("Разрешите OpenPad в «Системные настройки → Основные → Объекты входа».")
                    SMAppService.openSystemSettingsLoginItems()
                }
            }))
            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
    }
}

struct TriggersTab: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Form {
            Section(L("Сочетание клавиш")) {
                Toggle(L("Глобальное сочетание клавиш"), isOn: $settings.p.hotkeyEnabled)
                HStack {
                    Text(L("Сочетание"))
                    Spacer()
                    HotKeyRecorder(combo: $settings.p.hotkey)
                }
                .disabled(!settings.p.hotkeyEnabled)
            }
            Section {
                Toggle(L("Открывать клавишей Launchpad (F4)"), isOn: $settings.p.launchpadKeyEnabled)
                Toggle(L("Также перехватывать обычную F4 (режим F1–F12)"), isOn: $settings.p.interceptPlainF4)
                    .disabled(!settings.p.launchpadKeyEnabled)
                Toggle(L("Перехватывать клавишу поиска 🔍 (F4 на новых Mac вместо Spotlight)"), isOn: $settings.p.interceptSearchKey)
                    .disabled(!settings.p.launchpadKeyEnabled)
                if settings.p.launchpadKeyEnabled { AccessibilityStatus() }
            } header: {
                Text(L("Клавиша F4"))
            }
            Section {
                Toggle(L("Сведение пальцев открывает, разведение — закрывает"), isOn: $settings.p.gestureEnabled)
                Picker(L("Количество пальцев"), selection: $settings.p.gestureFingers) {
                    Text("3").tag(3)
                    Text("4").tag(4)
                    Text("5").tag(5)
                }
                .pickerStyle(.segmented)
                .disabled(!settings.p.gestureEnabled)
                Toggle(L("Заменить системный жест (вместо «Программ» открывается OpenPad)"), isOn: $settings.p.replaceSystemGesture)
                    .disabled(!settings.p.gestureEnabled || settings.p.gestureFingers < 4)
                Text(L("Разведение пальцев на рабочем столе («Показать рабочий стол») продолжает работать как раньше."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !TrackpadGesture.shared.isAvailable {
                    Label(L("Мультитач-трекпад недоступен на этом Mac."), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            } header: {
                Text(L("Жест трекпада"))
            }
            Section(L("Активный угол")) {
                Picker(L("Угол экрана"), selection: $settings.p.hotCorner) {
                    ForEach(HotCorner.allCases) { Text($0.title).tag($0) }
                }
                if HotCornerMonitor.systemConflict(settings.p.hotCorner) {
                    Label(L("Этот угол уже занят системным «Активным углом». Освободите его в «Системные настройки → Рабочий стол и Dock → Активные углы»."),
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .font(.callout)
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct AccessibilityStatus: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.5)) { _ in
            let ok = AXIsProcessTrusted()
            HStack {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(ok ? .green : .orange)
                Text(ok ? L("Доступ выдан") : L("Нужен доступ: «Универсальный доступ» (в macOS 27 — «Управление устройствами»)"))
                    .font(.callout)
                Spacer()
                if !ok {
                    Button(L("Выдать…")) { Permissions.requestAccessibility() }
                }
            }
        }
    }
}

struct HotKeyRecorder: View {
    @Binding var combo: HotKeyCombo
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(recording ? L("Нажмите сочетание… (Esc — отмена)") : combo.display) {
            recording ? stop() : start()
        }
        .frame(minWidth: 140)
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        HotKeyManager.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil }
            let flags = e.modifierFlags.intersection([.command, .option, .control, .shift])
            let mods = HotKeyManager.carbonModifiers(flags)
            let isF = HotKeyManager.functionKeys[e.keyCode] != nil
            if mods == 0 && !isF { NSSound.beep(); return nil }
            combo = HotKeyCombo(keyCode: UInt32(e.keyCode), modifiers: mods,
                                display: HotKeyManager.displayString(keyCode: e.keyCode, flags: flags, chars: e.charactersIgnoringModifiers))
            stop()
            return nil
        }
    }

    private func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        recording = false
        HotKeyManager.shared.resume()
    }
}

struct AppearanceTab: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Form {
            Section(L("Сетка")) {
                Picker(L("Режим"), selection: $settings.p.layoutMode) {
                    ForEach(LayoutMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Stepper(L("Колонки: %@", "\(settings.p.columns)"), value: $settings.p.columns, in: 3...15)
                Stepper(L("Строки: %@", "\(settings.p.rows)"), value: $settings.p.rows, in: 2...15)
                Toggle(L("Переупорядочивать приложения при изменении сетки"), isOn: $settings.p.rearrangeOnGridChange)
                HStack {
                    Text(L("Размер иконок"))
                    Slider(value: $settings.p.iconScale, in: 0.6...1.4)
                    Text("\(Int(settings.p.iconScale * 100))%").monospacedDigit().frame(width: 44)
                }
                Toggle(L("Показывать названия"), isOn: $settings.p.showNames)
                HStack {
                    Text(L("Размер шрифта"))
                    Slider(value: $settings.p.labelFontSize, in: 9...18, step: 1)
                    Text("\(Int(settings.p.labelFontSize))").monospacedDigit().frame(width: 44)
                }
                .disabled(!settings.p.showNames)
            }
            Section(L("Фон")) {
                Picker(L("Фон"), selection: $settings.p.background) {
                    ForEach(BackgroundMode.allCases) { Text($0.title).tag($0) }
                }
                if settings.p.background == .wallpaper {
                    HStack {
                        Text(L("Размытие обоев"))
                        Slider(value: $settings.p.blurRadius, in: 0...80, step: 2)
                        Text("\(Int(settings.p.blurRadius))").monospacedDigit().frame(width: 44)
                    }
                }
                HStack {
                    Text(L("Затемнение"))
                    Slider(value: $settings.p.dim, in: 0...0.7)
                    Text("\(Int(settings.p.dim * 100))%").monospacedDigit().frame(width: 44)
                }
                Toggle(L("Полностью скрывать Dock, пока открыт OpenPad (иначе он выезжает при наведении)"), isOn: $settings.p.hideDock)
            }
        }
        .formStyle(.grouped)
    }
}

struct AppsTab: View {
    @ObservedObject var settings: Settings
    @ObservedObject var vm: LauncherVM

    var body: some View {
        Form {
            Section(L("Сортировка")) {
                Picker(L("Порядок"), selection: $settings.p.sortMode) {
                    ForEach(SortMode.allCases) { Text($0.title).tag($0) }
                }
                HStack {
                    Text(L("Упорядочить сейчас (один раз)"))
                    Spacer()
                    Menu(L("Выбрать правило")) {
                        Button(L("По имени")) { vm.reorganize(.name) }
                        Button(L("По дате установки")) { vm.reorganize(.dateAdded) }
                        Button(L("По последнему запуску")) { vm.reorganize(.lastOpened) }
                        Button(L("По частоте использования")) { vm.reorganize(.frequency) }
                        Button(L("По цвету иконки")) { vm.reorganize(.color) }
                        Divider()
                        Button(L("Расформировать все папки")) { vm.reorganize(.ungroup) }
                        Button(L("Папки в начало")) { vm.reorganize(.foldersFirst) }
                        Button(L("Папки в конец")) { vm.reorganize(.foldersLast) }
                    }
                    .fixedSize()
                }
                Toggle(L("Показывать скрытые приложения в поиске"), isOn: $settings.p.showHiddenInSearch)
            }
            Section(L("Скрытые приложения")) {
                let hidden = vm.store.data.hidden.compactMap { vm.app($0) }
                if hidden.isEmpty {
                    Text(L("Нет скрытых приложений")).foregroundStyle(.secondary)
                } else {
                    ForEach(hidden) { a in
                        HStack {
                            Image(nsImage: IconCache.shared.icon(for: a)).resizable().frame(width: 22, height: 22)
                            Text(vm.displayName(a.id))
                            Spacer()
                            Button(L("Показать")) { vm.unhide(a.id) }
                        }
                    }
                }
            }
            Section(L("Где искать приложения")) {
                ForEach(AppCatalog.defaultRoots, id: \.self) { r in
                    Label(r, systemImage: "folder").foregroundStyle(.secondary)
                }
                ForEach(settings.p.extraSources, id: \.self) { s in
                    HStack {
                        Label(s, systemImage: "folder.badge.plus")
                        Spacer()
                        Button(role: .destructive) {
                            settings.p.extraSources.removeAll { $0 == s }
                        } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                Button(L("Добавить папку…")) {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.allowsMultipleSelection = true
                    panel.prompt = L("Добавить")
                    if panel.runModal() == .OK {
                        for u in panel.urls where !settings.p.extraSources.contains(u.path) {
                            settings.p.extraSources.append(u.path)
                        }
                    }
                }
                Text(L("Например, папка на внешнем диске или приложения виртуальной машины."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct DataTab: View {
    @ObservedObject var vm: LauncherVM
    @State private var status: String?

    var body: some View {
        Form {
            Section(L("Перенос из системного Launchpad")) {
                let path = LayoutStore.launchpadDBPath()
                Text(path != nil ? L("Найдена база Launchpad: страницы, порядок и папки можно перенести.") :
                        L("База Launchpad на этом Mac не найдена. Можно выбрать файл вручную (например, со старого Mac)."))
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button(L("Импортировать раскладку Launchpad")) {
                        if let p = path { runImport(p) }
                    }
                    .disabled(path == nil)
                    Button(L("Выбрать файл базы…")) {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = true
                        panel.showsHiddenFiles = true
                        if panel.runModal() == .OK, let u = panel.url { runImport(u.path) }
                    }
                }
            }
            Section(L("Резервная копия раскладки")) {
                HStack {
                    Button(L("Экспортировать…")) { exportLayout() }
                    Button(L("Импортировать…")) { importLayout() }
                }
                Text(L("Файл содержит страницы, папки, псевдонимы и скрытые приложения. Подходит для переноса на новый Mac."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(L("Сброс")) {
                Button(L("Сбросить раскладку по умолчанию…"), role: .destructive) {
                    let a = NSAlert()
                    a.messageText = L("Сбросить раскладку?")
                    a.informativeText = L("Все папки и ручной порядок будут удалены. Скрытые приложения и псевдонимы сохранятся.")
                    a.addButton(withTitle: L("Сбросить"))
                    a.addButton(withTitle: L("Отмена"))
                    if a.runModal() == .alertFirstButtonReturn {
                        vm.store.reset()
                        vm.catalogChanged()
                        status = L("Раскладка сброшена.")
                    }
                }
                Button(L("Показать папку с данными")) {
                    try? FileManager.default.createDirectory(at: LayoutStore.dataDir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(LayoutStore.dataDir)
                }
            }
            Section(L("Права доступа")) {
                Button(L("Открыть «Полный доступ к диску» (для полного удаления приложений)")) {
                    Permissions.openPane("Privacy_AllFiles")
                }
                Button(L("Открыть «Универсальный доступ» (для F4)")) { Permissions.requestAccessibility() }
            }
            if let status {
                Section { Text(status).foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
    }

    private func runImport(_ path: String) {
        if let err = vm.importLaunchpad(path: path) {
            status = L("Ошибка импорта: %@", err)
        } else {
            status = L("Раскладка Launchpad импортирована.")
        }
    }

    private func exportLayout() {
        let panel = NSSavePanel()
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        panel.nameFieldStringValue = L("OpenPad-раскладка") + "-\(df.string(from: Date())).json"
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let u = panel.url {
            do {
                try vm.store.exportBackup(to: u)
                status = L("Сохранено: %@", u.lastPathComponent)
            } catch {
                status = L("Ошибка: %@", error.localizedDescription)
            }
        }
    }

    private func importLayout() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let u = panel.url {
            do {
                try vm.store.importBackup(from: u, apps: vm.catalog.apps, perPage: vm.perPage)
                vm.rebuild()
                status = L("Раскладка восстановлена.")
            } catch {
                status = L("Ошибка: %@", error.localizedDescription)
            }
        }
    }
}

struct AboutTab: View {
    @ObservedObject var settings = Settings.shared

    private var lastCheckText: String {
        guard settings.p.lastUpdateCheck > 0 else { return L("ещё не было") }
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.locale = Locale(identifier: Loc.isEnglish ? "en_US" : "ru_RU")
        return f.string(from: Date(timeIntervalSince1970: settings.p.lastUpdateCheck))
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("OpenPad").font(.system(size: 26, weight: .bold))
            Text(L("Версия %@", Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"))
                .foregroundStyle(.secondary)
            Text(L("Бесплатная замена Launchpad для macOS.\nВсе функции открыты, без лицензий и ограничений."))
                .multilineTextAlignment(.center)
            Text(L("Данные (раскладка, папки, настройки) хранятся только на этом Mac.\nРаз в день OpenPad проверяет на GitHub, вышла ли новая версия (можно выключить)."))
                .multilineTextAlignment(.center)
                .font(.callout)
                .foregroundStyle(.secondary)
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(L("Проверять обновления автоматически"), isOn: $settings.p.checkUpdates)
                    HStack {
                        Text(L("Последняя проверка: %@", lastCheckText))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(L("Проверить сейчас")) { Updater.shared.check(manual: true) }
                    }
                }
                .padding(4)
            } label: {
                Text(L("Обновления"))
            }
            .frame(width: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
