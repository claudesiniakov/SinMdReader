import SwiftUI
import AppKit
import WebKit
import PDFKit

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

        let sampleName = "Example {1}.md"
        expect(L10n.text("Настройки", language: .english) == "Settings" &&
               L10n.text("Переместить «\(sampleName)» в Корзину?", language: .english) == "Move “Example {1}.md” to the Trash?" &&
               L10n.text("Переместить «\(sampleName)» в Корзину?", language: .russian) == "Переместить «Example {1}.md» в Корзину?",
               "локализация: английский каталог загружен, подстановка сохраняет исходные имена файлов")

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

        editor.webView.evaluateJavaScript("document.querySelector('#preview h1').dataset.themeProbe = 'kept'",
                                         completionHandler: nil)
        toggleTheme()
        expect(theme == (systemDark ? .light : .dark) && dark != systemDark,
               "кнопка темы: переключает системное оформление сразу")
        toggleTheme()
        expect(theme == (systemDark ? .dark : .light) && dark == systemDark,
               "кнопка темы: повторное нажатие сразу возвращает противоположную тему")
        await pause(0.6)
        page = await pageTheme()
        let keptPreview: Bool = await withCheckedContinuation { continuation in
            editor.webView.evaluateJavaScript("document.querySelector('#preview h1')?.dataset.themeProbe === 'kept'") { value, _ in
                continuation.resume(returning: value as? Bool ?? false)
            }
        }
        expect(dark == systemDark && windowDark() == dark && page == systemName && keptPreview,
               "кнопка темы: окно и документ совпадают, просмотр сохраняет элементы")

        let startLightStyle = lightStyle
        let startDarkStyle = darkStyle
        for (style, background) in [(AppearanceStyle.white, "rgb(255, 255, 255)"), (.paper, "rgb(250, 244, 231)"),
                                    (.githubLight, "rgb(255, 255, 255)"), (.graphite, "rgb(30, 32, 38)"),
                                    (.night, "rgb(16, 26, 43)"), (.fallout, "rgb(9, 19, 11)"),
                                    (.dracula, "rgb(40, 42, 54)"), (.blulocoDark, "rgb(40, 44, 52)")] {
            theme = style.isDark ? .dark : .light
            if style.isDark { darkStyle = style } else { lightStyle = style }
            await pause(0.2)
            let applied: String? = await withCheckedContinuation { continuation in
                editor.webView.evaluateJavaScript("""
                    (() => {
                      const root = document.documentElement;
                      return [root.dataset.style, getComputedStyle(document.body).backgroundColor,
                              document.querySelector('#preview h1')?.dataset.themeProbe].join('|');
                    })()
                    """) { value, _ in
                    continuation.resume(returning: value as? String)
                }
            }
            expect(applied == "\(style.rawValue)|\(background)|kept" && windowDark() == style.isDark,
                   "стили: «\(style.title)» меняет палитру и сохраняет разметку просмотра (\(applied ?? "нет результата"))")
        }
        theme = .system
        expect(appearanceStyle == (systemDark ? .blulocoDark : .githubLight),
               "стили: системное оформление выбирает сохранённый светлый или тёмный стиль")
        lightStyle = startLightStyle
        darkStyle = startDarkStyle

        expect(toc.count == 6, "демо-документ: 6 заголовков (получено \(toc.count))")
        expect(!isDirty, "демо-документ не помечен изменённым")

        setDocumentFontSize(20)
        for (mode, selector, expected) in [(EditorMode.read, "#preview", "20px"),
                                           (.wysiwyg, "#wysiwyg .ProseMirror", "20px"),
                                           (.source, "#source .cm-editor", "17.5px")] {
            setMode(mode)
            let size: String = await withCheckedContinuation { continuation in
                editor.webView.evaluateJavaScript("getComputedStyle(document.querySelector(\(jsString(selector)))).fontSize") { value, _ in
                    continuation.resume(returning: value as? String ?? "")
                }
            }
            expect(size == expected, "размер шрифта в режиме «\(mode.title)» (получено \(size))")
        }
        setDocumentFontSize(AppState.defaultDocumentFontSize)
        editor.setDocumentWidth(510)
        for (mode, selector) in [(EditorMode.read, "#preview"), (.wysiwyg, "#wysiwyg")] {
            setMode(mode)
            let width: String = await withCheckedContinuation { continuation in
                editor.webView.evaluateJavaScript("getComputedStyle(document.querySelector(\(jsString(selector)))).maxWidth") { value, _ in
                    continuation.resume(returning: value as? String ?? "")
                }
            }
            expect(width == "510px", "поля: ширина сохраняется в режиме «\(mode.title)»")
        }
        setMode(.source)
        let hiddenWidthHandles: Bool = await withCheckedContinuation { continuation in
            editor.webView.evaluateJavaScript("document.getElementById('documentWidth').hidden") { value, _ in
                continuation.resume(returning: value as? Bool ?? false)
            }
        }
        expect(hiddenWidthHandles, "поля: границы скрыты в режиме Markdown")
        setMode(.read)
        editor.webView.evaluateJavaScript("""
            document.querySelector('#documentWidth button').dispatchEvent(new MouseEvent('dblclick', { bubbles: true }))
            """, completionHandler: nil)
        let resetWidth: String = await withCheckedContinuation { continuation in
            editor.webView.evaluateJavaScript("getComputedStyle(document.getElementById('preview')).maxWidth") { value, _ in
                continuation.resume(returning: value as? String ?? "")
            }
        }
        expect(resetWidth == "820px", "поля: двойной щелчок возвращает исходную ширину")

        // A folder with one file, opened as a project.
        let dir = URL(fileURLWithPath: "/tmp/sinmd-check", isDirectory: true)
        let file = dir.appendingPathComponent("Проверка.md")
        let original = "# Проверка\n\nПервый маркер поиска.\n\n## Второй раздел\n\nВторой маркер поиска.\n\n```mermaid\nflowchart LR\n  A[Старт] --> B[Финиш]\n```\n"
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
        let sourceShowsEdit: Bool = await withCheckedContinuation { continuation in
            editor.webView.evaluateJavaScript("document.querySelector('#source .cm-content').textContent.includes('Добавленный абзац.')") { value, _ in
                continuation.resume(returning: value as? Bool ?? false)
            }
        }
        expect(sourceShowsEdit, "режим Markdown показывает изменения из визуального редактора")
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
        await checkPDFOutput(expect)

        // Jumping to a heading must not break anything.
        if let second = toc.last { goto(second) }
        await pause(0.5)
        setMode(.read)
        await pause(1.2)
        expect(toc.count >= 2, "возврат в чтение после правки")
        await checkDocumentFind(expect)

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
        expect(inspectorLayout == .compact, "правая панель: при скрытии компактная панель не расширяется")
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
            let before = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
            showSettings()
            await pause(1.0)
            let settings = NSApp.windows.first { $0.isVisible && $0.canBecomeKey && !before.contains($0.windowNumber) }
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
        let secondTabID = open(tabFile2)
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
        if let original = activeTabID, let secondTabID {
            let originalOrder = tabs.map(\.id)
            let moved = moveTab(original, to: secondTabID)
            expect(moved && tabs.suffix(2).map(\.id) == [secondTabID, original] &&
                   activeTabID == original && markdown == editedMarkdown,
                   "вкладки: перенос вправо сохраняет активную вкладку и её правки")
            let restored = moveTab(original, to: secondTabID)
            expect(restored && tabs.map(\.id) == originalOrder && !moveTab(original, to: original),
                   "вкладки: перенос влево восстанавливает порядок, сброс на себя игнорируется")
        } else {
            expect(false, "вкладки: для проверки порядка есть две открытые вкладки")
        }
        selectTab(offset: 1)
        await pause(1.0)
        expect(currentFile == tabFile2 && markdown.contains("Вкладка два"), "следующая вкладка по команде")
        await shoot(name: "tabs")
        closeActiveTab()
        await pause(0.8)
        expect(tabs.count == tabsBefore && currentFile == file, "вкладка закрылась, активна соседняя")
        // После закрытия демо окно остаётся без открытых документов.
        if isDirty { savedMarkdown = markdown }
        closeActiveTab()
        await pause(0.8)
        expect(tabs.count == 1 && currentFile == nil, "после закрытия файла осталась демо-вкладка")
        closeActiveTab()
        await pause(0.8)
        expect(tabs.isEmpty && activeTabID == nil && markdown.isEmpty && toc.isEmpty,
               "закрытие демо оставляет пустую панель вкладок и содержание")

        setMode(.read)
        newTab()
        await pause(0.6)
        let draftID = activeTabID
        expect(tabs.count == 1 && currentFile == nil && markdown.isEmpty && mode == .wysiwyg && canSave,
               "плюс: открывается пустой документ, который можно редактировать и сохранить")
        editor.webView.evaluateJavaScript("sinmd.insert('Черновик')", completionHandler: nil)
        await pause(0.6)
        newTab()
        await pause(0.6)
        expect(tabs.count == 2 && activeTabID != draftID && markdown.isEmpty,
               "плюс: следующий документ открывается в отдельной вкладке")
        closeActiveTab()
        await pause(0.6)
        expect(activeTabID == draftID && markdown.contains("Черновик") && isDirty,
               "плюс: правки несохранённого документа остаются в его вкладке")
        savedMarkdown = markdown
        closeActiveTab()
        expect(tabs.isEmpty && activeTabID == nil, "закрытие последнего документа не возвращает демо")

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
        for action in [ShortcutAction.newTab, .print, .exportPDF] {
            expect(action.defaultBinding.conflictingMenuTitle(in: NSApp.mainMenu) == action.title,
                   "горячие клавиши: \(action.defaultBinding.label) — «\(action.title)»")
        }
        expect(menuKeys.contains { $0.0 == ShortcutAction.findDocument.title && $0.1 == "f" && $0.2 == .command },
               "горячие клавиши: ⌘F — поиск в документе")
        expect(assignShortcut(ShortcutAction.save.defaultBinding, to: .newTab) == ShortcutAction.save.title,
               "горячие клавиши: занятое сочетание не переназначается")
        let customShortcut = ShortcutBinding("k", flags: [.command, .control, .option])
        expect(assignShortcut(customShortcut, to: .newTab) == nil,
               "горячие клавиши: свободное сочетание назначается")
        await pause(0.5)
        expect(customShortcut.conflictingMenuTitle(in: NSApp.mainMenu) == ShortcutAction.newTab.title,
               "горячие клавиши: новое сочетание применяется к команде меню")
        resetShortcuts()
        await pause(0.5)
        expect(ShortcutAction.newTab.defaultBinding.conflictingMenuTitle(in: NSApp.mainMenu) == ShortcutAction.newTab.title,
               "горячие клавиши: сброс возвращает исходное сочетание в меню")

        checkSidebarFolders(expect)
        await checkNotes(expect)
        await checkReadingLinks(expect)
        await checkPlainText(expect)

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

    private func checkReadingLinks(_ expect: (Bool, String) -> Void) async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let source = directory.appendingPathComponent("Ссылки.md")
        let target = directory.appendingPathComponent("Linked File.md")
        defer { try? FileManager.default.removeItem(at: directory) }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            try "# Ссылки\n\n[Другой документ](Linked%20File.md#нужный-раздел)".write(to: source, atomically: true, encoding: .utf8)
            let filler = String(repeating: "Абзац для проверки прокрутки.\n\n", count: 40)
            let contents = "# Другой документ\n\n" + filler + "## Нужный раздел\n\n" + filler
            try contents.write(to: target, atomically: true, encoding: .utf8)
            setMode(.read)
            guard let sourceID = open(source) else {
                expect(false, "ссылки: исходный документ открыт")
                return
            }
            await pause(0.5)
            editor.webView.evaluateJavaScript("""
                document.querySelector('#preview a').dispatchEvent(new PointerEvent('pointerover', { bubbles: true }))
                """, completionHandler: nil)
            await pause(0.25)
            let hovered = hoveredLinkAddress.flatMap { URLComponents(string: $0) }
            expect(hovered?.url?.standardizedFileURL.deletingPathExtension().lastPathComponent == "Linked File" &&
                   hovered?.fragment == "нужный-раздел",
                   "ссылки: наведение показывает путь к документу и якорь")
            editor.webView.evaluateJavaScript("""
                document.querySelector('#preview a').dispatchEvent(new PointerEvent('pointerout', { bubbles: true }))
                """, completionHandler: nil)
            await pause(0.25)
            expect(hoveredLinkAddress == nil, "ссылки: при уходе указателя адрес исчезает")
            updateHoveredLink("https://example.com/guide#install", from: sourceID, mode: .read)
            expect(hoveredLinkAddress == "https://example.com/guide#install", "ссылки: внешний адрес показан целиком")
            followLink("Linked%20File.md#нужный-раздел", from: sourceID, inReading: true)
            expect(currentFile?.standardizedFileURL.path == target.standardizedFileURL.path && activeTabID != sourceID,
                   "ссылки: относительный Markdown-файл открывается во вкладке")
            updateHoveredLink("https://example.com/old", from: sourceID, mode: .read)
            expect(hoveredLinkAddress == nil, "ссылки: переключение вкладки очищает адрес, старые события игнорируются")
            await pause(0.5)
            let arrived: Bool = await withCheckedContinuation { continuation in
                editor.webView.evaluateJavaScript("document.getElementById('нужный-раздел')?.getBoundingClientRect().top < 40 && document.scrollingElement.scrollTop > 0") { value, _ in
                    continuation.resume(returning: value as? Bool ?? false)
                }
            }
            expect(arrived, "ссылки: якорь в новом документе прокручивает к разделу")
            if case .external(let url) = try ReadingLink.resolve("https://example.com/guide#install", from: source) {
                expect(url.absoluteString == "https://example.com/guide#install", "ссылки: веб-адрес идёт в браузер целиком")
            } else {
                expect(false, "ссылки: веб-адрес распознан")
            }
            for tab in tabs where tab.file == source || tab.file?.standardizedFileURL.path == target.standardizedFileURL.path {
                closeTab(tab.id)
            }
        } catch {
            expect(false, "ссылки: \(error.localizedDescription)")
        }
    }

    private func checkPlainText(_ expect: (Bool, String) -> Void) async {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).txt")
        let firstLine = "# <h1>Обычный текст</h1>"
        let text = firstLine + "\n" + String(repeating: "Длинная строка. ", count: 25_000)
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            try text.write(to: file, atomically: true, encoding: .utf8)
            setMode(.read)
            guard let id = open(file) else {
                expect(false, "текстовый файл: вкладка открывается")
                return
            }
            defer { closeTab(id) }
            expect(activeTab?.isLoading == true && !canSave, "текстовый файл: чтение началось в фоне")
            expect(open(file) == id, "текстовый файл: повторное открытие использует ту же вкладку")
            await pause(0.7)
            let visible: Bool = await withCheckedContinuation { continuation in
                editor.webView.evaluateJavaScript("""
                    !document.getElementById('source').hidden &&
                    document.getElementById('preview').hidden &&
                    document.querySelector('#source .cm-line')?.textContent === \(jsString(firstLine))
                    """) { value, _ in
                        continuation.resume(returning: value as? Bool ?? false)
                    }
            }
            expect(canUseDocument && isPlainText && markdown == text && !isDirty && toc.isEmpty && visible,
                   "текстовый файл: длинная строка открывается, Markdown и HTML остаются обычным текстом")
        } catch {
            expect(false, "текстовый файл: \(error.localizedDescription)")
        }
    }

    private func checkNotes(_ expect: (Bool, String) -> Void) async {
        let noteTag = DocumentTag(name: "Личное", color: .purple)
        let folderTag = DocumentTag(name: "Папка заметок", color: .orange)
        defer {
            if activeTab?.isNote == true {
                savedMarkdown = markdown
                closeActiveTab()
            }
            try? FileManager.default.removeItem(at: notesStore.directory)
            refreshNotes()
            updateDocumentTags {
                $0.remove(noteTag.id)
                $0.remove(folderTag.id)
            }
        }
        newNote()
        guard let file = currentFile, activeTab?.isNote == true, notesTree?.fileBranch(to: file) != nil else {
            expect(false, "заметки: новая заметка открывается в редакторе и появляется в списке (\(message ?? "без ошибки"))")
            return
        }
        let note = Note(id: file)
        await pause(0.5)
        editor.webView.evaluateJavaScript("sinmd.insert('Текст личной заметки')", completionHandler: nil)
        await pause(0.5)
        let persisted = try? String(contentsOf: note.id, encoding: .utf8)
        expect(persisted?.contains("Текст личной заметки") == true && !isDirty,
               "заметки: правки автоматически сохраняются на диске")
        do {
            let second = try notesStore.create()
            refreshNotes()
            expect(notesTree?.children?.count == 2 && second.id != note.id,
                   "заметки: новые заметки получают разные имена")
            updateDocumentTags {
                $0.save(noteTag)
                $0.save(folderTag)
                $0.set(noteTag.id, on: note.id, assigned: true)
                $0.set(folderTag.id, on: notesStore.directory, assigned: true)
            }
            expect(documentTags.matches(at: note.id, inheriting: false).map(\.id) == [noteTag.id] &&
                   documentTags.matches(at: second.id, inheriting: false).isEmpty,
                   "заметки: у каждой заметки собственные теги без наследования от папки хранения")
            try renameNote(note, to: "Переименованная заметка")
            guard let renamedFile = currentFile else {
                expect(false, "заметки: у переименованной заметки есть путь")
                return
            }
            expect(title == "Переименованная заметка" && notesTree?.fileBranch(to: renamedFile) != nil,
                   "заметки: переименование обновляет список и открытую вкладку")
            closeActiveTab()
            open(renamedFile)
            expect(activeTab?.isNote == true && markdown.contains("Текст личной заметки"),
                   "заметки: сохранённый текст восстанавливается после повторного открытия")
            expect(documentTags.directIDs(at: renamedFile) == [noteTag.id] &&
                   documentTags.directIDs(at: note.id).isEmpty,
                   "заметки: теги сохраняются при переименовании и повторном открытии")
            let folder = try notesStore.createFolder("Работа")
            let nested = try notesStore.createFolder("Черновики", in: folder)
            let nestedNote = try notesStore.create(in: nested)
            expect(notesStore.contains(nestedNote.id) && nestedNote.id.deletingLastPathComponent().path == nested.path,
                   "заметки: новую заметку можно создать сразу в подпапке")
            let beforeMove = activeTabID
            let renamedNote = Note(id: renamedFile)
            expect(!moveNote(renamedNote, to: renamedFile.deletingLastPathComponent()) && currentFile == renamedFile,
                   "заметки: перенос в текущую папку не меняет путь")
            guard moveNote(renamedNote, to: nested), let moved = currentFile else {
                expect(false, "заметки: перенос в подпапку завершился ошибкой")
                return
            }
            expect(activeTabID == beforeMove && notesStore.contains(moved) &&
                   notesTree?.fileBranch(to: moved)?.map(\.lastPathComponent).suffix(3)
                       .elementsEqual(["Работа", "Черновики", "Переименованная заметка.md"]) == true &&
                   documentTags.directIDs(at: moved) == [noteTag.id] &&
                   documentTags.directIDs(at: renamedFile).isEmpty,
                   "заметки: перенос сохраняет вкладку, теги и путь в дереве")
            expect(notesTree?.matchingFileNames("переименованная")?.fileBranch(to: moved) != nil &&
                   notesTree?.matchingFileNames("переименованная")?.fileBranch(to: nestedNote.id) == nil,
                   "заметки: поиск сохраняет ветку найденной заметки")
            func siblings(of file: URL) -> [URL] {
                guard let tree = notesTree, let parent = tree.fileBranch(to: file)?.dropLast().last else { return [] }
                return tree.folders.first { $0.id == parent }?.children?.filter { !$0.isDirectory }.map(\.id) ?? []
            }
            let childFiles = siblings(of: moved)
            guard childFiles.count == 2, let first = childFiles.first, let last = childFiles.last else {
                expect(false, "заметки: в подпапке есть обе заметки для сортировки (\(childFiles.map(\.lastPathComponent)))")
                return
            }
            let expectedOrder = [last, first].map(\.lastPathComponent)
            expect(placeNote(last, nextTo: first, after: false),
                   "заметки: файл можно поставить перед соседней заметкой (\(expectedOrder))")
            refreshNotes()
            expect(siblings(of: moved).map(\.lastPathComponent) == expectedOrder,
                   "заметки: ручной порядок сохраняется после повторного чтения дерева")
            try renameNotesFolder(folder, to: "Проекты")
            guard let relocated = currentFile else {
                expect(false, "заметки: у заметки в переименованной папке есть путь")
                return
            }
            expect(activeTabID == beforeMove && notesTree?.fileBranch(to: moved) == nil &&
                   notesTree?.fileBranch(to: relocated)?.map(\.lastPathComponent).suffix(3)
                       .elementsEqual(["Проекты", "Черновики", "Переименованная заметка.md"]) == true &&
                   documentTags.directIDs(at: relocated) == [noteTag.id] &&
                   notesTree?.fileBranch(to: second.id) != nil,
                   "заметки: переименование папки переносит ветку и сохраняет заметки в корне")
            expect(siblings(of: relocated).map(\.lastPathComponent) == expectedOrder,
                   "заметки: ручной порядок сохраняется при переименовании папки")
            editor.webView.evaluateJavaScript("sinmd.insert('Правка после перемещения')", completionHandler: nil)
            await pause(0.5)
            expect((try? String(contentsOf: relocated, encoding: .utf8))?.contains("Правка после перемещения") == true,
                   "заметки: автосохранение пишет по новому пути")
        } catch {
            expect(false, "заметки: \(error.localizedDescription)")
        }
    }

    private func checkDocumentFind(_ expect: (Bool, String) -> Void) async {
        showDocumentFind()
        documentFindQuery = "МАРКЕР ПОИСКА"
        for mode in [EditorMode.read, .wysiwyg, .source] {
            setMode(mode)
            await pause(0.5)
            expect(documentFindResult?.total == 2,
                   "поиск в режиме «\(mode.title)» находит оба совпадения без учёта регистра (найдено \(documentFindResult?.total ?? -1))")
        }
        moveDocumentFind(by: -1)
        await pause(0.5)
        expect(documentFindResult?.position == 2, "поиск: переход назад с первого результата ведёт к последнему")
        moveDocumentFind(by: 1)
        await pause(0.5)
        expect(documentFindResult?.position == 1, "поиск: переход вперёд с последнего результата ведёт к первому")
        closeDocumentFind(restoreFocus: false)
        expect(!isDocumentFindVisible && documentFindResult == nil, "поиск закрывается, счётчик очищается")
        documentFindQuery = ""
        setMode(.read)
        await pause(0.5)
    }

    private func checkPDFOutput(_ expect: (Bool, String) -> Void) async {
        guard let activeTabID else {
            expect(false, "экспорт PDF: есть открытый документ")
            return
        }
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: destination) }
        do {
            let html = try await editor.printableHTML(documentID: activeTabID, title: "Проверка PDF")
            expect(html.contains("<svg") && html.contains("Второй раздел") && mode == .source,
                   "экспорт PDF: готовое оформление с диаграммой из режима Markdown")
            let output = DocumentOutput(resourceRoot: Res.web)
            try await output.load(html)
            try await output.exportPDF(to: destination)
            let pdf = PDFDocument(url: destination)
            expect((pdf?.pageCount ?? 0) > 0 && pdf?.string?.contains("Второй раздел") == true,
                   "экспорт PDF: сохранён PDF с текстом документа")
        } catch {
            expect(false, "экспорт PDF: \(error.localizedDescription)")
        }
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
            let otherFile = folder.appendingPathComponent("Заголовок.md")
            try "# Файл".write(to: otherFile, atomically: true, encoding: .utf8)
            let count = projects.count
            addFolders([folder, neighbor, folder], openFirst: false)
            expect(projects.count == count + 2, "панель: несколько папок сразу, без дублей")
            let tree = Files.scan(folder)
            let results = tree.matchingFileNames("фАЙЛ.MD")
            let branches = results?.children?.map { $0.id.resolvingSymlinksInPath().path }
            let matches = results?.children?.first?.children?.map { $0.id.resolvingSymlinksInPath().path }
            expect(branches == [subfolder.resolvingSymlinksInPath().path] && matches == [file.resolvingSymlinksInPath().path],
                   "поиск файлов: регистр не важен, остаются совпавший файл и путь к нему")
            expect(tree.matchingFileNames("нет совпадений") == nil && tree.matchingFileNames("") == tree,
                   "поиск файлов: пустой результат и восстановление полного дерева")
            expect(tree.fileBranch(to: file)?.map { $0.resolvingSymlinksInPath().path } ==
                   [folder, subfolder, file].map { $0.resolvingSymlinksInPath().path } &&
                   tree.fileBranch(to: neighbor) == nil,
                   "панель: путь к файлу в дереве содержит все родительские папки")
            let expandedRows = tree.visibleRows { _, _ in true }
            let collapsedRows = tree.visibleRows { _, depth in depth == 0 }
            expect(expandedRows.map(\.depth) == [0, 1, 2, 1] && collapsedRows.map(\.depth) == [0, 1, 1],
                   "панель: уровни видимых строк соответствуют вложенности раскрытых папок")

            var work = DocumentTag(name: "Работа", color: .green)
            let review = DocumentTag(name: "Проверка", color: .orange)
            updateDocumentTags {
                $0.save(work)
                $0.save(review)
                $0.set(work.id, on: subfolder, assigned: true)
                $0.set(work.id, on: file, assigned: true)
                $0.set(review.id, on: otherFile, assigned: true)
                $0.set(review.id, on: neighbor, assigned: true)
            }
            let activeTags: Set<UUID> = [work.id, review.id]
            let filtered = documentTags.filteredTree(tree, query: "файл", ids: activeTags)
            expect(documentTags.filteredTree(tree, query: "", ids: activeTags) == tree &&
                   filtered == results &&
                   documentTags.filteredTree(tree, query: "заголовок", ids: [work.id]) == nil,
                   "теги: совпадение любого выбранного тега и одновременный поиск по имени")
            work.color = .blue
            updateDocumentTags { $0.save(work) }
            let restoredTags = try JSONDecoder().decode(DocumentTags.self, from: JSONEncoder().encode(documentTags))
            let match = restoredTags.matches(at: file)
            expect(match.count == 1 && match.first?.isDirect == true && match.first?.tag.color == .blue &&
                   match.first?.folders.map { DocumentTags.path(for: $0) } == [DocumentTags.path(for: subfolder)],
                   "теги: одна метка для прямого и унаследованного тега, обновлённый цвет сохраняется")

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
            expect(documentTags.directIDs(at: renamedFile) == [work.id] &&
                   documentTags.directIDs(at: renamedSubfolder) == [work.id] &&
                   documentTags.directIDs(at: file).isEmpty &&
                   documentTags.directIDs(at: neighbor) == [review.id],
                   "теги: при переименовании папки переносится её ветка, соседний проект сохраняет теги")
            let newFile = renamedSubfolder.appendingPathComponent("Черновик.md")
            try renameFile(renamedFile, to: newFile.deletingPathExtension().lastPathComponent)
            expect(documentTags.directIDs(at: newFile) == [work.id] &&
                   documentTags.directIDs(at: renamedFile).isEmpty && currentFile == newFile && isDirty,
                   "теги: переименование файла переносит тег и сохраняет правки в активной вкладке")
            updateDocumentTags { $0.set(work.id, on: newFile, assigned: false) }
            let inheritedTree = documentTags.filteredTree(Files.scan(renamed), query: "черновик", ids: [work.id])
            expect(documentTags.directIDs(at: newFile).isEmpty &&
                   documentTags.matches(at: newFile).map(\.id) == [work.id] &&
                   inheritedTree?.children?.first?.children?.first?.name == newFile.lastPathComponent,
                   "теги: снятие тега с файла сохраняет унаследованный тег и совпадение в фильтре")
            updateDocumentTags {
                $0.remove(work.id)
                $0.remove(review.id)
            }
            expect(documentTags.matches(at: newFile).isEmpty && documentTags.directIDs(at: neighbor).isEmpty,
                   "теги: удаление общего тега снимает все его назначения")
            save()
            expect((try? String(contentsOf: newFile, encoding: .utf8)) == markdown && !isDirty,
                   "панель: правка сохраняется по новому пути")

            removeFolderFromSidebar(renamed)
            expect(!projects.contains { $0.id == renamed } && manager.fileExists(atPath: newFile.path),
                   "панель: удаление из списка сохраняет файлы на диске")
            removeFolderFromSidebar(neighbor)
            if isDirty { savedMarkdown = markdown }
            closeActiveTab()
        } catch {
            expect(false, "панель: \(error.localizedDescription)")
        }
    }
}
