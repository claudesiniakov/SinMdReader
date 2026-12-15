# SinMdReader

A native macOS app for reading and editing Markdown with **live diagrams**. SinMdReader renders diagrams locally using Swift and JavaScriptCore.

## Diagrams from Text

```mermaid
flowchart LR
  A[Open file] --> B{Markdown?}
  B -->|Yes| C[Show document]
  B -->|No| D[Open as text]
  C --> E[Edit]
  E --> F[Save]
```

## How the Editor Works

```mermaid
sequenceDiagram
  participant U as User
  participant S as SwiftUI
  participant W as Editor
  U->>S: Open README.md
  S->>W: load(markdown)
  W-->>S: Contents and toolbar state
  U->>S: ⌘S
  S->>S: Save file
```

## Modes

| Mode | Editable | Display |
| --- | --- | --- |
| Read | No | Formatted document with diagrams |
| Edit | Yes | Visual editor |
| Markdown | Yes | Source text with syntax highlighting |

## Code Example

```swift
func svg(for source: String, syntax: String?) -> Result<String, DiagramError> {
    loadIfNeeded()
    return render.call(withArguments: [source, syntax ?? NSNull()])
}
```

## Tasks

- [x] SwiftUI interface
- [x] Diagrams via JavaScriptCore
- [ ] Native editor based on NSTextView

> Use ⌘1, ⌘2, and ⌘3 to switch modes, ⌘O to open a folder, and ⌘S to save a file.
