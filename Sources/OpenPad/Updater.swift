import AppKit

final class Updater {
    static let shared = Updater()
    static let repo = "Losev-Grigoriy/OpenPad"

    struct Release {
        let version: String
        let notes: String
        let zip: URL?
        let page: URL
    }

    private var timer: Timer?
    private var busy = false

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.autoCheck() }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in self?.autoCheck() }
    }

    private func autoCheck() {
        let p = Settings.shared.p
        guard p.checkUpdates else { return }
        guard Date().timeIntervalSince1970 - p.lastUpdateCheck > 24 * 3600 else { return }
        check(manual: false)
    }

    func check(manual: Bool) {
        guard !busy else { return }
        busy = true
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("OpenPad", forHTTPHeaderField: "User-Agent")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 20
        URLSession.shared.dataTask(with: req) { data, _, error in
            let release = data.flatMap(Self.parse)
            DispatchQueue.main.async {
                self.busy = false
                Settings.shared.p.lastUpdateCheck = Date().timeIntervalSince1970
                guard let release else {
                    Log.write("Проверка обновлений: ошибка (\(error?.localizedDescription ?? "ответ не распознан"))")
                    if manual { self.message(L("Не удалось проверить обновления"), error?.localizedDescription ?? "") }
                    return
                }
                Log.write("Проверка обновлений: на GitHub \(release.version), установлена \(self.currentVersion)")
                if Self.isNewer(release.version, than: self.currentVersion) {
                    if !manual && Settings.shared.p.skippedVersion == release.version { return }
                    self.offer(release, manual: manual)
                } else if manual {
                    self.message(L("Установлена последняя версия"), L("OpenPad %@ — самая новая версия.", self.currentVersion))
                }
            }
        }.resume()
    }

    static func parse(_ data: Data) -> Release? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = j["tag_name"] as? String,
              let page = (j["html_url"] as? String).flatMap(URL.init(string:))
        else { return nil }
        let assets = j["assets"] as? [[String: Any]] ?? []
        let zip = assets
            .first { ($0["name"] as? String)?.lowercased().hasSuffix(".zip") == true }?["browser_download_url"] as? String
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return Release(version: version, notes: j["body"] as? String ?? "",
                       zip: zip.flatMap(URL.init(string:)), page: page)
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }
        let y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    private func offer(_ r: Release, manual: Bool) {
        if !manual && LauncherController.shared.isVisible {
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.offer(r, manual: false) }
            return
        }
        LauncherController.shared.hide(restoreFocus: false)
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = L("Доступна новая версия OpenPad %@", r.version)
        var info = L("Установлена версия %@.", currentVersion)
        let notes = r.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty { info += "\n\n" + notes }
        a.informativeText = info
        a.addButton(withTitle: L("Обновить"))
        a.addButton(withTitle: L("Позже"))
        a.addButton(withTitle: L("Пропустить эту версию"))
        switch a.runModal() {
        case .alertFirstButtonReturn: install(r)
        case .alertThirdButtonReturn: Settings.shared.p.skippedVersion = r.version
        default: break
        }
    }

    private func install(_ r: Release) {
        guard let zip = r.zip else { fail(r, nil); return }
        Log.write("Обновление: скачиваю \(zip.absoluteString)")
        URLSession.shared.downloadTask(with: zip) { tmp, _, error in
            do {
                guard let tmp else { throw error ?? URLError(.badServerResponse) }
                let fm = FileManager.default
                let dir = fm.temporaryDirectory.appendingPathComponent("OpenPadUpdate-\(UUID().uuidString)")
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let archive = dir.appendingPathComponent("OpenPad.zip")
                try fm.moveItem(at: tmp, to: archive)
                try Self.run("/usr/bin/ditto", ["-x", "-k", archive.path, dir.path])
                let app = dir.appendingPathComponent("OpenPad.app")
                guard let b = Bundle(url: app), b.bundleIdentifier == Bundle.main.bundleIdentifier else {
                    throw URLError(.cannotDecodeContentData)
                }
                try Self.run("/usr/bin/codesign", ["--verify", "--deep", app.path])
                DispatchQueue.main.async { self.replaceAndRelaunch(with: app, release: r) }
            } catch {
                DispatchQueue.main.async { self.fail(r, error) }
            }
        }.resume()
    }

    private func replaceAndRelaunch(with app: URL, release r: Release) {
        let target = Bundle.main.bundleURL
        guard FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
            fail(r, nil)
            return
        }
        Log.write("Обновление: устанавливаю \(r.version) в \(target.path)")
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        rm -rf "$1.new"
        /usr/bin/ditto "$2" "$1.new" || exit 1
        rm -rf "$1" && mv "$1.new" "$1"
        /usr/bin/xattr -dr com.apple.quarantine "$1" 2>/dev/null
        open "$1" --args --login
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "sh", target.path, app.path]
        do {
            try p.run()
            LayoutStore.shared.saveNow()
            NSApp.terminate(nil)
        } catch {
            fail(r, error)
        }
    }

    private func fail(_ r: Release, _ error: Error?) {
        Log.write("Обновление не удалось: \(error?.localizedDescription ?? "нет архива или нет прав на запись")")
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = L("Не удалось обновить")
        var info = L("Скачайте новую версию со страницы релиза и замените приложение вручную.")
        if let error { info = error.localizedDescription + "\n\n" + info }
        a.informativeText = info
        a.addButton(withTitle: L("Открыть страницу релиза"))
        a.addButton(withTitle: L("Отмена"))
        if a.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(r.page) }
    }

    private func message(_ title: String, _ text: String) {
        LauncherController.shared.hide(restoreFocus: false)
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    private static func run(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            throw NSError(domain: "OpenPad", code: Int(p.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: "\((tool as NSString).lastPathComponent) failed (\(p.terminationStatus))"])
        }
    }
}
