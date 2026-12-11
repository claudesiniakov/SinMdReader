import SwiftUI
import AppKit
import WebKit

/// SINMD_SELFCHECK=1 drives the real app through the bridge and prints what it
/// saw, so a build can be checked without clicking.
extension AppState {
    func runSelfCheckIfAsked() {
        guard ProcessInfo.processInfo.environment["SINMD_SELFCHECK"] == "1" else { return }
        Task { await selfCheck() }
    }

    /// SINMD_CHECK_PACE stretches every wait: a CI runner is slower than a desk.
    private func pause(_ seconds: Double) async {
        let pace = Double(ProcessInfo.processInfo.environment["SINMD_CHECK_PACE"] ?? "") ?? 1
        try? await Task.sleep(nanoseconds: UInt64(seconds * max(1, pace) * 1_000_000_000))
    }

    /// The window drawn into a file: screen recording is not needed. The out-of-process
    /// web view is snapshotted separately and pasted in — cacheDisplay may leave it blank.
    private func shoot(name: String) async {
        guard let dir = ProcessInfo.processInfo.environment["SINMD_SHOTS"] else { return }
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let view = window.contentView else { return }
        let page: NSImage? = await withCheckedContinuation { continuation in
            let config = WKSnapshotConfiguration()
            config.afterScreenUpdates = true
            editor.webView.takeSnapshot(with: config) { image, _ in continuation.resume(returning: image) }
        }
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(rep)
        if let page {
            // Рамка веб-вида в координатах contentView: через окно, чтобы не зависеть от
            // того, как SwiftUI-цепочка считает офсеты у полноразмерного contentView.
            let inWindow = editor.webView.convert(editor.webView.bounds, to: nil)
            let contentInWindow = view.convert(view.bounds, to: nil)
            let frame = inWindow.offsetBy(dx: -contentInWindow.minX, dy: -contentInWindow.minY)
            image.lockFocus()
            page.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1)
            image.unlockFocus()
        }
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        try? png.write(to: url)
        NSLog("shot: %@ %.0fx%.0f", url.path, rep.size.width, rep.size.height)
    }

    private func mainWindow() -> NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.canBecomeMain && $0.title != "" && !$0.title.contains("Настройки") }
            ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
    }

    private func shootWindow(_ window: NSWindow, name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SINMD_SHOTS"],
              let view = window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        try? png.write(to: url)
        NSLog("shot: %@ %.0fx%.0f", url.path, view.bounds.width, view.bounds.height)
    }

    private func selfCheck() async {
        var failures: [String] = []
        func expect(_ condition: Bool, _ what: String) {
            NSLog("check: %@ — %@", condition ? "ок" : "ПРОВАЛ", what)
            if !condition { failures.append(what) }
        }

        await pause(2.5)

        // Тема: по умолчанию как в системе — и окно, и страница; ручной выбор меняет оба.
        let startTheme = theme
        func pageTheme() async -> String {
            await withCheckedContinuation { continuation in
                editor.webView.evaluateJavaScript("document.documentElement.dataset.theme || ''") { value, _ in
                    continuation.resume(returning: value as? String ?? "")
                }
            }
        }
        func windowDark() -> Bool {
            let window = NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
            return window?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
        let systemDark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        let systemName = systemDark ? "dark" : "light"
        theme = .system
        await pause(0.6)
        var page = await pageTheme()
        expect(dark == systemDark && windowDark() == systemDark && page == systemName,
               "тема как в системе (\(systemName)): окно \(windowDark() ? "dark" : "light"), страница \(page)")
        theme = systemDark ? .light : .dark
        await pause(0.6)
        page = await pageTheme()
        expect(dark != systemDark && windowDark() == dark && page == (dark ? "dark" : "light"),
               "ручная тема меняет окно и страницу: окно \(windowDark() ? "dark" : "light"), страница \(page)")
        theme = .system
        await pause(0.6)
        page = await pageTheme()
        expect(dark == systemDark && windowDark() == systemDark && page == systemName,
               "возврат к теме системы: страница \(page)")

        expect(toc.count == 6, "демо-документ: 6 заголовков (получено \(toc.count))")
        expect(!isDirty, "демо-документ не помечен изменённым")

        // A folder with one file, opened as a project.
        let dir = URL(fileURLWithPath: "/tmp/sinmd-check", isDirectory: true)
        let file = dir.appendingPathComponent("Проверка.md")
        let original = "# Проверка\n\nПервый абзац.\n\n## Второй раздел\n\n```mermaid\nflowchart LR\n  A[Старт] --> B[Финиш]\n```\n"
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? original.write(to: file, atomically: true, encoding: .utf8)
        addFolders([dir], openFirst: false)
        open(file)
        await pause(1.2)
        expect(currentFile == file, "файл открыт")
        expect(tabs.count == 2, "файл открылся во второй вкладке рядом с демо (вкладок \(tabs.count))")
        expect(markdown == original, "текст файла прочитан без изменений")
        expect(!isDirty, "сразу после открытия файл не изменён")
        expect(toc.map(\.text) == ["Проверка", "Второй раздел"], "содержание файла: \(toc.map(\.text))")

        // Reading mode: the diagram is drawn by the app.
        setMode(.read)
        await pause(1.5)
        expect(toc.count == 2, "в режиме чтения содержание сохранилось")
        expect(!isDirty, "чтение не меняет документ")

        // Visual editing, then saving to disk.
        setMode(.wysiwyg)
        await pause(0.8)
        editor.webView.evaluateJavaScript("sinmd.insert('\\n\\nДобавленный абзац.')", completionHandler: nil)
        await pause(1.0)
        expect(isDirty, "после правки документ помечен изменённым")
        expect(markdown.contains("Добавленный абзац"), "правка попала в markdown")
        save()
        await pause(0.5)
        let onDisk = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        expect(onDisk.contains("Добавленный абзац"), "сохранённый файл содержит правку")
        expect(!isDirty, "после сохранения пометка снята")
        expect(onDisk.contains("```mermaid"), "блок диаграммы уцелел при сохранении")

        // Markdown mode and a toolbar command there.
        setMode(.source)
        await pause(0.8)
        expect(toc.count == 2, "в режиме Markdown содержание построено")
        run("h2")
        await pause(0.8)
        expect(markdown != onDisk, "кнопка «H2» изменила исходный текст")
        expect(isDirty, "команда в режиме Markdown помечает изменения")

        for syntax in DiagramSyntax.allCases {
            let result = Diagrams.shared.svg(for: syntax.starterCode, syntax: syntax.rawValue)
            expect((try? result.get())?.contains("<svg") == true, "диаграммы: шаблон \(syntax.title) рисуется")
        }
        if let activeTabID {
            let draft = DiagramDraft(syntax: .dot, documentID: activeTabID)
            insertDiagram(draft.syntax.starterCode, draft: draft)
            await pause(0.6)
            expect(markdown.contains("```dot\n" + draft.syntax.starterCode + "\n```"),
                   "диаграммы: вставка в исходник добавляет код и тег формата")
        }

        // Jumping to a heading must not break anything.
        if let second = toc.last { goto(second) }
        await pause(0.5)
        setMode(.read)
        await pause(1.2)
        expect(toc.count >= 2, "возврат в чтение после правки")

        UpdateChecks.run(expect)

        await shoot(name: "read")
        setMode(.wysiwyg)
        await pause(1.0)
        await shoot(name: "wysiwyg")
        setMode(.source)
        await pause(1.0)
        await shoot(name: "source")
        toggleTheme()
        setMode(.read)
        await pause(1.6)
        await shoot(name: "dark")

        // Правая панель в трёх состояниях: место под редактор растёт от «открыта» к «скрыта».
        let startPanel = panel
        let startOrder = inspectorOrder
        if let position = startOrder.firstIndex(of: .diagrams) {
            for _ in 0..<position { moveInspectorSection(.diagrams, by: -1) }
            moveInspectorSection(.diagrams, by: -1)
            expect(inspectorOrder.first == .diagrams && InspectorSection.savedOrder(in: .standard) == inspectorOrder,
                   "правая панель: диаграммы перемещаются наверх, порядок сохраняется")
            for _ in 0..<position { moveInspectorSection(.diagrams, by: 1) }
            expect(inspectorOrder == startOrder, "правая панель: диаграммы возвращаются на прежнее место")
        } else {
            expect(false, "правая панель: диаграммы есть в настройке порядка")
        }
        expect(PanelState.open.next.next.next == .open, "правая панель: по кругу открыта → компактная → скрыта")
        var widths: [PanelState: CGFloat] = [:]
        for state in [PanelState.open, .compact, .closed] {
            panel = state
            await pause(1.0)
            widths[state] = editor.webView.frame.width
        }
        let (wide, narrow, none) = (widths[.open] ?? 0, widths[.compact] ?? 0, widths[.closed] ?? 0)
        expect(wide < narrow && narrow < none,
               "правая панель: ширина редактора \(Int(wide)) / \(Int(narrow)) / \(Int(none))")
        expect(abs((none - narrow) - CompactInspector.width) <= 12,
               "компактная панель ≈\(Int(CompactInspector.width)) pt (получено \(Int(none - narrow)))")
        panel = .compact
        setMode(.wysiwyg)
        await pause(1.0)
        await shoot(name: "compact")
        showTocPopover = true
        await pause(1.0)
        let popover = NSApp.windows.contains { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
        expect(popover, "компактная панель: содержание во всплывающем окне")
        showTocPopover = false
        await pause(0.6)
        // Кнопка «Настройки» внизу панели — в открытом и компактном виде — открывает окно настроек.
        message = nil
        for state in [PanelState.open, .compact] {
            panel = state
            await pause(0.8)
            // То же действие, что у кнопки: щелчок без VoiceOver по SwiftUI-кнопке не нажать.
            showSettings()
            await pause(1.0)
            let settings = NSApp.windows.first { $0.isVisible && $0 !== mainWindow() && $0.title.contains("Настройки") }
            NSLog("check-debug: окна %@", NSApp.windows.filter(\.isVisible).map { "«\($0.title)»" }.joined(separator: ", "))
            expect(openSettingsAction != nil && settings != nil, "«Настройки» (\(state.title.lowercased()) панель) открывают окно настроек")
            if state == .open, let settings { shootWindow(settings, name: "settings") }
            settings?.performClose(nil)
            await pause(0.6)
        }
        panel = .open
        await pause(0.8)
        await shoot(name: "panel-settings")
        panel = startPanel

        // Вкладки: второй документ открывается рядом, правки остаются в своей вкладке.
        let tabFile2 = dir.appendingPathComponent("Вторая вкладка.md")
        try? "# Вкладка два\n\nТекст второй.\n".write(to: tabFile2, atomically: true, encoding: .utf8)
        let editedMarkdown = markdown
        let tabsBefore = tabs.count
        open(tabFile2)
        await pause(1.2)
        expect(tabs.count == tabsBefore + 1 && currentFile == tabFile2,
               "вторая вкладка открылась (вкладок \(tabs.count))")
        expect(toc.map(\.text) == ["Вкладка два"], "содержание второй вкладки: \(toc.map(\.text))")
        open(tabFile2)
        await pause(0.4)
        expect(tabs.count == tabsBefore + 1, "повторное открытие не создаёт вкладку")
        open(file)
        await pause(1.0)
        expect(tabs.count == tabsBefore + 1 && currentFile == file, "переход к уже открытому файлу — без новой вкладки")
        expect(markdown == editedMarkdown, "правки первой вкладки сохранились при переключении")
        selectTab(offset: 1)
        await pause(1.0)
        expect(currentFile == tabFile2 && markdown.contains("Вкладка два"), "следующая вкладка по команде")
        await shoot(name: "tabs")
        closeActiveTab()
        await pause(0.8)
        expect(tabs.count == tabsBefore && currentFile == file, "вкладка закрылась, активна соседняя")
        // Закрытие всех вкладок возвращает демо-документ.
        if isDirty { savedMarkdown = markdown }
        closeActiveTab()
        await pause(0.8)
        expect(tabs.count == 1 && currentFile == nil, "после закрытия файла осталась демо-вкладка")
        closeActiveTab()
        await pause(0.8)
        expect(tabs.count == 1 && currentFile == nil && markdown.contains("SinMdReader"),
               "закрытие последней вкладки открывает демо заново")

        setMode(.read)
        newTab()
        await pause(0.6)
        let draftID = activeTabID
        expect(tabs.count == 2 && currentFile == nil && markdown.isEmpty && mode == .wysiwyg && canSave,
               "плюс: открывается пустой документ, который можно редактировать и сохранить")
        editor.webView.evaluateJavaScript("sinmd.insert('Черновик')", completionHandler: nil)
        await pause(0.6)
        newTab()
        await pause(0.6)
        expect(tabs.count == 3 && activeTabID != draftID && markdown.isEmpty,
               "плюс: следующий документ открывается в отдельной вкладке")
        closeActiveTab()
        await pause(0.6)
        expect(activeTabID == draftID && markdown.contains("Черновик") && isDirty,
               "плюс: правки несохранённого документа остаются в его вкладке")
        savedMarkdown = markdown
        closeActiveTab()

        // В меню ⌘W — «Закрыть вкладку», а не закрытие окна; ⌃Tab листает вкладки.
        let menuKeys: [(String, String, NSEvent.ModifierFlags)] = (NSApp.mainMenu?.items ?? []).flatMap { top in
            (top.submenu?.items ?? []).compactMap { item in
                item.keyEquivalent.isEmpty ? nil : (item.title, item.keyEquivalent, item.keyEquivalentModifierMask)
            }
        }
        let wItems = menuKeys.filter { $0.1 == "w" && $0.2 == .command }
        NSLog("check-debug: ⌘W: %@", wItems.map(\.0).joined(separator: ", "))
        expect(wItems.map(\.0) == ["Закрыть вкладку"], "⌘W — «Закрыть вкладку» (найдено: \(wItems.map(\.0)))")
        expect(menuKeys.contains { $0.0 == "Следующая вкладка" && $0.1 == "\t" && $0.2 == .control },
               "⌃Tab — «Следующая вкладка»")
        expect(menuKeys.contains { $0.0 == "Предыдущая вкладка" && $0.1 == "\t" && $0.2 == [.control, .shift] },
               "⌃⇧Tab — «Предыдущая вкладка»")

        checkSidebarFolders(expect)

        // Файл из Finder при закрытом окне: окно открывается снова, и в нём этот файл.
        let finderFile = URL(fileURLWithPath: "/tmp/sinmd-check-finder.md")
        try? "# Из Finder\n\nТекст.\n".write(to: finderFile, atomically: true, encoding: .utf8)
        if isDirty { savedMarkdown = markdown }
        // Окно с открытым сообщением («Сохранено») не закрывается.
        message = nil
        await pause(0.8)
        NSApp.windows.first { $0.isVisible && $0.canBecomeMain }?.performClose(nil)
        await pause(0.8)
        let closed = !NSApp.windows.contains { $0.isVisible && $0.canBecomeMain }
        AppDelegate().application(NSApp, open: [finderFile])
        await pause(2.0)
        let windows = NSApp.windows.filter { $0.isVisible && $0.canBecomeMain }.count
        expect(closed && windows == 1, "файл из Finder при закрытом окне открывает одно окно (окон \(windows))")
        expect(currentFile == finderFile && toc.map(\.text) == ["Из Finder"], "файл из Finder показан: \(toc.map(\.text))")
        try? FileManager.default.removeItem(at: finderFile)

        theme = startTheme

        NSLog("check: итог — %@", failures.isEmpty ? "все проверки пройдены" : "провалов: \(failures.count): \(failures.joined(separator: "; "))")
        try? FileManager.default.removeItem(at: dir)
        exit(failures.isEmpty ? 0 : 1)
    }

    private func checkSidebarFolders(_ expect: (Bool, String) -> Void) {
        let manager = FileManager.default
        let base = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = base.appendingPathComponent("Проект", isDirectory: true)
        let neighbor = base.appendingPathComponent("Проект 2", isDirectory: true)
        let subfolder = folder.appendingPathComponent("Заметки", isDirectory: true)
        let file = subfolder.appendingPathComponent("Файл.md")
        defer { try? manager.removeItem(at: base) }
        do {
            try manager.createDirectory(at: subfolder, withIntermediateDirectories: true)
            try manager.createDirectory(at: neighbor, withIntermediateDirectories: false)
            try "# Исходный текст".write(to: file, atomically: true, encoding: .utf8)
            let count = projects.count
            addFolders([folder, neighbor, folder], openFirst: false)
            expect(projects.count == count + 2, "панель: несколько папок сразу, без дублей")
            setFolderExpanded(folder, false)
            setFolderExpanded(subfolder, true)
            open(file)
            markdown = "# Несохранённая правка"

            archiveFolder(folder)
            expect(archivedFolders.contains(folder) && !projects.contains { $0.id == folder } && isDirty,
                   "панель: архив скрывает папку и сохраняет открытую вкладку с правками")
            addFolders([folder], openFirst: false)
            expect(!archivedFolders.contains(folder) && !isFolderExpanded(folder, byDefault: true),
                   "панель: возврат из архива сохраняет свёрнутое состояние")

            do {
                try renameFolder(folder, to: neighbor.lastPathComponent)
                expect(false, "панель: занятое имя папки отклонено")
            } catch {
                expect(currentFile == file && isDirty && manager.fileExists(atPath: neighbor.path),
                       "панель: ошибка переименования сохраняет папки и вкладку")
            }

            let renamed = base.appendingPathComponent("Переименован", isDirectory: true)
            let renamedSubfolder = renamed.appendingPathComponent(subfolder.lastPathComponent, isDirectory: true)
            let renamedFile = renamedSubfolder.appendingPathComponent(file.lastPathComponent)
            try renameFolder(folder, to: renamed.lastPathComponent)
            expect(currentFile == renamedFile && isDirty && projects.contains { $0.id == neighbor },
                   "панель: переименование обновляет путь открытого файла и сохраняет соседний проект")
            expect(!isFolderExpanded(renamed, byDefault: true) && isFolderExpanded(renamedSubfolder, byDefault: false),
                   "панель: переименование сохраняет состояние папки и подпапок")
            save()
            expect((try? String(contentsOf: renamedFile, encoding: .utf8)) == markdown && !isDirty,
                   "панель: правка сохраняется по новому пути")

            removeFolderFromSidebar(renamed)
            expect(!projects.contains { $0.id == renamed } && manager.fileExists(atPath: renamedFile.path),
                   "панель: удаление из списка сохраняет файлы на диске")
            removeFolderFromSidebar(neighbor)
            if isDirty { savedMarkdown = markdown }
            closeActiveTab()
        } catch {
            expect(false, "панель: \(error.localizedDescription)")
        }
    }
}
