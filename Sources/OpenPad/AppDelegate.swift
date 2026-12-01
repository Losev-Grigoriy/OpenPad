import AppKit
import Combine
import Carbon

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var cancellables = Set<AnyCancellable>()
    private var launchedAsLoginItem = false
    private var noNapActivity: NSObjectProtocol?

    func applicationWillFinishLaunching(_ notification: Notification) {
        if let ev = NSAppleEventManager.shared().currentAppleEvent,
           ev.eventID == AEEventID(kAEOpenApplication),
           ev.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem) {
            launchedAsLoginItem = true
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        noNapActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "OpenPad должен мгновенно открываться по жесту и клавишам")
        let s = Settings.shared
        NSApp.setActivationPolicy(s.p.showDockIcon ? .regular : .accessory)

        LayoutStore.shared.load()
        LauncherController.shared.setup()
        AppCatalog.shared.onChange = { LauncherVM.shared.catalogChanged() }

        updateStatusItem()
        applyTriggers()
        LoginItem.apply(s.p.launchAtLogin)

        if !AXIsProcessTrusted() && !UserDefaults.standard.bool(forKey: "OpenPadAskedAX") {
            UserDefaults.standard.set(true, forKey: "OpenPadAskedAX")
            Permissions.requestAccessibility()
        }
        GestureBlocker.shared.start()
        TrackpadGesture.shared.onSwipe = { dir in
            let vm = LauncherVM.shared
            guard LauncherController.shared.isVisible, vm.openFolder == nil, !vm.isSearching, vm.isPaged else { return }
            vm.goTo(vm.page + dir)
        }
        s.changed
            .receive(on: DispatchQueue.main)
            .sink { [weak self] old, new in self?.apply(old: old, new: new) }
            .store(in: &cancellables)

        let wnc = NSWorkspace.shared.notificationCenter
        wnc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            TrackpadGesture.shared.restart()
        }
        wnc.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { _ in
            TrackpadGesture.shared.restart()
        }
        NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { _ in
            IconCache.shared.clear()
            LauncherVM.shared.objectWillChange.send()
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
                                                            object: nil, queue: .main) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                IconCache.shared.clear()
                LauncherVM.shared.objectWillChange.send()
            }
        }

        AppCatalog.shared.scan { [weak self] in self?.afterFirstScan() }
        Updater.shared.start()
    }

    private var didFirstScan = false

    private func afterFirstScan() {
        guard !didFirstScan else { return }
        didFirstScan = true
        LauncherVM.shared.catalogChanged()
        let s = Settings.shared
        if CommandLine.arguments.contains("--demo") {
            LauncherController.shared.show()
            return
        }
        if !s.p.onboarded {
            s.p.onboarded = true
            if let db = LayoutStore.launchpadDBPath() {
                NSApp.activate(ignoringOtherApps: true)
                let a = NSAlert()
                a.messageText = L("Добро пожаловать в OpenPad")
                a.informativeText = L("Найдена раскладка старого Launchpad. Перенести страницы и папки?")
                a.addButton(withTitle: L("Перенести"))
                a.addButton(withTitle: L("Начать заново"))
                if a.runModal() == .alertFirstButtonReturn {
                    if let err = LauncherVM.shared.importLaunchpad(path: db) {
                        let e = NSAlert()
                        e.messageText = L("Не удалось импортировать")
                        e.informativeText = err
                        e.runModal()
                    }
                }
            }
            LauncherController.shared.show()
            LauncherVM.shared.showToast(L("Открыть: %@ · Настройки: ⌘,", s.p.hotkey.display))
        } else if !launchedAsLoginItem && !CommandLine.arguments.contains("--login")
                    && ProcessInfo.processInfo.systemUptime > 120 {
            LauncherController.shared.show()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if SettingsWindowController.shared.isVisible && NSApp.keyWindow === SettingsWindowController.shared.window {
            return true
        }
        LauncherController.shared.toggle()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        LayoutStore.shared.saveNow()
    }

    private func applyTriggers() {
        let p = Settings.shared.p
        HotKeyManager.shared.action = { LauncherController.shared.toggle() }
        HotKeyManager.shared.register(p.hotkeyEnabled ? p.hotkey : nil)

        KeyTap.shared.action = { LauncherController.shared.toggle() }
        var codes: Set<Int64> = [131]
        if p.interceptPlainF4 { codes.insert(118) }
        if p.interceptSearchKey { codes.insert(177) }
        KeyTap.shared.configure(enabled: p.launchpadKeyEnabled, codes: codes)

        HotCornerMonitor.shared.action = { LauncherController.shared.toggle() }
        HotCornerMonitor.shared.update(p.hotCorner)

        TrackpadGesture.shared.fingers = p.gestureFingers
        TrackpadGesture.shared.setEnabled(p.gestureEnabled)
        let replace = p.gestureEnabled && p.replaceSystemGesture && p.gestureFingers >= 4
        SystemGesture.shared.apply(replace: replace, fingers: p.gestureFingers)
        TrackpadGesture.shared.spreadWhileHiddenEnabled = SystemGesture.shared.systemShowDesktopWasOn
        TrackpadGesture.shared.onSpreadWhileHidden = { SystemGesture.shared.showDesktop() }
        Log.write("Запуск: жест \(p.gestureEnabled ? "вкл" : "выкл"), пальцев \(p.gestureFingers), замена системного \(replace ? "да" : "нет"), мультитач \(TrackpadGesture.shared.isAvailable ? "доступен" : "недоступен")")
    }

    private func apply(old: Prefs, new: Prefs) {
        let vm = LauncherVM.shared
        if old.showDockIcon != new.showDockIcon {
            NSApp.setActivationPolicy(new.showDockIcon ? .regular : .accessory)
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                SettingsWindowController.shared.window?.makeKeyAndOrderFront(nil)
            }
        }
        if old.showMenuBarIcon != new.showMenuBarIcon { updateStatusItem() }
        if old.launchAtLogin != new.launchAtLogin { LoginItem.apply(new.launchAtLogin) }
        if old.hotkey != new.hotkey || old.hotkeyEnabled != new.hotkeyEnabled
            || old.launchpadKeyEnabled != new.launchpadKeyEnabled || old.interceptPlainF4 != new.interceptPlainF4
            || old.interceptSearchKey != new.interceptSearchKey || old.hotCorner != new.hotCorner
            || old.gestureEnabled != new.gestureEnabled || old.gestureFingers != new.gestureFingers
            || old.replaceSystemGesture != new.replaceSystemGesture {
            applyTriggers()
        }
        if old.language != new.language {
            buildMainMenu()
            vm.objectWillChange.send()
        }
        if old.extraSources != new.extraSources { AppCatalog.shared.scan() }
        if old.columns != new.columns || old.rows != new.rows {
            if new.rearrangeOnGridChange {
                LayoutStore.shared.setPages(fromFlat: LayoutStore.shared.data.pages.flatMap { $0 }, perPage: new.perPage)
            } else {
                LayoutStore.shared.normalize(perPage: new.perPage)
            }
            vm.page = 0
            vm.rebuild()
        }
        if old.layoutMode != new.layoutMode || old.sortMode != new.sortMode || old.showHiddenInSearch != new.showHiddenInSearch {
            vm.page = 0
            vm.scrollY = 0
            vm.rebuild()
        }
    }

    private func updateStatusItem() {
        if Settings.shared.p.showMenuBarIcon {
            guard statusItem == nil else { return }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: "square.grid.3x3.fill", accessibilityDescription: "OpenPad")
            item.button?.target = self
            item.button?.action = #selector(statusClicked(_:))
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            statusItem = item
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    @objc private func statusClicked(_ sender: Any?) {
        guard let e = NSApp.currentEvent else { return }
        if e.type == .rightMouseUp || e.modifierFlags.contains(.control) {
            let menu = NSMenu()
            menu.addItem(item(L("Открыть OpenPad"), #selector(toggleLauncher)))
            menu.addItem(item(L("Настройки…"), #selector(openSettings)))
            menu.addItem(item(L("Проверить обновления…"), #selector(checkUpdates)))
            menu.addItem(.separator())
            menu.addItem(item(L("Перезапустить"), #selector(restartApp)))
            menu.addItem(item(L("Выйти"), #selector(quitApp)))
            statusItem?.menu = menu
            statusItem?.button?.performClick(nil)
            statusItem?.menu = nil
        } else {
            LauncherController.shared.toggle()
        }
    }

    private func item(_ title: String, _ sel: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = self
        return i
    }

    @objc func toggleLauncher() { LauncherController.shared.toggle() }
    @objc func openSettings() { SettingsWindowController.shared.show() }
    @objc func restartApp() { LauncherVM.shared.restart() }
    @objc func quitApp() { NSApp.terminate(nil) }
    @objc func checkUpdates() { Updater.shared.check(manual: true) }

    @objc private func launchFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let a = AppCatalog.shared.apps[id] else { return }
        LayoutStore.shared.recordLaunch(id)
        NSWorkspace.shared.openApplication(at: a.url, configuration: NSWorkspace.OpenConfiguration())
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let vm = LauncherVM.shared
        let menu = NSMenu()
        func appItem(_ a: AppInfo) -> NSMenuItem {
            let it = NSMenuItem(title: vm.displayName(a.id), action: #selector(launchFromMenu(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = a.id
            it.image = IconCache.shared.small(for: a)
            return it
        }
        let recentMode = Settings.shared.p.dockMenuMode == .recent
        if recentMode {
            let recent = vm.dockMenuApps(recent: true)
            if recent.isEmpty {
                let none = NSMenuItem(title: L("Нет недавних приложений"), action: nil, keyEquivalent: "")
                none.isEnabled = false
                menu.addItem(none)
            }
            recent.forEach { menu.addItem(appItem($0)) }
            menu.addItem(.separator())
            let allItem = NSMenuItem(title: L("Все приложения"), action: nil, keyEquivalent: "")
            let sub = NSMenu()
            vm.dockMenuApps(recent: false).forEach { sub.addItem(appItem($0)) }
            allItem.submenu = sub
            menu.addItem(allItem)
        } else {
            vm.dockMenuApps(recent: false).forEach { menu.addItem(appItem($0)) }
        }
        menu.addItem(.separator())
        menu.addItem(item(L("Настройки…"), #selector(openSettings)))
        return menu
    }

    private func buildMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L("О программе OpenPad"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(item(L("Настройки…"), #selector(openSettings), key: ","))
        appMenu.addItem(item(L("Проверить обновления…"), #selector(checkUpdates)))
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("Скрыть OpenPad"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: L("Выйти из OpenPad"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: L("Правка"))
        edit.addItem(withTitle: L("Отменить"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: L("Повторить"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: L("Вырезать"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("Копировать"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("Вставить"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("Выбрать всё"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let winItem = NSMenuItem()
        main.addItem(winItem)
        let win = NSMenu(title: L("Окно"))
        win.addItem(withTitle: L("Закрыть"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        win.addItem(withTitle: L("Свернуть"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winItem.submenu = win

        NSApp.mainMenu = main
    }
}
