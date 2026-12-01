import Foundation
import SQLite3

struct FolderData: Codable, Equatable {
    var name: String
    var apps: [String]
}

struct AppStats: Codable, Equatable {
    var count: Int = 0
    var last: Date?
}

struct OfflinePos: Codable, Equatable {
    var page: Int
    var slot: Int
    var folder: String?
}

struct LayoutData: Codable, Equatable {
    var pages: [[String]] = []
    var folders: [String: FolderData] = [:]
    var hidden: [String] = []
    var aliases: [String: String] = [:]
    var stats: [String: AppStats] = [:]
    var offline: [String: OfflinePos] = [:]
    var bundleIDs: [String: String] = [:]
    var initialized = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pages = try c.decodeIfPresent([[String]].self, forKey: .pages) ?? []
        folders = try c.decodeIfPresent([String: FolderData].self, forKey: .folders) ?? [:]
        hidden = try c.decodeIfPresent([String].self, forKey: .hidden) ?? []
        aliases = try c.decodeIfPresent([String: String].self, forKey: .aliases) ?? [:]
        stats = try c.decodeIfPresent([String: AppStats].self, forKey: .stats) ?? [:]
        offline = try c.decodeIfPresent([String: OfflinePos].self, forKey: .offline) ?? [:]
        bundleIDs = try c.decodeIfPresent([String: String].self, forKey: .bundleIDs) ?? [:]
        initialized = try c.decodeIfPresent(Bool.self, forKey: .initialized) ?? false
    }
}

struct LayoutBackup: Codable {
    var app = "OpenPad"
    var version = 1
    var created = Date()
    var layout: LayoutData
}

struct ImportedLayout {
    var pages: [[String]]
    var folders: [String: FolderData]
}

enum LayoutError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let m): return m }
    }
}

final class LayoutStore {
    static let shared = LayoutStore()

    var data = LayoutData()
    private var saveWork: DispatchWorkItem?

    static func isFolder(_ k: String) -> Bool { k.hasPrefix("folder:") }
    static func newFolderKey() -> String { "folder:" + UUID().uuidString }

    static var dataDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("OpenPad", isDirectory: true)
    }

    private var fileURL: URL { LayoutStore.dataDir.appendingPathComponent("layout.json") }

    func load() {
        if let d = try? Data(contentsOf: fileURL), let v = try? JSONDecoder().decode(LayoutData.self, from: d) {
            data = v
        }
    }

    func save() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        do {
            try FileManager.default.createDirectory(at: LayoutStore.dataDir, withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(data).write(to: fileURL, options: .atomic)
        } catch {
            NSLog("OpenPad: не удалось сохранить раскладку: \(error)")
        }
    }

    static func cascade(_ pages: inout [[String]], perPage: Int) {
        guard perPage > 0 else { return }
        var i = 0
        while i < pages.count {
            if pages[i].count > perPage {
                let overflow = Array(pages[i][perPage...])
                pages[i].removeSubrange(perPage...)
                if i + 1 < pages.count {
                    pages[i + 1].insert(contentsOf: overflow, at: 0)
                } else {
                    pages.append(overflow)
                }
            }
            i += 1
        }
    }

    static func compact(_ pages: inout [[String]]) {
        pages.removeAll { $0.isEmpty }
        if pages.isEmpty { pages = [[]] }
    }

    static func chunk(_ flat: [String], perPage: Int) -> [[String]] {
        guard !flat.isEmpty else { return [[]] }
        let n = max(1, perPage)
        return stride(from: 0, to: flat.count, by: n).map { Array(flat[$0..<min($0 + n, flat.count)]) }
    }

    func placedApps() -> Set<String> {
        var s = Set<String>()
        for k in data.pages.joined() {
            if LayoutStore.isFolder(k) {
                data.folders[k]?.apps.forEach { s.insert($0) }
            } else {
                s.insert(k)
            }
        }
        return s
    }

    func location(of key: String) -> (page: Int, slot: Int)? {
        for (p, page) in data.pages.enumerated() {
            if let s = page.firstIndex(of: key) { return (p, s) }
        }
        return nil
    }

    func folderContaining(_ app: String) -> String? {
        data.folders.first { $0.value.apps.contains(app) }?.key
    }

    func removeFromLayout(_ keys: Set<String>) {
        for p in data.pages.indices { data.pages[p].removeAll { keys.contains($0) } }
        for k in Array(data.folders.keys) { data.folders[k]?.apps.removeAll { keys.contains($0) } }
    }

    func cleanupFolders() {
        for p in data.pages.indices {
            data.pages[p] = data.pages[p].compactMap { k in
                guard LayoutStore.isFolder(k) else { return k }
                guard let f = data.folders[k] else { return nil }
                if f.apps.isEmpty { data.folders[k] = nil; return nil }
                if f.apps.count == 1 { data.folders[k] = nil; return f.apps[0] }
                return k
            }
        }
        let referenced = Set(data.pages.joined().filter(LayoutStore.isFolder))
        for k in Array(data.folders.keys) where !referenced.contains(k) { data.folders[k] = nil }
    }

    private func appendItem(_ k: String, perPage: Int) {
        if data.pages.isEmpty { data.pages = [[]] }
        if data.pages[data.pages.count - 1].count >= perPage {
            data.pages.append([k])
        } else {
            data.pages[data.pages.count - 1].append(k)
        }
    }

    func sync(apps: [String: AppInfo], perPage: Int) {
        let present = Set(apps.keys)

        for p in data.pages.indices {
            var newPage: [String] = []
            for (s, k) in data.pages[p].enumerated() {
                if LayoutStore.isFolder(k) {
                    if var f = data.folders[k] {
                        f.apps = f.apps.filter { a in
                            if present.contains(a) { return true }
                            if a.hasPrefix("/Volumes/") { data.offline[a] = OfflinePos(page: p, slot: s, folder: k) }
                            return false
                        }
                        data.folders[k] = f
                    }
                    newPage.append(k)
                } else if present.contains(k) {
                    newPage.append(k)
                } else if k.hasPrefix("/Volumes/") {
                    data.offline[k] = OfflinePos(page: p, slot: s, folder: nil)
                }
            }
            data.pages[p] = newPage
        }
        data.hidden.removeAll { !present.contains($0) && !$0.hasPrefix("/Volumes/") }
        let hidden = Set(data.hidden)
        if data.pages.isEmpty { data.pages = [[]] }

        var placed = placedApps()
        for (k, pos) in data.offline where present.contains(k) {
            data.offline[k] = nil
            if placed.contains(k) || hidden.contains(k) { continue }
            if let f = pos.folder, data.folders[f] != nil {
                data.folders[f]?.apps.append(k)
            } else {
                let p = min(max(0, pos.page), data.pages.count - 1)
                data.pages[p].insert(k, at: min(pos.slot, data.pages[p].count))
            }
            placed.insert(k)
        }
        cleanupFolders()

        placed = placedApps()
        var newcomers = apps.values.filter { !placed.contains($0.id) && !hidden.contains($0.id) }
        if !data.initialized {
            newcomers.sort { a, b in
                if a.isSystem != b.isSystem { return a.isSystem }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        } else {
            newcomers.sort { a, b in
                if a.dateAdded != b.dateAdded { return a.dateAdded < b.dateAdded }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
        for a in newcomers { appendItem(a.id, perPage: perPage) }
        data.initialized = true

        var bids: [String: String] = [:]
        for a in apps.values { if let b = a.bundleID { bids[a.id] = b } }
        data.bundleIDs = bids

        LayoutStore.cascade(&data.pages, perPage: perPage)
        LayoutStore.compact(&data.pages)
        save()
    }

    @discardableResult
    func merge(_ keys: [String], onto target: String, name: String) -> String? {
        let apps = keys.filter { !LayoutStore.isFolder($0) && $0 != target }
        guard !apps.isEmpty else { return nil }
        removeFromLayout(Set(apps))
        if LayoutStore.isFolder(target) {
            data.folders[target]?.apps.append(contentsOf: apps)
            cleanupFolders()
            save()
            return target
        }
        guard let loc = location(of: target) else {
            cleanupFolders(); save(); return nil
        }
        let fid = LayoutStore.newFolderKey()
        data.folders[fid] = FolderData(name: name, apps: [target] + apps)
        data.pages[loc.page][loc.slot] = fid
        cleanupFolders()
        save()
        return fid
    }

    @discardableResult
    func createFolder(from keys: [String], name: String) -> String? {
        let apps = keys.filter { !LayoutStore.isFolder($0) }
        guard apps.count >= 2 else { return nil }
        let anchor: (page: Int, slot: Int)
        if let l = location(of: apps[0]) {
            anchor = l
        } else if let l = apps.lazy.compactMap({ self.location(of: $0) }).first {
            anchor = l
        } else {
            return nil
        }
        let fid = LayoutStore.newFolderKey()
        data.pages[anchor.page][anchor.slot] = fid
        removeFromLayout(Set(apps))
        data.folders[fid] = FolderData(name: name, apps: apps)
        cleanupFolders()
        save()
        return fid
    }

    func moveToFolder(_ keys: [String], folder: String, sortBy name: (String) -> String) {
        let apps = keys.filter { !LayoutStore.isFolder($0) }
        guard data.folders[folder] != nil, !apps.isEmpty else { return }
        removeFromLayout(Set(apps))
        data.folders[folder]?.apps.append(contentsOf: apps)
        data.folders[folder]?.apps.sort { name($0).localizedStandardCompare(name($1)) == .orderedAscending }
        cleanupFolders()
        save()
    }

    func removeFromFolder(_ app: String, folder: String, perPage: Int) {
        guard let loc = location(of: folder) else { return }
        data.folders[folder]?.apps.removeAll { $0 == app }
        data.pages[loc.page].insert(app, at: loc.slot + 1)
        cleanupFolders()
        LayoutStore.cascade(&data.pages, perPage: perPage)
        save()
    }

    func moveToPage(_ keys: [String], page: Int, perPage: Int) {
        removeFromLayout(Set(keys))
        cleanupFolders()
        while data.pages.count <= page { data.pages.append([]) }
        data.pages[page].append(contentsOf: keys)
        LayoutStore.cascade(&data.pages, perPage: perPage)
        LayoutStore.compact(&data.pages)
        save()
    }

    func dissolve(_ folder: String, perPage: Int) {
        guard let f = data.folders[folder], let loc = location(of: folder) else { return }
        data.pages[loc.page].replaceSubrange(loc.slot...loc.slot, with: f.apps)
        data.folders[folder] = nil
        LayoutStore.cascade(&data.pages, perPage: perPage)
        save()
    }

    func hide(_ keys: [String]) {
        var apps: [String] = []
        for k in keys {
            if LayoutStore.isFolder(k) { apps += data.folders[k]?.apps ?? [] } else { apps.append(k) }
        }
        removeFromLayout(Set(keys).union(apps))
        cleanupFolders()
        for a in apps where !data.hidden.contains(a) { data.hidden.append(a) }
        LayoutStore.compact(&data.pages)
        save()
    }

    func unhide(_ key: String) {
        data.hidden.removeAll { $0 == key }
        save()
    }

    func recordLaunch(_ key: String) {
        var s = data.stats[key] ?? AppStats()
        s.count += 1
        s.last = Date()
        data.stats[key] = s
        save()
    }

    func setPages(fromFlat flat: [String], perPage: Int) {
        data.pages = LayoutStore.chunk(flat, perPage: perPage)
        save()
    }

    func normalize(perPage: Int) {
        LayoutStore.cascade(&data.pages, perPage: perPage)
        LayoutStore.compact(&data.pages)
        save()
    }

    func reset() {
        data.pages = []
        data.folders = [:]
        data.initialized = false
        save()
    }

    func exportBackup(to url: URL) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(LayoutBackup(layout: data)).write(to: url, options: .atomic)
    }

    func importBackup(from url: URL, apps: [String: AppInfo], perPage: Int) throws {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let backup = try dec.decode(LayoutBackup.self, from: Data(contentsOf: url))
        var src = backup.layout

        var byBundle: [String: String] = [:]
        for a in apps.values.sorted(by: { $0.id < $1.id }) {
            if let b = a.bundleID, byBundle[b] == nil || byBundle[b]!.hasPrefix("/Volumes/") { byBundle[b] = a.id }
        }
        func map(_ k: String) -> String? {
            if LayoutStore.isFolder(k) || apps[k] != nil || k.hasPrefix("/Volumes/") { return k }
            if let b = src.bundleIDs[k], let m = byBundle[b] { return m }
            return nil
        }
        var seen = Set<String>()
        func mapUnique(_ k: String) -> String? {
            guard let m = map(k), !seen.contains(m) else { return nil }
            seen.insert(m)
            return m
        }
        src.pages = src.pages.map { $0.compactMap(mapUnique) }
        for (fk, f) in src.folders {
            src.folders[fk]?.apps = f.apps.compactMap(mapUnique)
        }
        src.hidden = src.hidden.compactMap(map)
        var aliases: [String: String] = [:]
        for (k, v) in src.aliases { if let m = map(k) { aliases[m] = v } }
        src.aliases = aliases
        var stats: [String: AppStats] = [:]
        for (k, v) in src.stats { if let m = map(k) { stats[m] = v } }
        src.stats = stats
        src.initialized = true
        data = src
        cleanupFolders()
        sync(apps: apps, perPage: perPage)
    }

    static func launchpadDBPath() -> String? {
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        let n = confstr(_CS_DARWIN_USER_DIR, &buf, buf.count)
        guard n > 0 else { return nil }
        let p = String(cString: buf) + "com.apple.dock.launchpad/db/db"
        return FileManager.default.fileExists(atPath: p) ? p : nil
    }

    static func readLaunchpad(dbPath: String, apps: [String: AppInfo]) throws -> ImportedLayout {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("openpad-lp-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        for suffix in ["", "-wal", "-shm"] where fm.fileExists(atPath: dbPath + suffix) {
            try fm.copyItem(atPath: dbPath + suffix, toPath: tmp.appendingPathComponent("db" + suffix).path)
        }

        var db: OpaquePointer?
        guard sqlite3_open_v2(tmp.appendingPathComponent("db").path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            throw LayoutError.message(L("Не удалось открыть базу Launchpad"))
        }
        defer { sqlite3_close(db) }

        func text(_ st: OpaquePointer, _ i: Int32) -> String {
            guard let c = sqlite3_column_text(st, i) else { return "" }
            return String(cString: c)
        }
        func query(_ sql: String, _ row: (OpaquePointer) -> Void) {
            var st: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let st {
                while sqlite3_step(st) == SQLITE_ROW { row(st) }
            }
            sqlite3_finalize(st)
        }

        struct Item { let id: Int64; let uuid: String; let type: Int32; let parent: Int64; let ordering: Int64 }
        var items: [Item] = []
        var children: [Int64: [Item]] = [:]
        query("SELECT rowid, uuid, type, parent_id, ordering FROM items") { st in
            let it = Item(id: sqlite3_column_int64(st, 0), uuid: text(st, 1), type: sqlite3_column_int(st, 2),
                          parent: sqlite3_column_int64(st, 3), ordering: sqlite3_column_int64(st, 4))
            items.append(it)
            children[it.parent, default: []].append(it)
        }
        for k in Array(children.keys) { children[k]?.sort { $0.ordering < $1.ordering } }

        var bundles: [Int64: String] = [:]
        query("SELECT item_id, bundleid FROM apps") { st in bundles[sqlite3_column_int64(st, 0)] = text(st, 1) }
        var titles: [Int64: String] = [:]
        query("SELECT item_id, title FROM groups") { st in titles[sqlite3_column_int64(st, 0)] = text(st, 1) }

        guard let root = items.first(where: { $0.uuid == "ROOTPAGE" }) else {
            throw LayoutError.message(L("В базе Launchpad нет корневой страницы"))
        }

        var byBundle: [String: String] = [:]
        for a in apps.values.sorted(by: { $0.id < $1.id }) {
            if let b = a.bundleID, byBundle[b] == nil || byBundle[b]!.hasPrefix("/Volumes/") { byBundle[b] = a.id }
        }

        var seen = Set<String>()
        func appKey(_ itemID: Int64) -> String? {
            guard let b = bundles[itemID], let k = byBundle[b], !seen.contains(k) else { return nil }
            seen.insert(k)
            return k
        }
        func appsUnder(_ id: Int64) -> [String] {
            var r: [String] = []
            for c in children[id] ?? [] {
                if c.type == 4 || c.type == 5 {
                    if let k = appKey(c.id) { r.append(k) }
                } else if c.type == 2 || c.type == 3 {
                    r += appsUnder(c.id)
                }
            }
            return r
        }

        var pages: [[String]] = []
        var folders: [String: FolderData] = [:]
        for pg in children[root.id] ?? [] where pg.type == 3 && pg.uuid != "HOLDINGPAGE" {
            var page: [String] = []
            for c in children[pg.id] ?? [] {
                if c.type == 4 || c.type == 5 {
                    if let k = appKey(c.id) { page.append(k) }
                } else if c.type == 2 {
                    let list = appsUnder(c.id)
                    if list.count >= 2 {
                        let fid = newFolderKey()
                        let t = titles[c.id] ?? ""
                        folders[fid] = FolderData(name: t.isEmpty ? L("Папка") : t, apps: list)
                        page.append(fid)
                    } else if list.count == 1 {
                        page.append(list[0])
                    }
                }
            }
            if !page.isEmpty { pages.append(page) }
        }
        guard !pages.isEmpty else { throw LayoutError.message(L("В базе Launchpad не найдено ни одного установленного приложения")) }
        return ImportedLayout(pages: pages, folders: folders)
    }

    func applyImport(_ imp: ImportedLayout, apps: [String: AppInfo], perPage: Int) {
        let imported = Set(imp.pages.joined()).union(imp.folders.values.flatMap { $0.apps })
        data.hidden.removeAll { imported.contains($0) }
        data.pages = imp.pages
        data.folders = imp.folders
        data.initialized = true
        sync(apps: apps, perPage: perPage)
    }
}
