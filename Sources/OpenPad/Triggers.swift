import AppKit
import Carbon
import ApplicationServices

final class HotKeyManager {
    static let shared = HotKeyManager()
    var action: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var handlerInstalled = false
    private var current: HotKeyCombo?
    private var suspended = false

    func register(_ combo: HotKeyCombo?) {
        current = combo
        apply()
    }

    func suspend() { suspended = true; apply() }
    func resume() { suspended = false; apply() }

    private func apply() {
        if let r = ref { UnregisterEventHotKey(r); ref = nil }
        guard !suspended, let c = current else { return }
        installHandler()
        let id = EventHotKeyID(signature: OSType(0x4F504144), id: 1)
        let status = RegisterEventHotKey(c.keyCode, c.modifiers, id, GetApplicationEventTarget(), 0, &ref)
        if status != noErr { NSLog("OpenPad: не удалось зарегистрировать сочетание (\(status))") }
    }

    private func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ -> OSStatus in
            DispatchQueue.main.async { HotKeyManager.shared.action?() }
            return noErr
        }, 1, &spec, nil, nil)
    }

    static func carbonModifiers(_ f: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    static let functionKeys: [UInt16: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    static func displayString(keyCode: UInt16, flags: NSEvent.ModifierFlags, chars: String?) -> String {
        var s = ""
        if flags.contains(.control) { s += "⌃" }
        if flags.contains(.option) { s += "⌥" }
        if flags.contains(.shift) { s += "⇧" }
        if flags.contains(.command) { s += "⌘" }
        let special: [UInt16: String] = [49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 53: "⎋",
                                         123: "←", 124: "→", 125: "↓", 126: "↑"]
        if let f = functionKeys[keyCode] { s += f }
        else if let sp = special[keyCode] { s += sp }
        else { s += (chars ?? "?").uppercased() }
        return s
    }
}

final class KeyTap {
    static let shared = KeyTap()
    var action: (() -> Void)?
    fileprivate var tap: CFMachPort?
    private var source: CFRunLoopSource?
    fileprivate var codes: Set<Int64> = []
    private var enabled = false
    private var retryTimer: Timer?

    func configure(enabled: Bool, codes: Set<Int64>) {
        self.enabled = enabled
        self.codes = codes
        stop()
        retryTimer?.invalidate()
        retryTimer = nil
        guard enabled else { return }
        if !start() {
            retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
                guard let self else { t.invalidate(); return }
                if self.start() { t.invalidate(); self.retryTimer = nil }
            }
        }
    }

    @discardableResult
    private func start() -> Bool {
        guard enabled, tap == nil, AXIsProcessTrusted() else { return tap != nil }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << CGEventType.keyUp.rawValue)
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: keyTapCallback, userInfo: nil)
        else { return false }
        tap = t
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        return true
    }

    private func stop() {
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false); CFMachPortInvalidate(t) }
        source = nil
        tap = nil
    }
}

private func keyTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                            refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let t = KeyTap.shared.tap { CGEvent.tapEnable(tap: t, enable: true) }
        return Unmanaged.passUnretained(event)
    }
    let code = event.getIntegerValueField(.keyboardEventKeycode)
    let mods = event.flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift])
    if KeyTap.shared.codes.contains(code) && mods.isEmpty {
        if type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            DispatchQueue.main.async { KeyTap.shared.action?() }
        }
        return nil
    }
    return Unmanaged.passUnretained(event)
}

final class GestureBlocker {
    static let shared = GestureBlocker()
    var active = false
    fileprivate var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var retryTimer: Timer?
    fileprivate var droppedThisShow = false

    fileprivate static let blockedTypes: Set<UInt32> = [30, 31]

    var isRunning: Bool { tap != nil }

    func start() {
        guard tap == nil else { return }
        if !install() {
            retryTimer?.invalidate()
            retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
                guard let self else { t.invalidate(); return }
                if self.install() { t.invalidate(); self.retryTimer = nil }
            }
        }
    }

    func setActive(_ on: Bool) {
        active = on
        if on { droppedThisShow = false }
    }

    private func install() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        var mask: CGEventMask = 0
        for t in GestureBlocker.blockedTypes { mask |= CGEventMask(1) << CGEventMask(t) }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: gestureBlockCallback, userInfo: nil)
        else {
            Log.write("Блокировка свайпов: не удалось создать перехват событий")
            return false
        }
        tap = t
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        Log.write("Блокировка свайпов рабочих столов готова")
        return true
    }
}

private func gestureBlockCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                  refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    let b = GestureBlocker.shared
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let t = b.tap { CGEvent.tapEnable(tap: t, enable: true) }
        return Unmanaged.passUnretained(event)
    }
    if b.active && GestureBlocker.blockedTypes.contains(type.rawValue) {
        if !b.droppedThisShow {
            b.droppedThisShow = true
            Log.write("Заблокирован системный свайп (тип \(type.rawValue))")
        }
        return nil
    }
    return Unmanaged.passUnretained(event)
}

final class HotCornerMonitor {
    static let shared = HotCornerMonitor()
    var action: (() -> Void)?
    private var corner: HotCorner = .none
    private var timer: Timer?
    private var since: Date?
    private var fired = false

    func update(_ c: HotCorner) {
        corner = c
        timer?.invalidate()
        timer = nil
        guard c != .none else { return }
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    static func systemConflict(_ c: HotCorner) -> Bool {
        guard let key = c.systemKey else { return false }
        return (UserDefaults(suiteName: "com.apple.dock")?.integer(forKey: key) ?? 0) > 1
    }

    private func tick() {
        let p = NSEvent.mouseLocation
        let hit = NSScreen.screens.contains { s in
            let f = s.frame
            let cx: CGFloat, cy: CGFloat, ox: CGFloat, oy: CGFloat
            switch corner {
            case .none: return false
            case .topLeft: cx = f.minX; cy = f.maxY; ox = -6; oy = 6
            case .topRight: cx = f.maxX; cy = f.maxY; ox = 6; oy = 6
            case .bottomLeft: cx = f.minX; cy = f.minY; ox = -6; oy = -6
            case .bottomRight: cx = f.maxX; cy = f.minY; ox = 6; oy = -6
            }
            guard abs(p.x - cx) <= 3, abs(p.y - cy) <= 3 else { return false }
            let outside = NSPoint(x: cx + ox, y: cy + oy)
            let ox2 = NSPoint(x: cx + ox, y: cy - oy)
            let oy2 = NSPoint(x: cx - ox, y: cy + oy)
            return !NSScreen.screens.contains { $0 != s && ($0.frame.contains(outside) || $0.frame.contains(ox2) || $0.frame.contains(oy2)) }
        }
        if hit {
            if since == nil { since = Date() }
            else if !fired, Date().timeIntervalSince(since!) > 0.12 {
                fired = true
                action?()
            }
        } else {
            since = nil
            fired = false
        }
    }
}

final class TrackpadGesture {
    static let shared = TrackpadGesture()

    typealias ContactCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
    private typealias CreateListFn = @convention(c) () -> Unmanaged<CFMutableArray>?
    private typealias RegisterFn = @convention(c) (UnsafeMutableRawPointer?, ContactCallback?) -> Void
    private typealias StartFn = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void
    private typealias StopFn = @convention(c) (UnsafeMutableRawPointer?) -> Void

    var fingers = 4
    var launcherVisible = false
    var onBegin: ((Bool) -> Void)?
    var onProgress: ((CGFloat) -> Void)?
    var onEnd: ((Bool) -> Void)?
    var onSpreadWhileHidden: (() -> Void)?
    var spreadWhileHiddenEnabled = false

    var onSwipe: ((Int) -> Void)?

    private(set) var enabled = false
    private var desktopMode = false
    private var swipeTracking = false
    private var swipeFired = false
    private var swipeStart = CGPoint.zero
    private var handle: UnsafeMutableRawPointer?
    private var deviceList: CFMutableArray?
    private var devices: [UnsafeMutableRawPointer] = []
    private var fnCreate: CreateListFn?
    private var fnRegister: RegisterFn?
    private var fnUnregister: RegisterFn?
    private var fnStart: StartFn?
    private var fnStop: StopFn?

    private var tracking = false
    private var active = false
    private var opening = true
    private var startSpread: CGFloat = 0
    private var startCentroid = CGPoint.zero
    private var progress: CGFloat = 0
    private var cooldownUntil: Double = 0

    var isAvailable: Bool { load() }

    func setEnabled(_ on: Bool) {
        if on == enabled { return }
        enabled = on
        if on { start() } else { stop() }
    }

    func restart() {
        guard enabled else { return }
        stop()
        start()
    }

    @discardableResult
    private func load() -> Bool {
        if fnCreate != nil { return true }
        guard let h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW),
              let c = dlsym(h, "MTDeviceCreateList"),
              let r = dlsym(h, "MTRegisterContactFrameCallback"),
              let u = dlsym(h, "MTUnregisterContactFrameCallback"),
              let s = dlsym(h, "MTDeviceStart"),
              let st = dlsym(h, "MTDeviceStop")
        else { return false }
        handle = h
        fnCreate = unsafeBitCast(c, to: CreateListFn.self)
        fnRegister = unsafeBitCast(r, to: RegisterFn.self)
        fnUnregister = unsafeBitCast(u, to: RegisterFn.self)
        fnStart = unsafeBitCast(s, to: StartFn.self)
        fnStop = unsafeBitCast(st, to: StopFn.self)
        return true
    }

    private func start() {
        guard load(), devices.isEmpty, let list = fnCreate?()?.takeRetainedValue() else { return }
        deviceList = list
        for i in 0..<CFArrayGetCount(list) {
            guard let raw = CFArrayGetValueAtIndex(list, i) else { continue }
            let dev = UnsafeMutableRawPointer(mutating: raw)
            fnRegister?(dev, mtContactCallback)
            fnStart?(dev, 0)
            devices.append(dev)
        }
    }

    private func stop() {
        for d in devices {
            fnUnregister?(d, mtContactCallback)
            fnStop?(d)
        }
        devices = []
        deviceList = nil
        tracking = false
        active = false
    }

    private var framesLogged = false

    fileprivate func handleFrame(_ data: UnsafeMutableRawPointer?, _ n: Int, _ time: Double) {
        guard enabled else { return }
        if !framesLogged && n > 0 {
            framesLogged = true
            Log.write("Трекпад передаёт касания (пальцев: \(n))")
        }
        var pts: [CGPoint] = []
        if let data, n > 0 {
            pts.reserveCapacity(n)
            for i in 0..<n {
                let b = data.advanced(by: i * 96)
                let x = b.load(fromByteOffset: 32, as: Float.self)
                let y = b.load(fromByteOffset: 36, as: Float.self)
                pts.append(CGPoint(x: CGFloat(x), y: CGFloat(y)))
            }
        }
        process(pts, time)
    }

    private func centroid(_ p: [CGPoint]) -> CGPoint {
        let n = CGFloat(p.count)
        return CGPoint(x: p.reduce(0) { $0 + $1.x } / n, y: p.reduce(0) { $0 + $1.y } / n)
    }

    private func spread(_ p: [CGPoint], _ c: CGPoint) -> CGFloat {
        p.reduce(0) { $0 + hypot($1.x - c.x, $1.y - c.y) } / CGFloat(p.count)
    }

    private func detectSwipe(_ pts: [CGPoint]) {
        guard launcherVisible, pts.count == 3 else {
            swipeTracking = false
            return
        }
        let c = centroid(pts)
        if !swipeTracking {
            swipeTracking = true
            swipeFired = false
            swipeStart = c
            return
        }
        guard !swipeFired else { return }
        let dx = c.x - swipeStart.x, dy = c.y - swipeStart.y
        if abs(dx) > 0.1 && abs(dx) > abs(dy) * 2 {
            swipeFired = true
            let dir = dx > 0 ? -1 : 1
            DispatchQueue.main.async { self.onSwipe?(dir) }
        }
    }

    private func finish(commit: Bool) {
        if active {
            if desktopMode {
                if commit { DispatchQueue.main.async { self.onSpreadWhileHidden?() } }
            } else {
                DispatchQueue.main.async { self.onEnd?(commit) }
            }
        }
        tracking = false
        active = false
        desktopMode = false
    }

    private func process(_ pts: [CGPoint], _ time: Double) {
        let n = pts.count
        detectSwipe(pts)
        if !tracking {
            guard n == fingers, time > cooldownUntil else { return }
            let c = centroid(pts)
            let s = spread(pts, c)
            guard s > 0.02 else { return }
            tracking = true
            active = false
            startCentroid = c
            startSpread = s
            progress = 0
            return
        }
        if n != fingers {
            finish(commit: n < fingers && progress > 0.3)
            cooldownUntil = time + 0.35
            return
        }
        let c = centroid(pts)
        let ratio = spread(pts, c) / startSpread
        if !active {
            let delta = abs(1 - ratio)
            let moved = hypot(c.x - startCentroid.x, c.y - startCentroid.y)
            if delta > 0.1 {
                desktopMode = false
                if ratio < 1 && !launcherVisible {
                    opening = true
                } else if ratio > 1 && launcherVisible {
                    opening = false
                } else if ratio > 1 && !launcherVisible && spreadWhileHiddenEnabled {
                    opening = false
                    desktopMode = true
                } else {
                    tracking = false
                    cooldownUntil = time + 0.5
                    return
                }
                active = true
                if !desktopMode {
                    let op = opening
                    DispatchQueue.main.async { self.onBegin?(op) }
                }
            } else if moved > 0.08 {
                tracking = false
                cooldownUntil = time + 0.3
            }
            return
        }
        let p = opening ? (1 - ratio) / 0.45 : (ratio - 1) / 0.6
        progress = min(1, max(0, p))
        if desktopMode { return }
        let pr = progress
        DispatchQueue.main.async { self.onProgress?(pr) }
    }
}

private let mtContactCallback: TrackpadGesture.ContactCallback = { _, data, count, time, _ in
    TrackpadGesture.shared.handleFrame(data, Int(count), time)
    return 0
}

enum Permissions {
    static func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        openPane("Privacy_Accessibility")
    }

    static func openPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}
