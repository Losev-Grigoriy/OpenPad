import AppKit
import SwiftUI

enum FocusField: Hashable { case search, rename, folderTitle }

struct Insets: Equatable {
    var top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0
}

enum ReorgRule { case name, dateAdded, lastOpened, frequency, color, ungroup, foldersFirst, foldersLast }

struct Metrics {
    let size: CGSize
    let cols: Int
    let rows: Int
    let grid: CGRect
    let cellW: CGFloat
    let cellH: CGFloat
    let icon: CGFloat
    let labelH: CGFloat
    let fontSize: CGFloat
    let scroll: Bool
    let searchY: CGFloat
    let dotsY: CGFloat

    init(size: CGSize, insets: Insets, p: Prefs) {
        self.size = size
        cols = max(2, min(15, p.columns))
        rows = max(1, min(15, p.rows))
        scroll = p.layoutMode == .scroll
        fontSize = CGFloat(p.labelFontSize)
        labelH = p.showNames ? fontSize * 1.35 + 5 : 0
        let top = insets.top + 80
        let bottom = insets.bottom + 56
        searchY = insets.top + 42
        dotsY = size.height - insets.bottom - 30
        let availW = max(200, size.width - insets.left - insets.right)
        let availH = max(200, size.height - top - bottom)
        let gw = min(availW * 0.84, CGFloat(cols) * 230)
        let gh = min(availH, CGFloat(rows) * 210)
        grid = CGRect(x: insets.left + (availW - gw) / 2, y: top + (availH - gh) / 2, width: gw, height: gh)
        cellW = gw / CGFloat(cols)
        cellH = gh / CGFloat(rows)
        let base = min(cellW * 0.64, (cellH - labelH - 14) * 0.92, 150)
        icon = max(24, min(cellW * 0.9, base * CGFloat(p.iconScale)))
    }

    var perPage: Int { cols * rows }

    func center(page: Int, slot: Int, pageOffset: CGFloat, scrollY: CGFloat) -> CGPoint {
        let r = slot / cols, c = slot % cols
        let x = grid.minX + (CGFloat(c) + 0.5) * cellW + (scroll ? 0 : CGFloat(page) * size.width - pageOffset)
        let y = grid.minY + (CGFloat(r) + 0.5) * cellH - (scroll ? scrollY : 0)
        return CGPoint(x: x, y: y)
    }

    func scrollCenter(slot: Int, scrollY: CGFloat) -> CGPoint {
        let r = slot / cols, c = slot % cols
        return CGPoint(x: grid.minX + (CGFloat(c) + 0.5) * cellW, y: grid.minY + (CGFloat(r) + 0.5) * cellH - scrollY)
    }

    func clampedSlot(at p: CGPoint, scrollY: CGFloat) -> Int {
        let rx = min(max(p.x - grid.minX, 1), grid.width - 1)
        let c = min(cols - 1, max(0, Int(floor(rx / cellW))))
        if scroll {
            let ry = max(0, p.y - grid.minY + scrollY)
            return Int(floor(ry / cellH)) * cols + c
        }
        let ry = min(max(p.y - grid.minY, 1), grid.height - 1)
        let r = min(rows - 1, max(0, Int(floor(ry / cellH))))
        return r * cols + c
    }

    func iconCenter(_ slotCenter: CGPoint) -> CGPoint {
        CGPoint(x: slotCenter.x, y: slotCenter.y - labelH / 2)
    }
}

struct FolderMetrics {
    let panel: CGRect
    let cols: Int
    let cellW: CGFloat
    let cellH: CGFloat
    let icon: CGFloat
    let titleH: CGFloat = 64
    let pad: CGFloat = 26

    init(count: Int, m: Metrics) {
        let n = max(1, count)
        cols = max(3, min(min(m.cols, 7), n))
        let rows = max(1, Int(ceil(Double(n) / Double(cols))))
        var cw = m.cellW, ch = m.cellH, ic = m.icon
        let maxH = m.size.height * 0.8
        let need = 64 + CGFloat(rows) * ch + 26 * 2
        if need > maxH {
            let s = max(0.35, (maxH - 64 - 52) / (CGFloat(rows) * ch))
            cw *= s; ch *= s; ic *= s
        }
        cellW = cw; cellH = ch; icon = ic
        let w = CGFloat(cols) * cw + 52
        let h = 64 + CGFloat(rows) * ch + 26
        panel = CGRect(x: (m.size.width - w) / 2, y: (m.size.height - h) / 2, width: w, height: h)
    }

    func center(_ i: Int) -> CGPoint {
        let r = i / cols, c = i % cols
        return CGPoint(x: panel.minX + pad + (CGFloat(c) + 0.5) * cellW,
                       y: panel.minY + titleH + (CGFloat(r) + 0.5) * cellH)
    }

    func slot(at p: CGPoint) -> Int {
        let c = min(cols - 1, max(0, Int(floor((p.x - panel.minX - pad) / cellW))))
        let r = max(0, Int(floor((p.y - panel.minY - titleH) / cellH)))
        return r * cols + c
    }
}

struct DragState {
    enum Origin: Equatable { case grid, folder(String) }
    var keys: [String]
    var origin: Origin
    var location: CGPoint
    var grabOffset: CGSize
    var base: [[String]]
    var insertPage: Int
    var insertSlot: Int
    var preview: [[String]]
    var folderBase: [String] = []
    var folderInsert: Int = 0
    var folderPreview: [String] = []
    var pulledOut = false
    var mergeCandidate: String?
    var mergeSince: Date?
    var mergeTarget: String?
    var edgeDir = 0
    var edgeSince: Date?
    var outsideSince: Date?

    var fromFolder: String? {
        if case .folder(let f) = origin { return f }
        return nil
    }
}

struct GridEntry: Identifiable {
    let id: String
    let pos: CGPoint
    let z: Double
    let dragged: Bool
}

final class LauncherVM: ObservableObject {
    static let shared = LauncherVM()

    let settings = Settings.shared
    let store = LayoutStore.shared
    let catalog = AppCatalog.shared

    @Published var size: CGSize = CGSize(width: 1440, height: 900)
    @Published var insets = Insets()
    @Published var wallpaper: NSImage?
    @Published var appear: Double = 0

    @Published var displayPages: [[String]] = [[]]
    @Published var page = 0
    @Published var pageDrag: CGFloat = 0
    @Published var scrollY: CGFloat = 0

    @Published var query = "" { didSet { if query != oldValue { queryChanged() } } }
    @Published var results: [String] = []
    @Published var resultsScroll: CGFloat = 0

    @Published var openFolder: String?
    @Published var folderHidden = false

    @Published var selection: Set<String> = []
    @Published var highlighted: String?
    @Published var editMode = false { didSet { if editMode != oldValue { WiggleClock.shared.run(editMode) } } }
    @Published var renamingKey: String?
    @Published var renameText = ""
    @Published var rubberBand: CGRect?
    @Published var drag: DragState?
    @Published var toast: String?

    @Published var focusSearchToken = 0
    @Published var renameFocusToken = 0
    @Published var folderTitleFocusToken = 0
    var focusedField: FocusField?

    private var searchIndex: [SearchEntry] = []
    private var dragTimer: Timer?
    private var suppressTapUntil = Date.distantPast
    private var optionEditMode = false
    private var lastWheelFlip = Date.distantPast
    private var lastScrollDelta: CGFloat = 0
    private var toastToken = 0
    private var rubberBaseSelection: Set<String> = []

    var metrics: Metrics { Metrics(size: size, insets: insets, p: settings.p) }
    var perPage: Int { settings.p.perPage }
    var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    var currentPages: [[String]] { drag?.preview ?? displayPages }
    var isPaged: Bool { settings.p.layoutMode == .paged }

    func app(_ key: String) -> AppInfo? { catalog.apps[key] }

    func displayName(_ key: String) -> String {
        if LayoutStore.isFolder(key) { return store.data.folders[key]?.name ?? L("Папка") }
        if let a = store.data.aliases[key], !a.isEmpty { return a }
        return catalog.apps[key]?.name ?? (key as NSString).lastPathComponent
    }

    func folderApps(_ fid: String) -> [AppInfo] {
        (store.data.folders[fid]?.apps ?? []).compactMap { catalog.apps[$0] }
    }

    func canUninstall(_ key: String) -> Bool {
        guard let a = app(key) else { return false }
        return Uninstaller.canUninstall(a)
    }

    var allFolders: [(String, String)] {
        store.data.folders.map { ($0.key, $0.value.name) }
            .sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
    }

    var canMoveToPage: Bool { isPaged && settings.p.sortMode == .manual }

    func catalogChanged() {
        store.sync(apps: catalog.apps, perPage: perPage)
        IconCache.shared.clear()
        rebuild()
    }

    func rebuild() {
        let p = settings.p
        var top: [[String]]
        if p.sortMode == .manual {
            top = store.data.pages
        } else {
            top = LayoutStore.chunk(sortedTopLevel(p.sortMode), perPage: perPage)
        }
        if p.layoutMode == .scroll { top = [top.flatMap { $0 }] }
        if top.isEmpty { top = [[]] }
        displayPages = top
        if page >= top.count { page = max(0, top.count - 1) }
        scrollY = min(scrollY, maxScroll(count: top.first?.count ?? 0))
        rebuildSearchIndex()
        if isSearching { updateSearch() }
        if let f = openFolder, store.data.folders[f] == nil { openFolder = nil }
        if let h = highlighted, !h.isEmpty, locate(h, in: displayPages) == nil,
           !(store.data.folders.values.contains { $0.apps.contains(h) }), !results.contains(h) {
            highlighted = nil
        }
    }

    private func appsOf(_ k: String) -> [AppInfo] {
        if LayoutStore.isFolder(k) { return folderApps(k) }
        return app(k).map { [$0] } ?? []
    }

    func sortedTopLevel(_ mode: SortMode) -> [String] {
        let items = store.data.pages.flatMap { $0 }
        let nameSort: (String, String) -> Bool = { self.displayName($0).localizedStandardCompare(self.displayName($1)) == .orderedAscending }
        switch mode {
        case .manual:
            return items
        case .name:
            return items.sorted(by: nameSort)
        case .dateAdded:
            func d(_ k: String) -> Date { appsOf(k).map(\.dateAdded).max() ?? .distantPast }
            return items.sorted { d($0) != d($1) ? d($0) > d($1) : nameSort($0, $1) }
        case .lastOpened:
            func d(_ k: String) -> Date {
                appsOf(k).map { a in max(store.data.stats[a.id]?.last ?? .distantPast, a.lastUsed ?? .distantPast) }.max() ?? .distantPast
            }
            return items.sorted { d($0) != d($1) ? d($0) > d($1) : nameSort($0, $1) }
        case .frequency:
            func c(_ k: String) -> Int { appsOf(k).reduce(0) { $0 + (store.data.stats[$1.id]?.count ?? 0) } }
            return items.sorted { c($0) != c($1) ? c($0) > c($1) : nameSort($0, $1) }
        }
    }

    func locate(_ key: String, in pages: [[String]]) -> (Int, Int)? {
        for (p, pg) in pages.enumerated() { if let s = pg.firstIndex(of: key) { return (p, s) } }
        return nil
    }

    func prepareForShow(lastHide: Date) {
        if Date().timeIntervalSince(catalog.lastScan) > 20 { catalog.scan() }
        switch settings.p.returnPolicy {
        case .lastPosition: break
        case .firstPage: page = 0; scrollY = 0
        case .afterDelay:
            if Date().timeIntervalSince(lastHide) > settings.p.returnDelay { page = 0; scrollY = 0 }
        }
        query = ""
        openFolder = nil
        folderHidden = false
        selection = []
        highlighted = nil
        editMode = false
        renamingKey = nil
        drag = nil
        pageDrag = 0
        rebuild()
    }

    func willHide() {
        if renamingKey != nil { commitRename() }
        if drag != nil { cancelDrag() }
        stopDragTimer()
        editMode = false
        optionEditMode = false
    }

    func didHide() {
        query = ""
        openFolder = nil
        selection = []
        highlighted = nil
        pageDrag = 0
        rubberBand = nil
    }

    func focusSearch() { focusSearchToken += 1 }

    func showToast(_ s: String) {
        toastToken += 1
        let t = toastToken
        withAnimation(.easeOut(duration: 0.2)) { toast = s }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            if self.toastToken == t { withAnimation(.easeIn(duration: 0.3)) { self.toast = nil } }
        }
    }

    private func rebuildSearchIndex() {
        var keys: [String] = store.data.pages.flatMap { $0 }.flatMap { k in
            LayoutStore.isFolder(k) ? (store.data.folders[k]?.apps ?? []) : [k]
        }
        if settings.p.showHiddenInSearch { keys += store.data.hidden.filter { catalog.apps[$0] != nil } }
        searchIndex = keys.compactMap { k in
            guard let a = catalog.apps[k] else { return nil }
            var names: [String] = []
            if let al = store.data.aliases[k], !al.isEmpty { names.append(al) }
            names += [a.name, a.fileName] + a.altNames
            return SearchEngine.entry(key: k, names: names)
        }
    }

    private func queryChanged() {
        if isSearching, openFolder != nil {
            withAnimation(.easeOut(duration: 0.2)) { openFolder = nil }
        }
        selection = []
        updateSearch()
    }

    private func updateSearch() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else {
            results = []
            highlighted = nil
            return
        }
        let queries = Array(Set([SearchEngine.norm(q), SearchEngine.latin(q)]))
        let scored: [(SearchEntry, Int)] = searchIndex.compactMap { e in
            SearchEngine.score(e, queries: queries).map { (e, $0) }
        }
        results = scored.sorted { a, b in
            if a.1 != b.1 { return a.1 > b.1 }
            if a.0.nameLength != b.0.nameLength { return a.0.nameLength < b.0.nameLength }
            return displayName(a.0.key).localizedStandardCompare(displayName(b.0.key)) == .orderedAscending
        }.map(\.0.key)
        highlighted = results.first
        resultsScroll = 0
    }

    func open(_ key: String) {
        if LayoutStore.isFolder(key) { openFolderAnimated(key); return }
        guard let a = app(key) else { return }
        launch([a])
    }

    func launch(_ apps: [AppInfo]) {
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        for a in apps {
            store.recordLaunch(a.id)
            NSWorkspace.shared.openApplication(at: a.url, configuration: cfg) { _, err in
                if let err {
                    DispatchQueue.main.async {
                        let al = NSAlert(error: err)
                        al.runModal()
                    }
                }
            }
        }
        LauncherController.shared.hide(restoreFocus: false)
    }

    func openSelected() {
        let apps = orderedSelection().compactMap { app($0) }
        if !apps.isEmpty { launch(apps) }
    }

    private func orderedSelection() -> [String] {
        let flat = displayPages.flatMap { $0 }
        var out = flat.filter { selection.contains($0) }
        for (_, f) in store.data.folders { out += f.apps.filter { selection.contains($0) && !out.contains($0) } }
        return out
    }

    func openFolderAnimated(_ fid: String, rename: Bool = false) {
        guard store.data.folders[fid] != nil else { return }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            openFolder = fid
            folderHidden = false
        }
        if rename {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.folderTitleFocusToken += 1 }
        }
    }

    func closeFolder() {
        guard let f = openFolder else { return }
        if focusedField == .folderTitle { focusSearch() }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { openFolder = nil }
        if let h = highlighted, store.data.folders[f]?.apps.contains(h) == true { highlighted = f }
    }

    func folderNameBinding(_ fid: String) -> Binding<String> {
        Binding(get: { self.store.data.folders[fid]?.name ?? "" },
                set: { v in
                    self.store.data.folders[fid]?.name = v
                    self.store.save()
                    self.objectWillChange.send()
                })
    }

    func tap(_ key: String, folder: String?) {
        if Date() < suppressTapUntil { return }
        if renamingKey != nil { commitRename(); return }
        if NSEvent.modifierFlags.contains(.command) {
            if selection.contains(key) { selection.remove(key) } else { selection.insert(key) }
            return
        }
        if editMode && !optionEditMode { editMode = false; return }
        selection = []
        open(key)
    }

    func longPressed(_ key: String) {
        guard drag == nil, !isSearching else { return }
        suppressTapUntil = Date().addingTimeInterval(0.6)
        editMode = true
    }

    func backgroundTapped() {
        if renamingKey != nil { commitRename(); return }
        if editMode { editMode = false; return }
        if !selection.isEmpty { selection = []; return }
        if focusedField == .folderTitle { focusSearch(); return }
        if openFolder != nil { closeFolder(); return }
        if settings.p.closeOnEmptyClick { LauncherController.shared.hide() }
    }

    func flagsChanged(_ e: NSEvent) {
        guard settings.p.optionForEditMode else { return }
        let opt = e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .option
        if opt && !editMode && focusedField != .rename && focusedField != .folderTitle {
            optionEditMode = true
            editMode = true
        } else if !e.modifierFlags.contains(.option) && optionEditMode {
            optionEditMode = false
            editMode = false
        }
    }

    func startRename(_ key: String) {
        if LayoutStore.isFolder(key) { openFolderAnimated(key, rename: true); return }
        renameText = displayName(key)
        renamingKey = key
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.renameFocusToken += 1 }
    }

    func commitRename() {
        guard let k = renamingKey else { return }
        let t = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        let orig = app(k)?.name
        if t.isEmpty || t == orig { store.data.aliases[k] = nil } else { store.data.aliases[k] = t }
        store.save()
        renamingKey = nil
        rebuildSearchIndex()
        focusSearch()
    }

    func cancelRename() {
        renamingKey = nil
        focusSearch()
    }

    func resetAlias(_ key: String) {
        store.data.aliases[key] = nil
        store.save()
        rebuildSearchIndex()
        objectWillChange.send()
    }

    func showInFinder(_ key: String) {
        guard let a = app(key) else { return }
        LauncherController.shared.hide(restoreFocus: false)
        NSWorkspace.shared.activateFileViewerSelecting([a.url])
    }

    func getInfo(_ key: String) {
        guard let a = app(key) else { return }
        LauncherController.shared.hide(restoreFocus: false)
        let path = a.url.path.replacingOccurrences(of: "\"", with: "\\\"")
        let src = """
        tell application "Finder"
            activate
            open information window of (POSIX file "\(path)" as alias)
        end tell
        """
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            var err: NSDictionary?
            NSAppleScript(source: src)?.executeAndReturnError(&err)
        }
    }

    func addToDock(_ keys: [String]) {
        let urls = keys.flatMap { appsOf($0) }.map(\.url)
        let n = DockUtil.add(urls)
        showToast(n > 0 ? L("Добавлено в Dock") : L("Уже есть в Dock"))
    }

    func hide(_ keys: [String]) {
        store.hide(keys)
        selection = []
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { rebuild() }
        showToast(keys.count == 1 ? L("Скрыто. Вернуть: Настройки → Приложения") : L("Скрыто: %@", "\(keys.count)"))
    }

    func unhide(_ key: String) {
        store.unhide(key)
        catalogChanged()
    }

    func moveToFolder(_ keys: [String], _ fid: String) {
        store.moveToFolder(keys, folder: fid, sortBy: displayName)
        selection = []
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { rebuild() }
    }

    func removeFromFolder(_ key: String, _ fid: String) {
        store.removeFromFolder(key, folder: fid, perPage: perPage)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { rebuild() }
    }

    func folderFromSelection() {
        let keys = orderedSelection()
        let name = folderName(for: keys)
        if let fid = store.createFolder(from: keys, name: name) {
            selection = []
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { rebuild() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.openFolderAnimated(fid, rename: true) }
        }
    }

    func moveToPage(_ keys: [String], _ p: Int) {
        store.moveToPage(keys, page: p, perPage: perPage)
        selection = []
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { rebuild() }
    }

    func dissolve(_ fid: String) {
        if openFolder == fid { openFolder = nil }
        store.dissolve(fid, perPage: perPage)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { rebuild() }
    }

    func requestUninstall(_ key: String) {
        guard let a = app(key) else { return }
        guard Uninstaller.canUninstall(a) else {
            showToast(L("Системное приложение удалить нельзя"))
            return
        }
        LauncherController.shared.presentUninstall(a)
    }

    func folderName(for keys: [String]) -> String {
        let cats = keys.compactMap { app($0)?.category }
        let names: [(String, String)] = [
            ("games", L("Игры")), ("productivity", L("Продуктивность")), ("utilities", L("Утилиты")),
            ("developer-tools", L("Разработка")), ("social-networking", L("Общение")), ("graphics-design", L("Творчество")),
            ("photography", L("Фото")), ("video", L("Видео")), ("music", L("Музыка")), ("entertainment", L("Развлечения")),
            ("education", L("Обучение")), ("business", L("Бизнес")), ("finance", L("Финансы")), ("reference", L("Справка")),
            ("news", L("Новости")), ("lifestyle", L("Образ жизни")), ("travel", L("Путешествия")), ("sports", L("Спорт")),
            ("medical", L("Медицина")), ("healthcare-fitness", L("Здоровье")), ("weather", L("Погода")),
        ]
        func title(_ c: String) -> String? {
            if c.hasSuffix("-games") { return L("Игры") }
            return names.first { c.hasSuffix("." + $0.0) }?.1
        }
        let titles = cats.compactMap(title)
        if let first = titles.first { return first }
        return L("Папка")
    }

    func reorganize(_ rule: ReorgRule) {
        var flat = store.data.pages.flatMap { $0 }
        switch rule {
        case .name: flat = sortedTopLevel(.name)
        case .dateAdded: flat = sortedTopLevel(.dateAdded)
        case .lastOpened: flat = sortedTopLevel(.lastOpened)
        case .frequency: flat = sortedTopLevel(.frequency)
        case .color:
            var keyCache: [String: (Int, CGFloat, CGFloat)] = [:]
            for k in flat {
                if LayoutStore.isFolder(k) { keyCache[k] = (2, 0, 0); continue }
                guard let a = app(k) else { keyCache[k] = (2, 0, 0); continue }
                let c = IconColor.hsb(IconCache.shared.icon(for: a))
                keyCache[k] = c.s > 0.22 ? (0, c.h, c.b) : (1, -c.b, 0)
            }
            flat.sort { a, b in
                let x = keyCache[a]!, y = keyCache[b]!
                if x.0 != y.0 { return x.0 < y.0 }
                if x.1 != y.1 { return x.1 < y.1 }
                return x.2 > y.2
            }
        case .ungroup:
            flat = flat.flatMap { LayoutStore.isFolder($0) ? (store.data.folders[$0]?.apps ?? []) : [$0] }
            store.data.folders = [:]
        case .foldersFirst:
            flat = flat.filter(LayoutStore.isFolder) + flat.filter { !LayoutStore.isFolder($0) }
        case .foldersLast:
            flat = flat.filter { !LayoutStore.isFolder($0) } + flat.filter(LayoutStore.isFolder)
        }
        store.setPages(fromFlat: flat, perPage: perPage)
        if settings.p.sortMode != .manual { settings.p.sortMode = .manual }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            page = 0
            rebuild()
        }
    }

    func importLaunchpad(path: String) -> String? {
        do {
            let imp = try LayoutStore.readLaunchpad(dbPath: path, apps: catalog.apps)
            store.applyImport(imp, apps: catalog.apps, perPage: perPage)
            if settings.p.sortMode != .manual { settings.p.sortMode = .manual }
            page = 0
            rebuild()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func openSettings() {
        SettingsWindowController.shared.show()
    }

    func restart() {
        let path = Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 0.6; /usr/bin/open \"\(path)\""]
        try? p.run()
        NSApp.terminate(nil)
    }

    func goTo(_ p: Int, animated: Bool = true) {
        let count = currentPages.count
        let np = max(0, min(count - 1, p))
        if animated {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.88)) {
                page = np
                pageDrag = 0
            }
        } else {
            page = np
            pageDrag = 0
        }
    }

    func maxScroll(count: Int) -> CGFloat {
        let m = metrics
        let rows = Int(ceil(Double(count) / Double(m.cols)))
        return max(0, CGFloat(rows) * m.cellH - m.grid.height)
    }

    func handleScroll(_ e: NSEvent) {
        if openFolder != nil && !folderHidden { return }
        let precise = e.hasPreciseScrollingDeltas
        if isSearching {
            let dy = precise ? e.scrollingDeltaY : e.scrollingDeltaY * 14
            resultsScroll = min(max(0, resultsScroll - dy), maxScroll(count: results.count))
            return
        }
        if !isPaged {
            let dy = precise ? e.scrollingDeltaY : e.scrollingDeltaY * 14
            scrollY = min(max(0, scrollY - dy), maxScroll(count: displayPages.first?.count ?? 0))
            if drag != nil { updateDragTarget() }
            return
        }
        if !precise || (e.phase.isEmpty && e.momentumPhase.isEmpty) {
            let d = abs(e.scrollingDeltaY) >= abs(e.scrollingDeltaX) ? e.scrollingDeltaY : e.scrollingDeltaX
            guard abs(d) > 0.1 else { return }
            guard Date().timeIntervalSince(lastWheelFlip) > 0.28 else { return }
            lastWheelFlip = Date()
            let dir = d > 0 ? -1 : 1
            if drag != nil { flipDuringDrag(dir) } else { goTo(page + dir) }
            return
        }
        if !e.momentumPhase.isEmpty { return }
        if e.phase.contains(.began) {
            pageDrag = 0
            lastScrollDelta = 0
        }
        if e.phase.contains(.changed) || e.phase.contains(.began) {
            let d = abs(e.scrollingDeltaX) >= abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
            let count = currentPages.count
            var nd = d
            if (page == 0 && pageDrag + d > 0) || (page >= count - 1 && pageDrag + d < 0) { nd = d * 0.3 }
            pageDrag += nd
            if abs(d) > 0.5 { lastScrollDelta = d }
        }
        if e.phase.contains(.ended) || e.phase.contains(.cancelled) {
            finishPageDrag(flick: lastScrollDelta)
        }
    }

    func finishPageDrag(flick: CGFloat = 0) {
        let w = max(1, size.width)
        var target = page
        if pageDrag < -w * 0.12 || (flick < -12 && pageDrag < 0) { target = page + 1 }
        else if pageDrag > w * 0.12 || (flick > 12 && pageDrag > 0) { target = page - 1 }
        goTo(target)
    }

    func backgroundDragChanged(start: CGPoint, location: CGPoint, translation: CGSize) {
        if rubberBand != nil || NSEvent.modifierFlags.contains(.command) {
            if rubberBand == nil { rubberBaseSelection = selection }
            let r = CGRect(x: min(start.x, location.x), y: min(start.y, location.y),
                           width: abs(location.x - start.x), height: abs(location.y - start.y))
            rubberBand = r
            var sel = rubberBaseSelection
            for e in gridEntries(metrics) where r.contains(e.pos) { sel.insert(e.id) }
            selection = sel
            return
        }
        guard isPaged, !isSearching, openFolder == nil else { return }
        let count = currentPages.count
        var t = translation.width
        if (page == 0 && t > 0) || (page >= count - 1 && t < 0) { t *= 0.3 }
        pageDrag = t
    }

    func backgroundDragEnded(predicted: CGSize) {
        if rubberBand != nil {
            rubberBand = nil
            return
        }
        guard isPaged, !isSearching else { return }
        finishPageDrag(flick: (predicted.width - pageDrag) / 10)
    }

    func handleKey(_ e: NSEvent) -> Bool {
        let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let cmd = flags.contains(.command)
        let code = e.keyCode

        if focusedField == .rename || focusedField == .folderTitle {
            if code == 53 {
                if focusedField == .rename { cancelRename() } else { focusSearch() }
                return true
            }
            if focusedField == .folderTitle && (code == 36 || code == 76) { focusSearch(); return true }
            return false
        }
        if let tv = e.window?.firstResponder as? NSTextView, tv.hasMarkedText() { return false }

        switch code {
        case 53:
            escape()
            return true
        case 36, 76:
            activateReturn()
            return true
        case 123:
            if cmd { goTo(page - 1) } else { moveHighlight(dx: -1, dy: 0) }
            return true
        case 124:
            if cmd { goTo(page + 1) } else { moveHighlight(dx: 1, dy: 0) }
            return true
        case 125:
            if cmd { jumpToEnd() } else { moveHighlight(dx: 0, dy: 1) }
            return true
        case 126:
            if cmd { jumpToStart() } else { moveHighlight(dx: 0, dy: -1) }
            return true
        default:
            break
        }
        if cmd {
            let c = e.charactersIgnoringModifiers?.lowercased() ?? ""
            if c == "," { openSettings(); return true }
            if c == "q" { LauncherController.shared.confirmQuit(); return true }
            if c == "w" { LauncherController.shared.hide(); return true }
            return false
        }
        if focusedField != .search { focusSearch() }
        return false
    }

    func escape() {
        if drag != nil { cancelDrag(); return }
        if renamingKey != nil { cancelRename(); return }
        if editMode { editMode = false; return }
        if !selection.isEmpty { selection = []; return }
        if openFolder != nil { closeFolder(); return }
        if !query.isEmpty { query = ""; return }
        LauncherController.shared.hide()
    }

    func activateReturn() {
        if !selection.isEmpty { openSelected(); return }
        if let h = highlighted {
            open(h)
            if LayoutStore.isFolder(h) { highlighted = store.data.folders[h]?.apps.first }
            return
        }
        if isSearching, let f = results.first { open(f) }
    }

    private func jumpToStart() {
        if isPaged { goTo(0) } else { withAnimation(.easeOut(duration: 0.3)) { scrollY = 0 } }
        highlighted = displayPages.first?.first
    }

    private func jumpToEnd() {
        if isPaged { goTo(displayPages.count - 1) } else {
            withAnimation(.easeOut(duration: 0.3)) { scrollY = maxScroll(count: displayPages.first?.count ?? 0) }
        }
        highlighted = displayPages.last?.last
    }

    func moveHighlight(dx: Int, dy: Int) {
        let m = metrics
        if let fid = openFolder, let f = store.data.folders[fid] {
            moveIn(f.apps, cols: FolderMetrics(count: f.apps.count, m: m).cols, dx: dx, dy: dy)
            return
        }
        if isSearching {
            moveIn(results, cols: m.cols, dx: dx, dy: dy)
            if let h = highlighted, let i = results.firstIndex(of: h) {
                resultsScroll = scrollToShow(slot: i, current: resultsScroll, count: results.count)
            }
            return
        }
        let pages = displayPages
        let flat = pages.flatMap { $0 }
        guard !flat.isEmpty else { return }
        guard let h = highlighted, let (p, s) = locate(h, in: pages) else {
            highlighted = (isPaged ? pages[safe: page]?.first : nil) ?? flat.first
            return
        }
        if dx != 0 {
            guard let i = flat.firstIndex(of: h), flat.indices.contains(i + dx) else { return }
            highlighted = flat[i + dx]
        } else {
            let ns = s + dy * m.cols
            if pages[p].indices.contains(ns) { highlighted = pages[p][ns] }
            else if dy > 0, ns < ((pages[p].count + m.cols - 1) / m.cols) * m.cols, let last = pages[p].last { highlighted = last }
        }
        guard let nh = highlighted, let (np, ns) = locate(nh, in: pages) else { return }
        if isPaged {
            if np != page { goTo(np) }
        } else {
            let target = scrollToShow(slot: ns, current: scrollY, count: pages[0].count)
            if target != scrollY { withAnimation(.easeOut(duration: 0.25)) { scrollY = target } }
        }
    }

    private func scrollToShow(slot: Int, current: CGFloat, count: Int) -> CGFloat {
        let m = metrics
        let r = CGFloat(slot / m.cols)
        let top = r * m.cellH, bottom = top + m.cellH
        var y = current
        if top < current { y = top } else if bottom > current + m.grid.height { y = bottom - m.grid.height }
        return min(max(0, y), maxScroll(count: count))
    }

    private func moveIn(_ list: [String], cols: Int, dx: Int, dy: Int) {
        guard !list.isEmpty else { return }
        guard let h = highlighted, let i = list.firstIndex(of: h) else { highlighted = list.first; return }
        let n = i + dx + dy * cols
        if list.indices.contains(n) { highlighted = list[n] }
    }

    func gridEntries(_ m: Metrics) -> [GridEntry] {
        let pages = currentPages
        var out: [GridEntry] = []
        let fromFolder = drag?.fromFolder != nil
        let draggedKeys: [String] = (drag != nil && !fromFolder) ? drag!.keys : []
        let skip: Set<String> = fromFolder ? Set(drag!.keys) : []
        if m.scroll {
            let list = pages.first ?? []
            let firstRow = max(0, Int(floor(scrollY / m.cellH)) - 1)
            let lastRow = Int(ceil((scrollY + m.grid.height) / m.cellH)) + 1
            for (i, k) in list.enumerated() where !skip.contains(k) {
                let r = i / m.cols
                if (r >= firstRow && r <= lastRow) || draggedKeys.contains(k) {
                    out.append(GridEntry(id: k, pos: m.center(page: 0, slot: i, pageOffset: 0, scrollY: scrollY), z: 0, dragged: false))
                }
            }
        } else {
            let offset = CGFloat(page) * m.size.width - pageDrag
            let lo = max(0, page - 1), hi = min(pages.count - 1, page + 1)
            if lo <= hi {
                for p in lo...hi {
                    for (s, k) in pages[p].enumerated() where !skip.contains(k) {
                        out.append(GridEntry(id: k, pos: m.center(page: p, slot: s, pageOffset: offset, scrollY: 0), z: 0, dragged: false))
                    }
                }
            }
        }
        if let d = drag, !draggedKeys.isEmpty {
            for (i, k) in draggedKeys.enumerated() {
                let pos = CGPoint(x: d.location.x - d.grabOffset.width + CGFloat(i) * 6,
                                  y: d.location.y - d.grabOffset.height + CGFloat(i) * 6)
                let e = GridEntry(id: k, pos: pos, z: 100 - Double(i), dragged: true)
                if let idx = out.firstIndex(where: { $0.id == k }) { out[idx] = e } else { out.append(e) }
            }
        }
        return out
    }

    func dragChanged(_ key: String, location: CGPoint, inFolder: String?) {
        if drag == nil {
            beginDrag(key, location: location, inFolder: inFolder)
            return
        }
        drag?.location = location
        updateDragTarget()
    }

    private func beginDrag(_ key: String, location: CGPoint, inFolder: String?) {
        guard !isSearching, renamingKey == nil else { return }
        let m = metrics
        if settings.p.sortMode != .manual {
            store.setPages(fromFlat: displayPages.flatMap { $0 }, perPage: perPage)
            settings.p.sortMode = .manual
            rebuild()
            showToast(L("Сортировка переключена на «Вручную»"))
        }
        highlighted = nil
        if let fid = inFolder {
            guard let f = store.data.folders[fid], let idx = f.apps.firstIndex(of: key) else { return }
            let fm = FolderMetrics(count: f.apps.count, m: m)
            let c = fm.center(idx)
            var d = DragState(keys: [key], origin: .folder(fid), location: location,
                              grabOffset: CGSize(width: location.x - c.x, height: location.y - c.y),
                              base: displayPages, insertPage: page, insertSlot: 0, preview: displayPages)
            d.folderBase = f.apps.filter { $0 != key }
            d.folderInsert = idx
            d.folderPreview = f.apps
            drag = d
        } else {
            var keys = [key]
            if selection.contains(key) && selection.count > 1 {
                keys = [key] + displayPages.flatMap { $0 }.filter { selection.contains($0) && $0 != key }
            }
            let set = Set(keys)
            let base = displayPages.map { $0.filter { !set.contains($0) } }
            let loc = locate(key, in: displayPages) ?? (page, 0)
            let c = m.center(page: loc.0, slot: loc.1, pageOffset: CGFloat(page) * m.size.width - pageDrag, scrollY: scrollY)
            var d = DragState(keys: keys, origin: .grid, location: location,
                              grabOffset: CGSize(width: location.x - c.x, height: location.y - c.y),
                              base: base, insertPage: loc.0, insertSlot: loc.1, preview: displayPages)
            d.preview = computePreview(d)
            drag = d
        }
        startDragTimer()
    }

    private func computePreview(_ d: DragState) -> [[String]] {
        var p = d.base
        let ip = isPaged ? d.insertPage : 0
        while p.count <= ip { p.append([]) }
        let s = min(max(0, d.insertSlot), p[ip].count)
        p[ip].insert(contentsOf: d.keys, at: s)
        if isPaged { LayoutStore.cascade(&p, perPage: perPage) }
        return p
    }

    private func canMerge(_ keys: [String], into target: String) -> Bool {
        !keys.contains(where: LayoutStore.isFolder) && !keys.contains(target)
    }

    private func updateDragTarget() {
        guard var d = drag else { return }
        let m = metrics
        let loc = d.location

        if let fid = d.fromFolder, !d.pulledOut {
            let fm = FolderMetrics(count: store.data.folders[fid]?.apps.count ?? 1, m: m)
            if fm.panel.insetBy(dx: -12, dy: -12).contains(loc) {
                d.outsideSince = nil
                let s = min(fm.slot(at: loc), d.folderBase.count)
                if s != d.folderInsert {
                    d.folderInsert = s
                    var fp = d.folderBase
                    fp.insert(contentsOf: d.keys, at: s)
                    let newPreview = fp
                    drag = d
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { drag?.folderPreview = newPreview }
                    return
                }
            } else if d.outsideSince == nil {
                d.outsideSince = Date()
            }
            drag = d
            return
        }

        let ip = isPaged ? page : 0
        let slot = m.clampedSlot(at: loc, scrollY: scrollY)
        let previewPage = ip < d.preview.count ? d.preview[ip] : []
        if slot < previewPage.count {
            let k = previewPage[slot]
            if !d.keys.contains(k) && canMerge(d.keys, into: k) {
                let c = m.iconCenter(m.center(page: ip, slot: slot, pageOffset: isPaged ? CGFloat(page) * m.size.width : 0, scrollY: scrollY))
                if hypot(loc.x - c.x, loc.y - c.y) < m.icon * 0.36 {
                    if d.mergeCandidate != k {
                        d.mergeCandidate = k
                        d.mergeSince = Date()
                        d.mergeTarget = nil
                    }
                    drag = d
                    return
                }
            }
        }
        d.mergeCandidate = nil
        d.mergeSince = nil
        let hadTarget = d.mergeTarget != nil
        d.mergeTarget = nil
        let baseCount = ip < d.base.count ? d.base[ip].count : 0
        let newSlot = min(slot, baseCount)
        if newSlot != d.insertSlot || ip != d.insertPage {
            d.insertSlot = newSlot
            d.insertPage = ip
            let pv = computePreview(d)
            drag = d
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { drag?.preview = pv }
        } else if hadTarget {
            withAnimation(.easeOut(duration: 0.15)) { drag = d }
        } else {
            drag = d
        }
    }

    private func startDragTimer() {
        dragTimer?.invalidate()
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.dragTick() }
        RunLoop.main.add(t, forMode: .common)
        dragTimer = t
    }

    private func stopDragTimer() {
        dragTimer?.invalidate()
        dragTimer = nil
    }

    private func dragTick() {
        guard let d = drag else { stopDragTimer(); return }
        let now = Date()

        if let c = d.mergeCandidate, let s = d.mergeSince, d.mergeTarget != c, now.timeIntervalSince(s) > 0.35 {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) { drag?.mergeTarget = c }
        }

        if d.fromFolder != nil, !d.pulledOut {
            if let s = d.outsideSince, now.timeIntervalSince(s) > 0.3 {
                drag?.pulledOut = true
                drag?.base = displayPages
                drag?.insertPage = -1
                withAnimation(.easeOut(duration: 0.2)) { folderHidden = true }
                updateDragTarget()
            }
            return
        }

        let m = metrics
        if !isPaged {
            var delta: CGFloat = 0
            if d.location.y < m.grid.minY + 40 { delta = -16 } else if d.location.y > m.grid.maxY - 40 { delta = 16 }
            if delta != 0 {
                let ns = min(max(0, scrollY + delta), maxScroll(count: (d.preview.first?.count ?? 0)))
                if ns != scrollY { scrollY = ns; updateDragTarget() }
            }
            return
        }

        let dir = d.location.x < 40 ? -1 : (d.location.x > m.size.width - 40 ? 1 : 0)
        if dir == 0 {
            if d.edgeDir != 0 { drag?.edgeDir = 0; drag?.edgeSince = nil }
            return
        }
        if d.edgeDir != dir {
            drag?.edgeDir = dir
            drag?.edgeSince = now
            return
        }
        guard let s = d.edgeSince, now.timeIntervalSince(s) > 0.55 else { return }
        drag?.edgeSince = now
        flipDuringDrag(dir)
    }

    private func flipDuringDrag(_ dir: Int) {
        guard let d = drag, isPaged else { return }
        let target = page + dir
        guard target >= 0 else { return }
        if target >= d.preview.count {
            guard let last = d.base.last, !last.isEmpty || d.base.count > target else { return }
            drag?.insertPage = target
            drag?.insertSlot = 0
            if let nd = drag { drag?.preview = computePreview(nd) }
        }
        goTo(target)
        updateDragTarget()
    }

    func dragEnded(_ location: CGPoint) {
        guard var d = drag else { return }
        stopDragTimer()
        d.location = location
        var openNew: String?

        if let fid = d.fromFolder, !d.pulledOut {
            store.data.folders[fid]?.apps = d.folderPreview
            store.save()
        } else if let t = d.mergeTarget {
            let name = LayoutStore.isFolder(t) ? "" : folderName(for: [t] + d.keys)
            if let fid = store.merge(d.keys, onto: t, name: name), !LayoutStore.isFolder(t) { openNew = fid }
        } else if isDockDrop(location) {
            addToDock(d.keys)
        } else {
            if let fid = d.fromFolder { store.data.folders[fid]?.apps.removeAll { d.keys.contains($0) } }
            if isPaged {
                var pv = d.preview
                LayoutStore.compact(&pv)
                store.data.pages = pv
            } else {
                store.data.pages = LayoutStore.chunk(d.preview.flatMap { $0 }, perPage: perPage)
            }
            store.cleanupFolders()
            store.save()
        }

        let wasPulled = d.pulledOut
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
            drag = nil
            if wasPulled {
                openFolder = nil
                folderHidden = false
            }
            rebuild()
            if page >= displayPages.count { page = displayPages.count - 1 }
        }
        if d.keys.count > 1 { selection = [] }
        if let f = openNew {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.openFolderAnimated(f, rename: true) }
        }
    }

    func cancelDrag() {
        stopDragTimer()
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
            drag = nil
            folderHidden = false
            rebuild()
        }
    }

    private func isDockDrop(_ p: CGPoint) -> Bool {
        guard !settings.p.hideDock else { return false }
        if insets.bottom > 12 && p.y > size.height - insets.bottom { return true }
        if insets.left > 12 && p.x < insets.left { return true }
        if insets.right > 12 && p.x > size.width - insets.right { return true }
        return false
    }

    func dockMenuApps(recent: Bool) -> [AppInfo] {
        let visible = Set(store.data.pages.flatMap { $0 }.flatMap { appsOf($0).map(\.id) })
        let apps = catalog.apps.values.filter { visible.contains($0.id) }
        if recent {
            return apps.filter { store.data.stats[$0.id]?.last != nil || $0.lastUsed != nil }
                .sorted { max(store.data.stats[$0.id]?.last ?? .distantPast, $0.lastUsed ?? .distantPast) >
                          max(store.data.stats[$1.id]?.last ?? .distantPast, $1.lastUsed ?? .distantPast) }
                .prefix(12).map { $0 }
        }
        return apps.sorted { displayName($0.id).localizedStandardCompare(displayName($1.id)) == .orderedAscending }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

final class WiggleClock: ObservableObject {
    static let shared = WiggleClock()
    @Published var t: Double = 0
    private var timer: Timer?

    func run(_ on: Bool) {
        timer?.invalidate()
        timer = nil
        guard on else { return }
        let tm = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.t = Date.timeIntervalSinceReferenceDate
        }
        RunLoop.main.add(tm, forMode: .common)
        timer = tm
    }
}
