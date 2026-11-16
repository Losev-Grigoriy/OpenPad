import AppKit
import CoreImage

enum Uninstaller {
    static func canUninstall(_ app: AppInfo) -> Bool {
        if app.isSystem || app.id.hasPrefix("/System/") { return false }
        if app.id == Bundle.main.bundleURL.resolvingSymlinksInPath().path { return false }
        return true
    }

    static func leftovers(for app: AppInfo) -> [URL] {
        let fm = FileManager.default
        let lib = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        let bid = app.bundleID?.lowercased() ?? ""
        let names = Set([app.name, app.fileName].map { $0.lowercased() }.filter { $0.count >= 4 })
        let dirs = ["Application Support", "Caches", "Preferences", "Preferences/ByHost", "Containers",
                    "Group Containers", "Saved Application State", "Logs", "HTTPStorages", "WebKit",
                    "Application Scripts", "Cookies", "LaunchAgents", "Caches/com.apple.nsurlsessiond/Downloads"]
        let okSuffixes: Set<String> = ["", ".plist", ".savedstate", ".binarycookies", ".helper"]
        var out: [URL] = []
        for d in dirs {
            let dir = lib.appendingPathComponent(d)
            guard let entries = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            for e in entries {
                let l = e.lowercased()
                var match = false
                if !bid.isEmpty {
                    if l.hasPrefix(bid) {
                        let rest = String(l.dropFirst(bid.count))
                        if okSuffixes.contains(rest) { match = true }
                        if d == "Preferences/ByHost", rest.hasPrefix("."), rest.hasSuffix(".plist"), rest.count == 43 { match = true }
                    }
                    if d == "Group Containers", l.hasSuffix("." + bid) || l == "group." + bid { match = true }
                    if d == "LaunchAgents", l.hasPrefix(bid) { match = true }
                }
                if !match, ["Application Support", "Caches", "Logs"].contains(d), names.contains(l) { match = true }
                if match { out.append(dir.appendingPathComponent(e)) }
            }
        }
        return out
    }

    static func sizeString(of urls: [URL]) -> String {
        var total: Int64 = 0
        let fm = FileManager.default
        for u in urls {
            if let en = fm.enumerator(at: u, includingPropertiesForKeys: [.totalFileAllocatedSizeKey], options: [], errorHandler: nil) {
                for case let f as URL in en {
                    total += Int64((try? f.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
                }
            }
            total += Int64((try? u.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
        }
        return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }

    static func uninstall(_ app: AppInfo, leftovers: [URL]) -> [String] {
        if let b = app.bundleID {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: b)
            running.forEach { $0.terminate() }
            let deadline = Date().addingTimeInterval(3)
            while running.contains(where: { !$0.isTerminated }) && Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
        }
        var failed: [String] = []
        if !trash(app.url) { failed.append(app.url.path) }
        for u in leftovers where !trash(u) { failed.append(u.path) }
        return failed
    }

    static func trash(_ u: URL) -> Bool {
        do {
            try FileManager.default.trashItem(at: u, resultingItemURL: nil)
            return true
        } catch {
            let path = u.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            var err: NSDictionary?
            NSAppleScript(source: "tell application \"Finder\" to delete (POSIX file \"\(path)\")")?.executeAndReturnError(&err)
            return err == nil && !FileManager.default.fileExists(atPath: u.path)
        }
    }
}

enum DockUtil {
    static func persistentPaths() -> Set<String> {
        guard let arr = UserDefaults(suiteName: "com.apple.dock")?.array(forKey: "persistent-apps") as? [[String: Any]] else { return [] }
        var out = Set<String>()
        for item in arr {
            if let s = ((item["tile-data"] as? [String: Any])?["file-data"] as? [String: Any])?["_CFURLString"] as? String,
               let u = URL(string: s) {
                out.insert(u.resolvingSymlinksInPath().standardizedFileURL.path)
            }
        }
        return out
    }

    @discardableResult
    static func add(_ urls: [URL]) -> Int {
        let existing = persistentPaths()
        let toAdd = urls.filter { !existing.contains($0.resolvingSymlinksInPath().standardizedFileURL.path) }
        guard !toAdd.isEmpty else { return 0 }
        var args = ["write", "com.apple.dock", "persistent-apps", "-array-add"]
        for u in toAdd {
            let s = u.absoluteString.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            args.append("<dict><key>tile-data</key><dict><key>file-data</key><dict><key>_CFURLString</key><string>\(s)</string><key>_CFURLStringType</key><integer>15</integer></dict></dict><key>tile-type</key><string>file-tile</string></dict>")
        }
        run("/usr/bin/defaults", args)
        run("/usr/bin/killall", ["Dock"])
        return toAdd.count
    }

    private static func run(_ path: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        try? p.run()
        p.waitUntilExit()
    }
}

enum Wallpaper {
    private static var cache: [String: NSImage] = [:]

    static func load(screen: NSScreen, radius: Double, completion: @escaping (NSImage?) -> Void) {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else { completion(nil); return }
        let size = screen.frame.size
        let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
        let key = "\(url.path)|\(Int(radius))|\(Int(size.width))x\(Int(size.height))|\(mod)"
        if let img = cache[key] { completion(img); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let img = render(url: url, size: size, radius: radius)
            DispatchQueue.main.async {
                if let img { cache[key] = img }
                completion(img)
            }
        }
    }

    private static func render(url: URL, size: CGSize, radius: Double) -> NSImage? {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue,
              var ci = CIImage(contentsOf: url) else { return nil }
        guard ci.extent.width > 0, ci.extent.height > 0 else { return nil }
        let s = max(size.width / ci.extent.width, size.height / ci.extent.height)
        ci = ci.transformed(by: CGAffineTransform(scaleX: s, y: s))
        let ext = ci.extent.integral
        if radius > 0 {
            ci = ci.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: ext)
        }
        guard let cg = CIContext(options: nil).createCGImage(ci, from: ext) else { return nil }
        return NSImage(cgImage: cg, size: ext.size)
    }
}
