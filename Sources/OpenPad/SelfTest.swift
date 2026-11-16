import Foundation

enum SelfTest {
    static var failures = 0

    static func check(_ cond: Bool, _ msg: String) {
        print((cond ? "  ✓ " : "  ✗ ") + msg)
        if !cond { failures += 1 }
    }

    static func run() {
        print("== Сканирование")
        let t0 = Date()
        let (apps, dirs) = AppCatalog.performScan(roots: AppCatalog.defaultRoots)
        print("  найдено приложений: \(apps.count) за \(Int(Date().timeIntervalSince(t0) * 1000)) мс, папок под наблюдением: \(dirs.count)")
        check(apps.count > 20, "найдено больше 20 приложений")
        check(apps.values.contains { $0.bundleID == "com.apple.Safari" }, "Safari найден (симлинк в Cryptexes)")
        check(apps.values.contains { $0.bundleID == "com.apple.systempreferences" }, "Системные настройки найдены")
        check(!apps.keys.contains { $0.hasSuffix(".app/Contents") }, "нет вложенных .app")
        if let ss = apps.values.first(where: { $0.bundleID == "com.apple.systempreferences" }) {
            print("  имя: «\(ss.name)», файл: «\(ss.fileName)»")
        }

        print("== Синхронизация раскладки")
        let store = LayoutStore()
        store.sync(apps: apps, perPage: 35)
        let placed = store.placedApps()
        check(placed.count == apps.count, "все приложения размещены (\(placed.count))")
        check(store.data.pages.allSatisfy { $0.count <= 35 }, "на странице не больше 35")
        check(store.data.pages.first?.first.flatMap { apps[$0]?.isSystem } == true, "системные приложения первыми")

        print("== Папки")
        let p0 = store.data.pages[0]
        let a = p0[0], b = p0[1], c = p0[2]
        let fid = store.merge([b], onto: a, name: "Тест")
        check(fid != nil && store.data.folders[fid!]?.apps == [a, b], "перетаскивание на иконку создаёт папку")
        check(store.data.pages[0][0] == fid, "папка встала на место цели")
        store.merge([c], onto: fid!, name: "")
        check(store.data.folders[fid!]?.apps.count == 3, "добавление в папку")
        store.removeFromLayout([b, c])
        store.cleanupFolders()
        check(store.data.folders[fid!] == nil && store.data.pages[0][0] == a, "папка с одним приложением расформировывается")
        store.sync(apps: apps, perPage: 35)
        check(store.placedApps().count == apps.count, "после sync всё снова на месте")

        print("== Скрытие")
        store.hide([a])
        check(!store.placedApps().contains(a) && store.data.hidden.contains(a), "скрытое убрано из сетки")
        store.unhide(a)
        store.sync(apps: apps, perPage: 35)
        check(store.placedApps().contains(a), "показанное снова вернулось")

        print("== Перелив страниц")
        var pages: [[String]] = [Array(repeating: "x", count: 35).enumerated().map { "\($0.offset)" }, ["y"]]
        pages[0].insert("new", at: 3)
        LayoutStore.cascade(&pages, perPage: 35)
        check(pages[0].count == 35 && pages[1].first == "34" && pages[1].count == 2, "переполнение переносится на следующую страницу")

        print("== Импорт Launchpad")
        if let db = LayoutStore.launchpadDBPath() {
            do {
                let imp = try LayoutStore.readLaunchpad(dbPath: db, apps: apps)
                let n = imp.pages.joined().count
                print("  страниц: \(imp.pages.count), элементов: \(n), папок: \(imp.folders.count)")
                for (_, f) in imp.folders { print("  папка «\(f.name)»: \(f.apps.count) прил.") }
                check(n > 0, "раскладка прочитана")
                let s2 = LayoutStore()
                s2.applyImport(imp, apps: apps, perPage: 35)
                check(s2.placedApps().count == apps.count, "после импорта все приложения на месте")
            } catch {
                check(false, "импорт: \(error.localizedDescription)")
            }
        } else {
            print("  база Launchpad не найдена — пропуск")
        }

        print("== Поиск")
        let entries = apps.values.map { a in SearchEngine.entry(key: a.id, names: [a.name, a.fileName] + a.altNames) }
        func top(_ q: String) -> String? {
            let qs = Array(Set([SearchEngine.norm(q), SearchEngine.latin(q)]))
            return entries.compactMap { e in SearchEngine.score(e, queries: qs).map { (e, $0) } }
                .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.nameLength < $1.0.nameLength }
                .first.flatMap { apps[$0.0.key]?.name }
        }
        for q in ["saf", "as", "sys", "систем", "tele", "телеграм", "qtp"] {
            print("  «\(q)» → \(top(q) ?? "—")")
        }
        check(top("saf") == "Safari", "«saf» находит Safari")
        check(top("as").map { $0.contains("App Store") } == true, "«as» → App Store (первые буквы)")

        print("== Утилиты")
        if let tg = apps.values.first(where: { $0.bundleID?.lowercased().contains("telegram") == true }) {
            let l = Uninstaller.leftovers(for: tg)
            print("  хвосты Telegram (только поиск, без удаления): \(l.count)")
            l.prefix(6).forEach { print("    \($0.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))") }
        }
        check(!Uninstaller.canUninstall(apps.values.first { $0.isSystem }!), "системные удалить нельзя")
        print("  в Dock сейчас: \(DockUtil.persistentPaths().count) приложений")
        print("  мультитач доступен: \(TrackpadGesture.shared.isAvailable)")

        print(failures == 0 ? "\nВСЁ OK" : "\nОШИБОК: \(failures)")
    }
}
