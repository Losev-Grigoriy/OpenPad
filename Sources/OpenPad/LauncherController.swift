import AppKit
import SwiftUI

final class LauncherWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class LauncherController: NSObject {
    static let shared = LauncherController()

    let vm = LauncherVM.shared
    private(set) var window: LauncherWindow!
    private(set) var isVisible = false {
        didSet {
            guard isVisible != oldValue else { return }
            TrackpadGesture.shared.launcherVisible = isVisible
            GestureBlocker.shared.setActive(isVisible)
        }
    }
    private(set) var lastHide = Date.distantPast
    private var monitors: [Any] = []
    private var interactive = false
    private var interactiveOpening = true
    private var shownAt = Date.distantPast
    private var lastGestureEvent = Date.distantPast

    func setup() {
        window = makeWindow()

        installMonitors()
        setupObservers()
    }

    private func makeWindow() -> LauncherWindow {
        let w = LauncherWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                               styleMask: [.borderless], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.isReleasedWhenClosed = false
        w.animationBehavior = .none
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.acceptsMouseMovedEvents = true
        let host = NSHostingView(rootView: LauncherRootView(vm: vm, settings: Settings.shared))
        host.sizingOptions = []
        host.safeAreaRegions = []
        w.contentView = host
        return w
    }

    private func rebuildWindow(reason: String) {
        Log.write("Пересоздаю окно: \(reason)")
        let old = window!
        let frame = old.frame
        let level = old.level
        window = makeWindow()
        window.level = level
        window.setFrame(frame, display: false)
        old.orderOut(nil)
        old.contentView = nil
        old.close()
    }

    private func observeSystem() {
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self, !self.isVisible else { return }
                self.rebuildWindow(reason: "пробуждение системы")
            }
        }
    }

    private func setupObservers() {
        observeSystem()
        let nc = NotificationCenter.default
        nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isVisible, !self.interactive, self.window.attachedSheet == nil else { return }
            if SystemGesture.shared.shouldSuppressApps { return }
            if Date().timeIntervalSince(self.shownAt) < 1.0 {
                let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
                Log.write("Фокус потерян сразу после показа (перехватило: \(front)) — возвращаю")
                self.reclaimFocus()
                return
            }
            self.hide(restoreFocus: false, reason: "OpenPad потерял фокус")
        }
        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            guard self.isVisible else { self.rebuildWindow(reason: "изменились экраны"); return }
            self.layout(on: self.window.screen ?? self.targetScreen())
        }

        let tg = TrackpadGesture.shared
        tg.onBegin = { [weak self] opening in self?.gestureBegan(opening: opening) }
        tg.onProgress = { [weak self] p in self?.gestureProgress(p) }
        tg.onEnd = { [weak self] commit in self?.gestureEnded(commit: commit) }
    }

    private func installMonitors() {
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            guard let self, self.isVisible, e.window === self.window else { return e }
            return self.vm.handleKey(e) ? nil : e
        }) { monitors.append(m) }

        if let m = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] e in
            guard let self, self.isVisible, e.window === self.window else { return e }
            self.vm.handleScroll(e)
            return nil
        }) { monitors.append(m) }

        if let m = NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown, handler: { [weak self] e in
            guard let self, self.isVisible, e.window === self.window else { return e }
            if e.buttonNumber == 3 { self.vm.goTo(self.vm.page - 1); return nil }
            if e.buttonNumber == 4 { self.vm.goTo(self.vm.page + 1); return nil }
            return e
        }) { monitors.append(m) }

        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] e in
            guard let self, self.isVisible else { return e }
            self.vm.flagsChanged(e)
            return e
        }) { monitors.append(m) }
    }

    func targetScreen() -> NSScreen {
        let screens = NSScreen.screens
        switch Settings.shared.p.screenChoice {
        case .main:
            return screens.first ?? NSScreen.main!
        case .active:
            return NSScreen.main ?? screens[0]
        case .withMouse:
            let p = NSEvent.mouseLocation
            return screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main ?? screens[0]
        }
    }

    private func layout(on screen: NSScreen) {
        let p = Settings.shared.p
        let level = p.hideDock
            ? Int(CGWindowLevelForKey(.mainMenuWindow)) + 1
            : Int(CGWindowLevelForKey(.dockWindow)) - 1
        window.level = NSWindow.Level(rawValue: level)
        window.setFrame(screen.frame, display: false)

        let f = screen.frame, v = screen.visibleFrame
        var ins = Insets(top: 8, left: max(0, v.minX - f.minX),
                         bottom: max(0, v.minY - f.minY), right: max(0, f.maxX - v.maxX))
        if p.hideDock { ins = Insets(top: 8, left: 0, bottom: 0, right: 0) }
        if vm.size != f.size { vm.size = f.size }
        if vm.insets != ins { vm.insets = ins }

        if p.background == .wallpaper {
            Wallpaper.load(screen: screen, radius: p.blurRadius) { [weak self] img in
                self?.vm.wallpaper = img
            }
        }
    }

    func toggle() {
        if isVisible { hide(reason: "повторный вызов") } else { show() }
    }

    private func refreshIfStale() {
        if Date().timeIntervalSince(lastHide) > 20 * 60 && lastHide != .distantPast {
            rebuildWindow(reason: "долгий простой")
        }
    }

    func show() {
        guard !isVisible else { return }
        refreshIfStale()
        layout(on: targetScreen())
        vm.prepareForShow(lastHide: lastHide)
        isVisible = true
        shownAt = Date()
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { vm.appear = 0 }
        presentWindow()
        withAnimation(.easeOut(duration: 0.22)) { vm.appear = 1 }
        DispatchQueue.main.async { self.vm.focusSearch() }
        scheduleVerify()
    }

    private func presentWindow() {
        window.alphaValue = 1
        window.orderFrontRegardless()
        window.makeKey()
        window.contentView?.needsDisplay = true
        NSApp.activate(ignoringOtherApps: true)
        if !NSApp.isActive { NSRunningApplication.current.activate(options: [.activateAllWindows]) }
        applyPresentation()
    }

    private func scheduleVerify(attempt: Int = 0) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.isVisible else { return }
            if self.interactive {
                if Date().timeIntervalSince(self.lastGestureEvent) > 1.2 {
                    Log.write("Жест оборвался без окончания — завершаю (видимость \(String(format: "%.2f", self.vm.appear)))")
                    self.gestureEnded(commit: self.vm.appear > 0.3)
                } else if attempt < 30 {
                    self.scheduleVerify(attempt: attempt + 1)
                    return
                }
                guard self.isVisible else { return }
            }
            let onScreen = self.window.isVisible && self.window.occlusionState.contains(.visible)
            let ok = onScreen && self.vm.appear > 0.99 && NSApp.isActive && self.window.isKeyWindow
            if !ok {
                Log.write("Окно не показалось как надо (на экране \(onScreen), на текущем столе \(self.window.isOnActiveSpace), видимость \(String(format: "%.2f", self.vm.appear)), активно \(NSApp.isActive), ключевое \(self.window.isKeyWindow)) — показываю принудительно")
                if !onScreen {
                    self.rebuildWindow(reason: "окно не видно на экране")
                    self.layout(on: self.targetScreen())
                }
                self.presentWindow()
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { self.vm.appear = 1 }
                self.vm.focusSearch()
                if attempt < 2 { self.scheduleVerify(attempt: attempt + 1) }
            }
        }
    }

    private func applyPresentation() {
        NSApp.presentationOptions = Settings.shared.p.hideDock
            ? [.hideDock, .hideMenuBar]
            : [.autoHideDock, .autoHideMenuBar]
    }

    func hide(restoreFocus: Bool = true, reason: String = "") {
        guard isVisible else { return }
        if !reason.isEmpty { Log.write("Скрытие: \(reason)") }
        isVisible = false
        interactive = false
        lastHide = Date()
        vm.willHide()
        withAnimation(.easeIn(duration: 0.17)) { vm.appear = 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.19) {
            guard !self.isVisible else { return }
            self.window.orderOut(nil)
            NSApp.presentationOptions = []
            self.vm.didHide()
            if restoreFocus && !SettingsWindowController.shared.isVisible && NSApp.isActive {
                NSApp.hide(nil)
            }
        }
    }

    func reclaimFocus() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            if self.isVisible {
                self.presentWindow()
                self.vm.focusSearch()
            } else {
                self.show()
            }
        }
    }

    private func gestureBegan(opening: Bool) {
        SystemGesture.shared.lastOwnGesture = Date()
        Log.write("Жест трекпада: \(opening ? "открытие" : "закрытие")")
        lastGestureEvent = Date()
        if opening {
            guard !isVisible else { return }
            refreshIfStale()
            layout(on: targetScreen())
            vm.prepareForShow(lastHide: lastHide)
            isVisible = true
            shownAt = Date()
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { vm.appear = 0 }
            presentWindow()
        } else {
            guard isVisible else { return }
        }
        interactive = true
        interactiveOpening = opening
        scheduleVerify()
    }

    private func gestureProgress(_ p: CGFloat) {
        guard interactive else { return }
        lastGestureEvent = Date()
        let v = interactiveOpening ? p : 1 - p
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { vm.appear = Double(v) }
    }

    private func gestureEnded(commit: Bool) {
        guard interactive else { return }
        SystemGesture.shared.lastOwnGesture = Date()
        interactive = false
        if interactiveOpening {
            if commit {
                withAnimation(.easeOut(duration: 0.18)) { vm.appear = 1 }
                vm.focusSearch()
                shownAt = Date()
                scheduleVerify()
            } else {
                hide(reason: "жест открытия отменён")
            }
        } else {
            if commit { hide(reason: "жест закрытия") } else { withAnimation(.easeOut(duration: 0.18)) { vm.appear = 1 } }
        }
    }

    func presentUninstall(_ app: AppInfo) {
        let leftovers = Uninstaller.leftovers(for: app)
        let size = Uninstaller.sizeString(of: [app.url] + leftovers)
        let running = app.bundleID.map { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty } ?? false

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.icon = IconCache.shared.icon(for: app)
        alert.messageText = L("Удалить «%@»?", vm.displayName(app.id))
        var info = L("Приложение и связанные файлы (%@) будут перемещены в Корзину. Всего: %@.", "\(leftovers.count)", size)
        if running { info += L("\nПриложение сейчас запущено — оно будет закрыто.") }
        alert.informativeText = info

        let list = ([app.url] + leftovers).map { $0.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }.joined(separator: "\n")
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 440, height: min(180, CGFloat(leftovers.count + 1) * 16 + 12)))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let tv = NSTextView(frame: scroll.bounds)
        tv.isEditable = false
        tv.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
        tv.string = list
        tv.autoresizingMask = [.width]
        scroll.documentView = tv
        alert.accessoryView = scroll

        alert.addButton(withTitle: L("Удалить"))
        alert.addButton(withTitle: L("Отмена"))
        alert.buttons[0].hasDestructiveAction = true

        alert.beginSheetModal(for: window) { [weak self] resp in
            guard let self, resp == .alertFirstButtonReturn else { return }
            let failed = Uninstaller.uninstall(app, leftovers: leftovers)
            AppCatalog.shared.scan()
            if failed.isEmpty {
                self.vm.showToast(L("«%@» удалено", app.name))
            } else {
                let a = NSAlert()
                a.messageText = L("Не всё удалось удалить")
                a.informativeText = L("Не удалось удалить:\n") + failed.prefix(8).joined(separator: "\n") +
                    L("\n\nДля удаления защищённых файлов выдайте OpenPad «Полный доступ к диску» в Системных настройках.")
                a.addButton(withTitle: L("ОК"))
                a.addButton(withTitle: L("Открыть настройки"))
                DispatchQueue.main.async {
                    a.beginSheetModal(for: self.window) { r in
                        if r == .alertSecondButtonReturn {
                            self.hide(restoreFocus: false)
                            Permissions.openPane("Privacy_AllFiles")
                        }
                    }
                }
            }
        }
    }

    func confirmQuit() {
        let a = NSAlert()
        a.messageText = L("Выйти из OpenPad?")
        a.informativeText = L("Лаунчер перестанет открываться по жестам, клавишам и углам, пока вы снова его не запустите.")
        a.addButton(withTitle: L("Выйти"))
        a.addButton(withTitle: L("Отмена"))
        a.beginSheetModal(for: window) { r in
            if r == .alertFirstButtonReturn { NSApp.terminate(nil) }
        }
    }
}
