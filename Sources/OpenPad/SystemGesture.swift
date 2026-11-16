import AppKit

enum Log {
    private static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/OpenPad.log")
    private static let queue = DispatchQueue(label: "openpad.log")

    static func write(_ s: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
        queue.async {
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile()
                h.write(line.data(using: .utf8)!)
                try? h.close()
            } else {
                try? line.data(using: .utf8)?.write(to: url)
            }
        }
    }
}

final class SystemGesture {
    static let shared = SystemGesture()

    static let appsBundleID = "com.apple.apps.launcher"
    private let backupKey = "OpenPadSystemPinchBackup"

    private(set) var replacing = false
    var lastOwnGesture = Date.distantPast
    private var observer: Any?

    var shouldSuppressApps: Bool {
        replacing && Date().timeIntervalSince(lastOwnGesture) < 2.5
    }

    private static let trackpadDomains = ["com.apple.AppleMultitouchTrackpad",
                                          "com.apple.driver.AppleBluetoothMultitouch.trackpad"]

    private static func keys(fingers: Int) -> (domainKey: String, globalKey: String) {
        fingers == 5
            ? ("TrackpadFiveFingerPinchGesture", "com.apple.trackpad.fiveFingerPinchGesture")
            : ("TrackpadFourFingerPinchGesture", "com.apple.trackpad.fourFingerPinchGesture")
    }

    func apply(replace: Bool, fingers: Int) {
        replacing = replace
        var backup = UserDefaults.standard.dictionary(forKey: backupKey) as? [String: Int] ?? [:]
        var changed = false

        for f in [4, 5] where !(replace && f == fingers) {
            let k = SystemGesture.keys(fingers: f)
            if let old = backup[k.domainKey] {
                setPinch(k, value: old)
                backup[k.domainKey] = nil
                changed = true
            }
        }
        if replace {
            let k = SystemGesture.keys(fingers: fingers)
            let current = readPinch(k.domainKey)
            if current != 0 {
                if backup[k.domainKey] == nil { backup[k.domainKey] = current ?? 2 }
                setPinch(k, value: 0)
                changed = true
            }
            run("/usr/bin/defaults", ["write", "com.apple.dock", "showLaunchpadGestureEnabled", "-bool", "false"])
        }
        UserDefaults.standard.set(backup, forKey: backupKey)

        if changed {
            run("/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings", ["-u"])
            run("/usr/bin/killall", ["Dock"])
            Log.write("Системный щипок \(replace ? "отключён" : "восстановлен") (пальцев: \(fingers))")
        }
        if replace { startObserving() } else { stopObserving() }
    }

    var systemShowDesktopWasOn: Bool {
        let backup = UserDefaults.standard.dictionary(forKey: backupKey) as? [String: Int] ?? [:]
        let dock = UserDefaults(suiteName: "com.apple.dock")
        let flag = dock?.object(forKey: "showDesktopGestureEnabled") as? Bool ?? true
        return replacing && !backup.isEmpty && flag
    }

    func showDesktop() {
        Log.write("Разведение пальцев → «Показать рабочий стол»")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/System/Applications/Mission Control.app/Contents/MacOS/Mission Control")
        p.arguments = ["1"]
        try? p.run()
    }

    private func readPinch(_ key: String) -> Int? {
        UserDefaults(suiteName: SystemGesture.trackpadDomains[0])?.object(forKey: key) as? Int
    }

    private func setPinch(_ k: (domainKey: String, globalKey: String), value: Int) {
        for d in SystemGesture.trackpadDomains {
            run("/usr/bin/defaults", ["write", d, k.domainKey, "-int", String(value)])
        }
        run("/usr/bin/defaults", ["-currentHost", "write", "-g", k.globalKey, "-int", String(value)])
    }

    private func startObserving() {
        guard observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] n in
            guard let self, self.shouldSuppressApps,
                  let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == SystemGesture.appsBundleID else { return }
            Log.write("Системные «Программы» всё же открылись — закрываю")
            app.terminate()
            LauncherController.shared.reclaimFocus()
        }
    }

    private func stopObserving() {
        if let o = observer { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        observer = nil
    }

    private func run(_ path: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }
}
