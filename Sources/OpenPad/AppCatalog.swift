import AppKit
import CoreServices

struct AppInfo: Identifiable, Equatable {
    let id: String
    let url: URL
    let name: String
    let fileName: String
    let altNames: [String]
    let bundleID: String?
    let dateAdded: Date
    let lastUsed: Date?
    let category: String?
    let isSystem: Bool
}

final class AppCatalog: ObservableObject {
    static let shared = AppCatalog()

    @Published private(set) var apps: [String: AppInfo] = [:]
    private(set) var lastScan = Date.distantPast
    private(set) var hasScanned = false
    var onChange: (() -> Void)?

    private let queue = DispatchQueue(label: "openpad.scan", qos: .userInitiated)
    private var watchers: [DispatchSourceFileSystemObject] = []
    private var watchedDirs: [String] = []
    private var rescanScheduled = false

    static var defaultRoots: [String] {
        ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]
    }

    var roots: [String] { AppCatalog.defaultRoots + Settings.shared.p.extraSources }

    init() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] _ in
            self?.scheduleRescan()
        }
        nc.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] _ in
            self?.scheduleRescan()
        }
    }

    func scan(completion: (() -> Void)? = nil) {
        let roots = self.roots
        queue.async {
            let (found, dirs) = AppCatalog.performScan(roots: roots)
            DispatchQueue.main.async {
                let changed = found != self.apps
                self.apps = found
                self.lastScan = Date()
                self.hasScanned = true
                self.watch(dirs)
                if changed { self.onChange?() }
                completion?()
            }
        }
    }

    func scheduleRescan() {
        guard !rescanScheduled else { return }
        rescanScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            self.rescanScheduled = false
            self.scan()
        }
    }

    private func watch(_ dirs: [String]) {
        guard dirs != watchedDirs else { return }
        watchers.forEach { $0.cancel() }
        watchers = []
        watchedDirs = dirs
        for d in dirs {
            let fd = open(d, O_EVTONLY)
            guard fd >= 0 else { continue }
            let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                                                                eventMask: [.write, .rename, .delete, .link],
                                                                queue: .main)
            src.setEventHandler { [weak self] in self?.scheduleRescan() }
            src.setCancelHandler { close(fd) }
            src.resume()
            watchers.append(src)
        }
    }

    static func performScan(roots: [String]) -> ([String: AppInfo], [String]) {
        var result: [String: AppInfo] = [:]
        var dirs: [String] = []
        let fm = FileManager.default

        func consider(_ path: String) {
            let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
            if result[real] != nil { return }
            if let info = makeInfo(path: real) { result[real] = info }
        }

        func visit(_ dir: String, depth: Int) {
            if depth <= 1 { dirs.append(dir) }
            guard let entries = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for e in entries where !e.hasPrefix(".") {
                let full = (dir as NSString).appendingPathComponent(e)
                if e.lowercased().hasSuffix(".app") {
                    consider(full)
                    continue
                }
                let url = URL(fileURLWithPath: full)
                let vals = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isAliasFileKey, .isDirectoryKey, .isPackageKey])
                if vals?.isSymbolicLink == true {
                    let target = url.resolvingSymlinksInPath()
                    if target.pathExtension.lowercased() == "app" { consider(target.path) }
                    continue
                }
                if vals?.isAliasFile == true {
                    if let target = try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting]),
                       target.pathExtension.lowercased() == "app" {
                        consider(target.path)
                    }
                    continue
                }
                if vals?.isDirectory == true, vals?.isPackage != true, depth < 3 {
                    visit(full, depth: depth + 1)
                }
            }
        }

        for r in roots { visit(r, depth: 0) }
        return (result, dirs)
    }

    static func makeInfo(path: String) -> AppInfo? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return nil }
        let url = URL(fileURLWithPath: path)
        let info = Bundle(url: url)?.infoDictionary ?? [:]

        if let bg = info["LSBackgroundOnly"] {
            if (bg as? Bool) == true || (bg as? String) == "1" || (bg as? NSNumber)?.boolValue == true { return nil }
        }

        var name = fm.displayName(atPath: path)
        if name.lowercased().hasSuffix(".app") { name = String(name.dropLast(4)) }
        let fileName = url.deletingPathExtension().lastPathComponent

        var alt: [String] = []
        for k in ["CFBundleDisplayName", "CFBundleName"] {
            if let s = info[k] as? String, !s.isEmpty, s != name, s != fileName, !alt.contains(s) { alt.append(s) }
        }

        let vals = try? url.resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey])
        let added = vals?.addedToDirectoryDate ?? vals?.creationDate ?? .distantPast

        var lastUsed: Date?
        if let item = MDItemCreate(kCFAllocatorDefault, path as CFString) {
            lastUsed = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
        }

        return AppInfo(id: path,
                       url: url,
                       name: name,
                       fileName: fileName,
                       altNames: alt,
                       bundleID: info["CFBundleIdentifier"] as? String,
                       dateAdded: added,
                       lastUsed: lastUsed,
                       category: info["LSApplicationCategoryType"] as? String,
                       isSystem: path.hasPrefix("/System/"))
    }
}

final class IconCache {
    static let shared = IconCache()
    private var cache: [String: NSImage] = [:]
    private var smallCache: [String: NSImage] = [:]

    func icon(for app: AppInfo) -> NSImage {
        if let i = cache[app.id] { return i }
        let img: NSImage
        if app.bundleID == "com.apple.iCal" {
            img = CalendarIcon.make()
        } else {
            img = NSWorkspace.shared.icon(forFile: app.url.path)
        }
        cache[app.id] = img
        return img
    }

    func small(for app: AppInfo) -> NSImage {
        if let i = smallCache[app.id] { return i }
        let src = icon(for: app)
        let img = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { r in
            src.draw(in: r)
            return true
        }
        smallCache[app.id] = img
        return img
    }

    func clear() {
        cache.removeAll()
        smallCache.removeAll()
    }
}

enum CalendarIcon {
    static func make(size: CGFloat = 256) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let inset = rect.insetBy(dx: size * 0.098, dy: size * 0.098)
            let path = NSBezierPath(roundedRect: inset, xRadius: size * 0.18, yRadius: size * 0.18)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
            shadow.shadowBlurRadius = size * 0.02
            shadow.shadowOffset = NSSize(width: 0, height: -size * 0.008)
            shadow.set()
            NSColor.white.setFill()
            path.fill()
            NSGraphicsContext.restoreGraphicsState()

            let now = Date()
            let wd = DateFormatter()
            wd.locale = Locale.current
            wd.dateFormat = "EEE"
            let weekday = wd.string(from: now).uppercased().replacingOccurrences(of: ".", with: "")
            let day = String(Calendar.current.component(.day, from: now))

            let p = NSMutableParagraphStyle()
            p.alignment = .center
            let wAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: size * 0.105, weight: .semibold),
                .foregroundColor: NSColor.systemRed,
                .paragraphStyle: p,
            ]
            let dAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: size * 0.40, weight: .light),
                .foregroundColor: NSColor.black.withAlphaComponent(0.85),
                .paragraphStyle: p,
            ]
            (weekday as NSString).draw(in: NSRect(x: inset.minX, y: inset.maxY - size * 0.20, width: inset.width, height: size * 0.14), withAttributes: wAttrs)
            (day as NSString).draw(in: NSRect(x: inset.minX, y: inset.minY + size * 0.08, width: inset.width, height: size * 0.50), withAttributes: dAttrs)
            return true
        }
    }
}

enum IconColor {
    static func hsb(_ img: NSImage) -> (h: CGFloat, s: CGFloat, b: CGFloat) {
        let w = 12, h = 12
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0)
        else { return (0, 0, 0) }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()

        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, sum: CGFloat = 0
        for x in 0..<w {
            for y in 0..<h {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let wt = c.alphaComponent * (0.15 + c.saturationComponent)
                r += c.redComponent * wt
                g += c.greenComponent * wt
                b += c.blueComponent * wt
                sum += wt
            }
        }
        guard sum > 0 else { return (0, 0, 0) }
        let avg = NSColor(deviceRed: r / sum, green: g / sum, blue: b / sum, alpha: 1)
        return (avg.hueComponent, avg.saturationComponent, avg.brightnessComponent)
    }
}
