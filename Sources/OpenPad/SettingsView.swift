import SwiftUI
import AppKit
import ServiceManagement
import UniformTypeIdentifiers

final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private(set) var window: NSWindow?

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600),
                             styleMask: [.titled, .closable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.title = "Настройки OpenPad"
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
                .tabItem { Label("Основные", systemImage: "gearshape") }
            TriggersTab(settings: settings)
                .tabItem { Label("Вызов", systemImage: "hand.point.up.left") }
            AppearanceTab(settings: settings)
                .tabItem { Label("Вид", systemImage: "paintbrush") }
            AppsTab(settings: settings, vm: vm)
                .tabItem { Label("Приложения", systemImage: "square.grid.3x3") }
            DataTab(vm: vm)
                .tabItem { Label("Данные", systemImage: "externaldrive") }
            AboutTab()
                .tabItem { Label("О программе", systemImage: "info.circle") }
        }
        .padding(12)
        .frame(width: 700, height: 600)
    }
}

struct GeneralTab: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Form {
            Section("Запуск") {
                Toggle("Запускать при входе в систему", isOn: $settings.p.launchAtLogin)
                TimelineView(.periodic(from: .now, by: 2)) { _ in
                    Text("Статус: \(LoginItem.statusText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Иконка в Dock (OpenPad будет виден как программа и в ⌘Tab)", isOn: $settings.p.showDockIcon)
                Toggle("Иконка в строке меню", isOn: $settings.p.showMenuBarIcon)
                if !settings.p.showDockIcon && !settings.p.showMenuBarIcon {
                    Label("Открыть OpenPad можно будет только сочетанием клавиш, жестом или углом.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .font(.callout)
                }
                Picker("Меню по правому клику на иконке в Dock", selection: $settings.p.dockMenuMode) {
                    ForEach(DockMenuMode.allCases) { Text($0.title).tag($0) }
                }
            }
            Section("Поведение") {
                Toggle("Закрывать по клику на пустое место", isOn: $settings.p.closeOnEmptyClick)
                Picker("При открытии показывать", selection: $settings.p.returnPolicy) {
                    ForEach(ReturnPolicy.allCases) { Text($0.title).tag($0) }
                }
                if settings.p.returnPolicy == .afterDelay {
                    Stepper("Пауза: \(Int(settings.p.returnDelay)) с", value: $settings.p.returnDelay, in: 5...3600, step: 5)
                }
                Picker("На каком экране открывать", selection: $settings.p.screenChoice) {
                    ForEach(ScreenChoice.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Удержание ⌥ Option — режим удаления (крестики на иконках)", isOn: $settings.p.optionForEditMode)
            }
            Section("Подсказки") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("• Перетащите иконку на другую — получится папка.")
                    Text("• ⌘ + клик или ⌘ + рамка — выделение нескольких приложений.")
                    Text("• Долгое нажатие на иконку — режим редактирования.")
                    Text("• ←↑→↓ — навигация, ↩ — открыть, ⌘←/⌘→ — страницы, Esc — закрыть.")
                    Text("• Перетащите иконку на Dock, чтобы закрепить приложение.")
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
            Toggle("Запускать при входе в систему", isOn: Binding(get: { enabled }, set: { v in
                do {
                    if v { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    error = nil
                } catch {
                    self.error = error.localizedDescription
                }
                enabled = SMAppService.mainApp.status == .enabled
                if SMAppService.mainApp.status == .requiresApproval {
                    error = "Разрешите OpenPad в «Системные настройки → Основные → Объекты входа»."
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
            Section("Сочетание клавиш") {
                Toggle("Глобальное сочетание клавиш", isOn: $settings.p.hotkeyEnabled)
                HStack {
                    Text("Сочетание")
                    Spacer()
                    HotKeyRecorder(combo: $settings.p.hotkey)
                }
                .disabled(!settings.p.hotkeyEnabled)
            }
            Section {
                Toggle("Открывать клавишей Launchpad (F4)", isOn: $settings.p.launchpadKeyEnabled)
                Toggle("Также перехватывать обычную F4 (режим F1–F12)", isOn: $settings.p.interceptPlainF4)
                    .disabled(!settings.p.launchpadKeyEnabled)
                Toggle("Перехватывать клавишу поиска 🔍 (F4 на новых Mac вместо Spotlight)", isOn: $settings.p.interceptSearchKey)
                    .disabled(!settings.p.launchpadKeyEnabled)
                if settings.p.launchpadKeyEnabled { AccessibilityStatus() }
            } header: {
                Text("Клавиша F4")
            }
            Section {
                Toggle("Сведение пальцев открывает, разведение — закрывает", isOn: $settings.p.gestureEnabled)
                Picker("Количество пальцев", selection: $settings.p.gestureFingers) {
                    Text("3").tag(3)
                    Text("4").tag(4)
                    Text("5").tag(5)
                }
                .pickerStyle(.segmented)
                .disabled(!settings.p.gestureEnabled)
                Toggle("Заменить системный жест (вместо «Программ» открывается OpenPad)", isOn: $settings.p.replaceSystemGesture)
                    .disabled(!settings.p.gestureEnabled || settings.p.gestureFingers < 4)
                Text("Разведение пальцев на рабочем столе («Показать рабочий стол») продолжает работать как раньше.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !TrackpadGesture.shared.isAvailable {
                    Label("Мультитач-трекпад недоступен на этом Mac.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Жест трекпада")
            }
            Section("Активный угол") {
                Picker("Угол экрана", selection: $settings.p.hotCorner) {
                    ForEach(HotCorner.allCases) { Text($0.title).tag($0) }
                }
                if HotCornerMonitor.systemConflict(settings.p.hotCorner) {
                    Label("Этот угол уже занят системным «Активным углом». Освободите его в «Системные настройки → Рабочий стол и Dock → Активные углы».",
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
                Text(ok ? "Доступ выдан" : "Нужен доступ: «Универсальный доступ» (в macOS 27 — «Управление устройствами»)")
                    .font(.callout)
                Spacer()
                if !ok {
                    Button("Выдать…") { Permissions.requestAccessibility() }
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
        Button(recording ? "Нажмите сочетание… (Esc — отмена)" : combo.display) {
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
            Section("Сетка") {
                Picker("Режим", selection: $settings.p.layoutMode) {
                    ForEach(LayoutMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Stepper("Колонки: \(settings.p.columns)", value: $settings.p.columns, in: 3...15)
                Stepper("Строки: \(settings.p.rows)", value: $settings.p.rows, in: 2...15)
                Toggle("Переупорядочивать приложения при изменении сетки", isOn: $settings.p.rearrangeOnGridChange)
                HStack {
                    Text("Размер иконок")
                    Slider(value: $settings.p.iconScale, in: 0.6...1.4)
                    Text("\(Int(settings.p.iconScale * 100))%").monospacedDigit().frame(width: 44)
                }
                Toggle("Показывать названия", isOn: $settings.p.showNames)
                HStack {
                    Text("Размер шрифта")
                    Slider(value: $settings.p.labelFontSize, in: 9...18, step: 1)
                    Text("\(Int(settings.p.labelFontSize))").monospacedDigit().frame(width: 44)
                }
                .disabled(!settings.p.showNames)
            }
            Section("Фон") {
                Picker("Фон", selection: $settings.p.background) {
                    ForEach(BackgroundMode.allCases) { Text($0.title).tag($0) }
                }
                if settings.p.background == .wallpaper {
                    HStack {
                        Text("Размытие обоев")
                        Slider(value: $settings.p.blurRadius, in: 0...80, step: 2)
                        Text("\(Int(settings.p.blurRadius))").monospacedDigit().frame(width: 44)
                    }
                }
                HStack {
                    Text("Затемнение")
                    Slider(value: $settings.p.dim, in: 0...0.7)
                    Text("\(Int(settings.p.dim * 100))%").monospacedDigit().frame(width: 44)
                }
                Toggle("Полностью скрывать Dock, пока открыт OpenPad (иначе он выезжает при наведении)", isOn: $settings.p.hideDock)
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
            Section("Сортировка") {
                Picker("Порядок", selection: $settings.p.sortMode) {
                    ForEach(SortMode.allCases) { Text($0.title).tag($0) }
                }
                HStack {
                    Text("Упорядочить сейчас (один раз)")
                    Spacer()
                    Menu("Выбрать правило") {
                        Button("По имени") { vm.reorganize(.name) }
                        Button("По дате установки") { vm.reorganize(.dateAdded) }
                        Button("По последнему запуску") { vm.reorganize(.lastOpened) }
                        Button("По частоте использования") { vm.reorganize(.frequency) }
                        Button("По цвету иконки") { vm.reorganize(.color) }
                        Divider()
                        Button("Расформировать все папки") { vm.reorganize(.ungroup) }
                        Button("Папки в начало") { vm.reorganize(.foldersFirst) }
                        Button("Папки в конец") { vm.reorganize(.foldersLast) }
                    }
                    .fixedSize()
                }
                Toggle("Показывать скрытые приложения в поиске", isOn: $settings.p.showHiddenInSearch)
            }
            Section("Скрытые приложения") {
                let hidden = vm.store.data.hidden.compactMap { vm.app($0) }
                if hidden.isEmpty {
                    Text("Нет скрытых приложений").foregroundStyle(.secondary)
                } else {
                    ForEach(hidden) { a in
                        HStack {
                            Image(nsImage: IconCache.shared.icon(for: a)).resizable().frame(width: 22, height: 22)
                            Text(vm.displayName(a.id))
                            Spacer()
                            Button("Показать") { vm.unhide(a.id) }
                        }
                    }
                }
            }
            Section("Где искать приложения") {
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
                Button("Добавить папку…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.allowsMultipleSelection = true
                    panel.prompt = "Добавить"
                    if panel.runModal() == .OK {
                        for u in panel.urls where !settings.p.extraSources.contains(u.path) {
                            settings.p.extraSources.append(u.path)
                        }
                    }
                }
                Text("Например, папка на внешнем диске или приложения виртуальной машины.")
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
            Section("Перенос из системного Launchpad") {
                let path = LayoutStore.launchpadDBPath()
                Text(path != nil ? "Найдена база Launchpad: страницы, порядок и папки можно перенести." :
                        "База Launchpad на этом Mac не найдена. Можно выбрать файл вручную (например, со старого Mac).")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Импортировать раскладку Launchpad") {
                        if let p = path { runImport(p) }
                    }
                    .disabled(path == nil)
                    Button("Выбрать файл базы…") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = true
                        panel.showsHiddenFiles = true
                        if panel.runModal() == .OK, let u = panel.url { runImport(u.path) }
                    }
                }
            }
            Section("Резервная копия раскладки") {
                HStack {
                    Button("Экспортировать…") { exportLayout() }
                    Button("Импортировать…") { importLayout() }
                }
                Text("Файл содержит страницы, папки, псевдонимы и скрытые приложения. Подходит для переноса на новый Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Сброс") {
                Button("Сбросить раскладку по умолчанию…", role: .destructive) {
                    let a = NSAlert()
                    a.messageText = "Сбросить раскладку?"
                    a.informativeText = "Все папки и ручной порядок будут удалены. Скрытые приложения и псевдонимы сохранятся."
                    a.addButton(withTitle: "Сбросить")
                    a.addButton(withTitle: "Отмена")
                    if a.runModal() == .alertFirstButtonReturn {
                        vm.store.reset()
                        vm.catalogChanged()
                        status = "Раскладка сброшена."
                    }
                }
                Button("Показать папку с данными") {
                    try? FileManager.default.createDirectory(at: LayoutStore.dataDir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(LayoutStore.dataDir)
                }
            }
            Section("Права доступа") {
                Button("Открыть «Полный доступ к диску» (для полного удаления приложений)") {
                    Permissions.openPane("Privacy_AllFiles")
                }
                Button("Открыть «Универсальный доступ» (для F4)") { Permissions.requestAccessibility() }
            }
            if let status {
                Section { Text(status).foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
    }

    private func runImport(_ path: String) {
        if let err = vm.importLaunchpad(path: path) {
            status = "Ошибка импорта: \(err)"
        } else {
            status = "Раскладка Launchpad импортирована."
        }
    }

    private func exportLayout() {
        let panel = NSSavePanel()
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        panel.nameFieldStringValue = "OpenPad-раскладка-\(df.string(from: Date())).json"
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let u = panel.url {
            do {
                try vm.store.exportBackup(to: u)
                status = "Сохранено: \(u.lastPathComponent)"
            } catch {
                status = "Ошибка: \(error.localizedDescription)"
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
                status = "Раскладка восстановлена."
            } catch {
                status = "Ошибка: \(error.localizedDescription)"
            }
        }
    }
}

struct AboutTab: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("OpenPad").font(.system(size: 26, weight: .bold))
            Text("Версия \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")")
                .foregroundStyle(.secondary)
            Text("Бесплатная замена Launchpad для macOS.\nВсе функции открыты, без лицензий и ограничений.")
                .multilineTextAlignment(.center)
            Text("Данные (раскладка, папки, настройки) хранятся только на этом Mac.\nПрограмма ничего не отправляет в интернет.")
                .multilineTextAlignment(.center)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
