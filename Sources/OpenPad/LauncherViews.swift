import SwiftUI
import AppKit

struct LauncherRootView: View {
    @ObservedObject var vm: LauncherVM
    @ObservedObject var settings: Settings
    @FocusState private var focus: FocusField?

    var body: some View {
        let m = vm.metrics
        let folderOpen = vm.openFolder != nil && !vm.folderHidden
        ZStack {
            BackgroundLayer(vm: vm, p: settings.p)
                .opacity(vm.appear)

            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture { vm.backgroundTapped() }
                .gesture(
                    DragGesture(minimumDistance: 6, coordinateSpace: .named("root"))
                        .onChanged { v in vm.backgroundDragChanged(start: v.startLocation, location: v.location, translation: v.translation) }
                        .onEnded { v in vm.backgroundDragEnded(predicted: v.predictedEndTranslation) }
                )
                .contextMenu { BackgroundMenu(vm: vm, settings: settings) }

            Group {
                if vm.isSearching {
                    SearchLayer(vm: vm, m: m, focus: $focus)
                } else {
                    GridLayer(vm: vm, m: m, focus: $focus)
                }
            }
            .blur(radius: folderOpen ? 16 : 0)
            .opacity(folderOpen ? 0.55 : 1)
            .scaleEffect(1 + 0.07 * (1 - vm.appear))
            .opacity(vm.appear)

            SearchBar(vm: vm, focus: $focus)
                .position(x: m.size.width / 2, y: m.searchY)
                .opacity(vm.appear * (folderOpen ? 0.4 : 1))

            if m.scroll == false && !vm.isSearching && vm.currentPages.count > 1 {
                PageDots(vm: vm, count: vm.currentPages.count)
                    .position(x: m.size.width / 2, y: m.dotsY)
                    .opacity(vm.appear * (folderOpen ? 0.3 : 1))
            }

            if let fid = vm.openFolder {
                FolderLayer(vm: vm, fid: fid, m: m, focus: $focus)
                    .transition(.asymmetric(insertion: .scale(scale: 0.6).combined(with: .opacity),
                                            removal: .scale(scale: 0.7).combined(with: .opacity)))
                    .zIndex(5)
            }

            if let r = vm.rubberBand {
                Rectangle()
                    .fill(Color.white.opacity(0.08))
                    .overlay(Rectangle().strokeBorder(Color.white.opacity(0.5), lineWidth: 1))
                    .frame(width: r.width, height: r.height)
                    .position(x: r.midX, y: r.midY)
                    .allowsHitTesting(false)
                    .zIndex(6)
            }

            if let t = vm.toast {
                Text(t)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(Color.black.opacity(0.55)))
                    .position(x: m.size.width / 2, y: m.dotsY - 40)
                    .transition(.opacity)
                    .allowsHitTesting(false)
                    .zIndex(7)
            }
        }
        .frame(width: m.size.width, height: m.size.height)
        .coordinateSpace(name: "root")
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
        .onChange(of: vm.focusSearchToken) { _, _ in focus = .search }
        .onChange(of: vm.renameFocusToken) { _, _ in focus = .rename }
        .onChange(of: vm.folderTitleFocusToken) { _, _ in focus = .folderTitle }
        .onChange(of: focus) { _, new in vm.focusedField = new }
    }
}

struct BackgroundLayer: View {
    @ObservedObject var vm: LauncherVM
    let p: Prefs

    var body: some View {
        ZStack {
            switch p.background {
            case .wallpaper:
                if let img = vm.wallpaper {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: vm.size.width, height: vm.size.height)
                        .clipped()
                } else {
                    LinearGradient(colors: [Color(red: 0.10, green: 0.12, blue: 0.22),
                                            Color(red: 0.05, green: 0.05, blue: 0.09)],
                                   startPoint: .top, endPoint: .bottom)
                }
            case .glass:
                VisualEffectBackground()
            case .dark:
                Color.black.opacity(0.82)
            }
            Color.black.opacity(p.dim)
        }
        .frame(width: vm.size.width, height: vm.size.height)
        .allowsHitTesting(false)
    }
}

struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .fullScreenUI
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct SearchBar: View {
    @ObservedObject var vm: LauncherVM
    var focus: FocusState<FocusField?>.Binding

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
            TextField(L("Поиск"), text: $vm.query)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .foregroundStyle(.white)
                .focused(focus, equals: .search)
            if !vm.query.isEmpty {
                Button {
                    vm.query = ""
                    vm.focusSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 260, height: 32)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.14)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8))
        .contentShape(Rectangle())
        .onTapGesture { vm.focusSearch() }
    }
}

struct SearchLayer: View {
    @ObservedObject var vm: LauncherVM
    let m: Metrics
    var focus: FocusState<FocusField?>.Binding

    var body: some View {
        ZStack {
            if vm.results.isEmpty {
                Text(L("Ничего не найдено"))
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .position(x: m.size.width / 2, y: m.grid.minY + 60)
            }
            ForEach(Array(vm.results.prefix(400).enumerated()), id: \.element) { i, k in
                ItemView(vm: vm, key: k, icon: m.icon, labelWidth: m.cellW - 12, fontSize: m.fontSize,
                         folderContext: nil, focus: focus)
                    .position(m.scrollCenter(slot: i, scrollY: vm.resultsScroll))
            }
        }
        .frame(width: m.size.width, height: m.size.height)
        .mask(
            Rectangle()
                .frame(width: m.size.width, height: m.grid.height + 24)
                .position(x: m.size.width / 2, y: m.grid.midY)
        )
    }
}

struct GridLayer: View {
    @ObservedObject var vm: LauncherVM
    let m: Metrics
    var focus: FocusState<FocusField?>.Binding

    var body: some View {
        let entries = vm.gridEntries(m)
        ZStack {
            ForEach(entries) { e in
                ItemView(vm: vm, key: e.id, icon: m.icon, labelWidth: m.cellW - 12, fontSize: m.fontSize,
                         folderContext: nil, focus: focus)
                    .position(e.pos)
                    .zIndex(e.z)
                    .transaction { t in if e.dragged { t.animation = nil } }
            }
        }
        .frame(width: m.size.width, height: m.size.height)
        .mask(
            Rectangle()
                .frame(width: m.size.width, height: m.scroll ? m.grid.height + 24 : m.size.height)
                .position(x: m.size.width / 2, y: m.scroll ? m.grid.midY : m.size.height / 2)
        )
    }
}

struct PageDots: View {
    @ObservedObject var vm: LauncherVM
    let count: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<count, id: \.self) { i in
                Circle()
                    .fill(Color.white.opacity(i == vm.page ? 0.95 : 0.35))
                    .frame(width: 8, height: 8)
                    .padding(5)
                    .contentShape(Rectangle())
                    .onTapGesture { vm.goTo(i) }
            }
        }
    }
}

struct ItemView: View {
    @ObservedObject var vm: LauncherVM
    let key: String
    let icon: CGFloat
    let labelWidth: CGFloat
    let fontSize: CGFloat
    let folderContext: String?
    var focus: FocusState<FocusField?>.Binding

    var body: some View {
        let isFolder = LayoutStore.isFolder(key)
        let selected = vm.selection.contains(key)
        let highlighted = vm.highlighted == key
        let mergeTarget = vm.drag?.mergeTarget == key
        let dragged = vm.drag?.keys.contains(key) ?? false
        let showLabel = vm.settings.p.showNames || vm.renamingKey == key

        VStack(spacing: 5) {
            WiggleWrapper(active: vm.editMode && !dragged, seed: key) {
                ZStack(alignment: .topLeading) {
                    iconView(isFolder: isFolder)
                        .frame(width: icon, height: icon)
                        .scaleEffect(mergeTarget ? 1.18 : (dragged ? 1.06 : 1))
                        .shadow(color: .black.opacity(dragged ? 0.45 : 0), radius: 12, y: 8)
                    if vm.editMode && !isFolder && vm.canUninstall(key) && !dragged {
                        Button { vm.requestUninstall(key) } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: max(8, icon * 0.1), weight: .heavy))
                                .foregroundStyle(Color.black.opacity(0.75))
                                .frame(width: max(18, icon * 0.24), height: max(18, icon * 0.24))
                                .background(Circle().fill(Color.white.opacity(0.95)))
                                .shadow(color: .black.opacity(0.3), radius: 2)
                        }
                        .buttonStyle(.plain)
                        .offset(x: -icon * 0.04, y: -icon * 0.04)
                    }
                }
            }
            if showLabel {
                if vm.renamingKey == key {
                    TextField("", text: $vm.renameText)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.center)
                        .font(.system(size: fontSize, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: max(80, labelWidth))
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.45)))
                        .focused(focus, equals: .rename)
                        .onSubmit { vm.commitRename() }
                } else {
                    Text(vm.displayName(key))
                        .font(.system(size: fontSize, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: max(20, labelWidth))
                        .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
                        .opacity(dragged ? 0 : 1)
                }
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(selected ? 0.24 : (highlighted ? 0.16 : 0)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(selected ? 0.5 : 0), lineWidth: 1)
        )
        .contentShape(IconHitShape(icon: icon, topInset: 6,
                                   badge: vm.editMode && !isFolder ? max(18, icon * 0.24) : 0))
        .onTapGesture { vm.tap(key, folder: folderContext) }
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.6).onEnded { _ in vm.longPressed(key) })
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .named("root"))
                .onChanged { v in vm.dragChanged(key, location: v.location, inFolder: folderContext) }
                .onEnded { v in vm.dragEnded(v.location) }
        )
        .contextMenu { ItemContextMenu(vm: vm, key: key, folderContext: folderContext) }
    }

    @ViewBuilder
    private func iconView(isFolder: Bool) -> some View {
        if isFolder {
            FolderIconView(apps: vm.folderApps(key), size: icon)
        } else if let a = vm.app(key) {
            Image(nsImage: IconCache.shared.icon(for: a))
                .resizable()
                .interpolation(.high)
                .antialiased(true)
        } else {
            RoundedRectangle(cornerRadius: icon * 0.22).fill(Color.white.opacity(0.2))
        }
    }
}

struct IconHitShape: Shape {
    let icon: CGFloat
    let topInset: CGFloat
    let badge: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = CGRect(x: rect.midX - icon / 2, y: rect.minY + topInset, width: icon, height: icon)
        var p = Path(roundedRect: r, cornerRadius: icon * 0.22, style: .continuous)
        if badge > 0 {
            p.addEllipse(in: CGRect(x: r.minX - icon * 0.04 - 2, y: r.minY - icon * 0.04 - 2,
                                    width: badge + 4, height: badge + 4))
        }
        return p
    }
}

struct WiggleWrapper<Content: View>: View {
    @ObservedObject private var clock = WiggleClock.shared
    let active: Bool
    let seed: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        let phase = Double(abs(seed.hashValue % 1000)) / 1000 * .pi * 2
        content()
            .rotationEffect(.degrees(active ? sin(clock.t * 17 + phase) * 1.8 : 0))
    }
}

struct FolderIconView: View {
    let apps: [AppInfo]
    let size: CGFloat

    var body: some View {
        let inner = size * 0.78
        let cell = inner / 3
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(Color.white.opacity(0.2))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.3), lineWidth: 1)
                )
                .frame(width: size * 0.9, height: size * 0.9)
            VStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { r in
                    HStack(spacing: 0) {
                        ForEach(0..<3, id: \.self) { c in
                            let i = r * 3 + c
                            if i < apps.count {
                                Image(nsImage: IconCache.shared.icon(for: apps[i]))
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: cell * 0.9, height: cell * 0.9)
                                    .frame(width: cell, height: cell)
                            } else {
                                Color.clear.frame(width: cell, height: cell)
                            }
                        }
                    }
                }
            }
        }
        .frame(width: size, height: size)
    }
}

struct FolderLayer: View {
    @ObservedObject var vm: LauncherVM
    let fid: String
    let m: Metrics
    var focus: FocusState<FocusField?>.Binding

    var body: some View {
        let committed = vm.store.data.folders[fid]?.apps ?? []
        let fm = FolderMetrics(count: max(1, committed.count), m: m)
        let d = vm.drag
        let inFolderDrag = d?.fromFolder == fid && d?.pulledOut == false
        let apps = inFolderDrag ? (d?.folderPreview ?? committed) : committed
        let hidden = vm.folderHidden

        ZStack {
            Color.black.opacity(hidden ? 0 : 0.18)
                .contentShape(Rectangle())
                .onTapGesture { vm.closeFolder() }
                .allowsHitTesting(!hidden)

            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 32, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                )
                .frame(width: fm.panel.width, height: fm.panel.height)
                .contentShape(Rectangle())
                .onTapGesture { vm.closeFolder() }
                .position(x: fm.panel.midX, y: fm.panel.midY)
                .opacity(hidden ? 0 : 1)
                .allowsHitTesting(!hidden)

            TextField(L("Название папки"), text: vm.folderNameBinding(fid))
                .textFieldStyle(.plain)
                .font(.system(size: 22, weight: .semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .frame(width: max(120, fm.panel.width - 80))
                .focused(focus, equals: .folderTitle)
                .position(x: fm.panel.midX, y: fm.panel.minY + 36)
                .opacity(hidden ? 0 : 1)
                .allowsHitTesting(!hidden)

            ForEach(Array(apps.enumerated()), id: \.element) { i, k in
                let isDragged = d?.keys.contains(k) == true && d?.fromFolder == fid
                let pos: CGPoint = {
                    if isDragged, let d {
                        return CGPoint(x: d.location.x - d.grabOffset.width, y: d.location.y - d.grabOffset.height)
                    }
                    return fm.center(i)
                }()
                ItemView(vm: vm, key: k, icon: fm.icon, labelWidth: fm.cellW - 12, fontSize: m.fontSize,
                         folderContext: fid, focus: focus)
                    .position(pos)
                    .zIndex(isDragged ? 10 : 0)
                    .opacity(hidden && !isDragged ? 0 : 1)
                    .transaction { t in if isDragged { t.animation = nil } }
            }
        }
        .frame(width: m.size.width, height: m.size.height)
    }
}

struct ItemContextMenu: View {
    @ObservedObject var vm: LauncherVM
    let key: String
    let folderContext: String?

    var body: some View {
        let isFolder = LayoutStore.isFolder(key)
        let multi = vm.selection.count > 1 && vm.selection.contains(key)
        if multi {
            Button(L("Открыть выбранные (%@)", "\(vm.selection.count)")) { vm.openSelected() }
            Button(L("Создать папку из выбранных")) { vm.folderFromSelection() }
            Button(L("Добавить выбранные в Dock")) { vm.addToDock(Array(vm.selection)) }
            if !vm.allFolders.isEmpty {
                Menu(L("Переместить в папку")) {
                    ForEach(vm.allFolders, id: \.0) { f in
                        Button(f.1) { vm.moveToFolder(Array(vm.selection), f.0) }
                    }
                }
            }
            Button(L("Скрыть выбранные")) { vm.hide(Array(vm.selection)) }
            Divider()
            Button(L("Снять выделение")) { vm.selection = [] }
        } else if isFolder {
            Button(L("Открыть")) { vm.open(key) }
            Button(L("Переименовать")) { vm.openFolderAnimated(key, rename: true) }
            Button(L("Добавить все в Dock")) { vm.addToDock([key]) }
            if vm.canMoveToPage { pageMenu }
            Divider()
            Button(L("Расформировать папку")) { vm.dissolve(key) }
            Button(L("Скрыть папку")) { vm.hide([key]) }
        } else {
            Button(L("Открыть")) { vm.open(key) }
            Button(L("Показать в Finder")) { vm.showInFinder(key) }
            Button(L("Свойства")) { vm.getInfo(key) }
            Button(L("Добавить в Dock")) { vm.addToDock([key]) }
            Divider()
            Button(L("Переименовать…")) { vm.startRename(key) }
            if vm.store.data.aliases[key] != nil {
                Button(L("Вернуть исходное имя")) { vm.resetAlias(key) }
            }
            let folders = vm.allFolders.filter { $0.0 != folderContext }
            if !folders.isEmpty {
                Menu(L("Переместить в папку")) {
                    ForEach(folders, id: \.0) { f in
                        Button(f.1) { vm.moveToFolder([key], f.0) }
                    }
                }
            }
            if let f = folderContext {
                Button(L("Вынуть из папки")) { vm.removeFromFolder(key, f) }
            } else if vm.canMoveToPage {
                pageMenu
            }
            Button(L("Скрыть")) { vm.hide([key]) }
            Divider()
            Button(L("Удалить приложение…")) { vm.requestUninstall(key) }
                .disabled(!vm.canUninstall(key))
        }
    }

    private var pageMenu: some View {
        Menu(L("Переместить на страницу")) {
            ForEach(0..<vm.displayPages.count, id: \.self) { i in
                Button(L("Страница %@", "\(i + 1)")) { vm.moveToPage([key], i) }
            }
            Button(L("Новая страница")) { vm.moveToPage([key], vm.displayPages.count) }
        }
    }
}

struct BackgroundMenu: View {
    @ObservedObject var vm: LauncherVM
    @ObservedObject var settings: Settings

    var body: some View {
        Button(L("Настройки…")) { vm.openSettings() }
        Divider()
        Picker(L("Сортировка"), selection: $settings.p.sortMode) {
            ForEach(SortMode.allCases) { Text($0.title).tag($0) }
        }
        Picker(L("Вид"), selection: $settings.p.layoutMode) {
            ForEach(LayoutMode.allCases) { Text($0.title).tag($0) }
        }
        Menu(L("Упорядочить сейчас")) {
            Button(L("По имени")) { vm.reorganize(.name) }
            Button(L("По дате установки")) { vm.reorganize(.dateAdded) }
            Button(L("По последнему запуску")) { vm.reorganize(.lastOpened) }
            Button(L("По частоте использования")) { vm.reorganize(.frequency) }
            Button(L("По цвету иконки")) { vm.reorganize(.color) }
            Divider()
            Button(L("Расформировать все папки")) { vm.reorganize(.ungroup) }
            Button(L("Папки в начало")) { vm.reorganize(.foldersFirst) }
            Button(L("Папки в конец")) { vm.reorganize(.foldersLast) }
        }
        Divider()
        Button(vm.editMode ? L("Закончить редактирование") : L("Режим редактирования")) { vm.editMode.toggle() }
        Button(L("Обновить список приложений")) { vm.catalog.scan() }
        Button(L("Перезапустить OpenPad")) { vm.restart() }
        Button(L("Выйти из OpenPad")) { NSApp.terminate(nil) }
    }
}
