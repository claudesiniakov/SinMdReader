import Foundation

enum Demo {
    static let document: String = {
        guard L10n.language == .english else { return russian }
        let url = Res.dir.appendingPathComponent("en.lproj/Demo.md")
        return (try? String(contentsOf: url, encoding: .utf8)) ?? russian
    }()

    private static let russian = #"""
    # SinMdReader

    Нативное приложение для macOS: чтение и редактирование Markdown с **живыми
    диаграммами**. Диаграммы рисует Swift через JavaScriptCore, без браузера.

    ## Диаграмма из текста

    ```mermaid
    flowchart LR
      A[Открыть файл] --> B{Markdown?}
      B -->|да| C[Показать документ]
      B -->|нет| D[Открыть как текст]
      C --> E[Редактировать]
      E --> F[Сохранить]
    ```

    ## Как устроен обмен

    ```mermaid
    sequenceDiagram
      participant U as Пользователь
      participant S as SwiftUI
      participant W as Редактор
      U->>S: Открыть README.md
      S->>W: load(markdown)
      W-->>S: содержание и состояние кнопок
      U->>S: ⌘S
      S->>S: Записать файл
    ```

    ## Режимы

    | Режим | Правка | Что показывает |
    | --- | --- | --- |
    | Чтение | нет | Документ с диаграммами |
    | Редактор | да | Визуальная правка |
    | Markdown | да | Исходный текст с подсветкой |

    ## Пример кода

    ```swift
    func svg(for source: String, syntax: String?) -> Result<String, DiagramError> {
        loadIfNeeded()
        return render.call(withArguments: [source, syntax ?? NSNull()])
    }
    ```

    ## Задачи

    - [x] Оболочка на SwiftUI
    - [x] Диаграммы через JavaScriptCore
    - [ ] Нативный редактор на NSTextView

    > Подсказка: режимы переключаются клавишами ⌘1, ⌘2 и ⌘3, папка открывается
    > через ⌘O, файл сохраняется через ⌘S.
    """#
}
