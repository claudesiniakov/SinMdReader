// Рисует Resources/AppIcon.png (1024×1024): надпись «.md» на синей подложке.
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

// Надпись «.md»: кегль подбирается по ширине, центр — по реальным контурам букв,
// а не по строке, иначе точка и выносные элементы сдвигают надпись.
let mark = ".md"
let base = NSFont.systemFont(ofSize: 100, weight: .heavy)
let rounded = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 100) } ?? base
func line(_ size: CGFloat) -> CTLine {
    let font = NSFont(descriptor: rounded.fontDescriptor, size: size) ?? rounded
    let text = NSAttributedString(string: mark, attributes: [.font: font, .foregroundColor: NSColor.white, .kern: -size * 0.02])
    return CTLineCreateWithAttributedString(text)
}
let target = (side - inset * 2) * 0.74
let probe = CTLineGetImageBounds(line(100), context.cgContext)
let text = line(100 * target / probe.width)
let bounds = CTLineGetImageBounds(text, context.cgContext)
context.cgContext.textPosition = CGPoint(x: (side - bounds.width) / 2 - bounds.minX,
                                         y: (side - bounds.height) / 2 - bounds.minY)
CTLineDraw(text, context.cgContext)
image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]) else {
    exit(1)
}
try! FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
try! png.write(to: out)
print("Готово: \(out.path)")
