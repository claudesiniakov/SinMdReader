// Рисует Resources/AppIcon.png (1024×1024): страница Markdown со стрелкой вниз.
// Запуск: swift scripts/make-icon.swift Resources/AppIcon.png
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/AppIcon.png")
let side: CGFloat = 1024
let image = NSImage(size: NSSize(width: side, height: side))

image.lockFocus()
guard let context = NSGraphicsContext.current else { exit(1) }
context.imageInterpolation = .high

// Подложка: скруглённый квадрат с градиентом, как у системных иконок.
let inset: CGFloat = 60
let plate = NSBezierPath(
    roundedRect: NSRect(x: inset, y: inset, width: side - inset * 2, height: side - inset * 2),
    xRadius: 200,
    yRadius: 200
)
NSGradient(starting: NSColor(srgbRed: 0.33, green: 0.47, blue: 0.98, alpha: 1),
           ending: NSColor(srgbRed: 0.13, green: 0.25, blue: 0.78, alpha: 1))?
    .draw(in: plate, angle: -90)

// Знак Markdown: «M» и стрелка вниз.
let mark = "M↓" as NSString
let font = NSFont.systemFont(ofSize: 430, weight: .bold)
let attributes: [NSAttributedString.Key: Any] = [
    .font: font,
    .foregroundColor: NSColor.white,
]
let size = mark.size(withAttributes: attributes)
mark.draw(
    at: NSPoint(x: (side - size.width) / 2, y: (side - size.height) / 2 - 20),
    withAttributes: attributes
)
image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]) else {
    exit(1)
}
try! FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
try! png.write(to: out)
print("Готово: \(out.path)")
