export const demoFiles = {
  'README.md': `# SinMdReader

Нативное приложение для **чтения** и *редактирования* Markdown-файлов. Это веб-прототип интерфейса.

## Возможности

- Панель проектов и дерево файлов слева
- Визуальный редактор (WYSIWYG) по центру
- Содержание документа и панель инструментов справа
- Три режима: **Чтение**, **Редактор**, **Markdown**

### Список задач

- [x] Прототип интерфейса
- [x] Подсветка синтаксиса
- [ ] Нативная версия на SwiftUI

## Пример кода

\`\`\`swift
import SwiftUI

@main
struct SinMdReaderApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: MarkdownDocument()) { file in
            EditorView(document: file.$document)
        }
    }
}
\`\`\`

\`\`\`javascript
function toc(markdown) {
  return markdown
    .split('\\n')
    .filter((line) => /^#{1,6}\\s/.test(line))
    .map((line) => line.replace(/^#+\\s*/, ''));
}
\`\`\`

## Таблица

| Режим | Редактирование | Описание |
| --- | --- | --- |
| Чтение | нет | Отформатированный документ |
| Редактор | да | Визуальная правка |
| Markdown | да | Исходный текст с подсветкой |

> Совет: переключайте режимы клавишами ⌘1, ⌘2 и ⌘3. Сохранение: ⌘S.

---

Подробнее в [документации CommonMark](https://commonmark.org).
`,
  'docs/Roadmap.md': `# Дорожная карта

## Этап 1. Веб-прототип

Проверяем расположение панелей и сценарии работы.

## Этап 2. SwiftUI

1. \`DocumentGroup\` для открытия файлов
2. Боковая панель с папками через \`NavigationSplitView\`
3. Редактор на базе \`NSTextView\` с подсветкой

## Этап 3. Полировка

- Экспорт в PDF
- Регистрация как обработчика \`.md\` в Finder
`,
  'docs/Синтаксис.md': `# Шпаргалка по Markdown

## Текст

**Жирный**, *курсив*, ~~зачёркнутый~~, \`код\`.

## Python

\`\`\`python
from pathlib import Path

def word_count(path: Path) -> int:
    return len(path.read_text(encoding="utf-8").split())
\`\`\`

## JSON

\`\`\`json
{ "name": "SinMdReader", "version": "0.1.0", "native": true }
\`\`\`
`,
  'notes/Идеи.md': `# Идеи

- Быстрый поиск по всем файлам проекта
- Вкладки для нескольких документов
- Режим фокуса без боковых панелей
`,
};
