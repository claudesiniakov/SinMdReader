import Foundation
import JavaScriptCore
import AppKit

/// Diagrams from text, drawn to SVG by @dskripchenko/diagrams running in
/// JavaScriptCore — no WebView involved. Text is measured with CoreText so the
/// layout matches the fonts macOS actually draws with.
final class Diagrams {
    static let shared = Diagrams()

    private let context = JSContext()!
    private var render: JSValue?
    private var cache: [String: Result<String, DiagramError>] = [:]
    private var fonts: [String: CTFont] = [:]
    private var loaded = false

    struct DiagramError: Error { let message: String }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true

        context.exceptionHandler = { _, value in
            NSLog("SinMdReader diagrams: %@", value?.toString() ?? "unknown JS error")
        }

        let measure: @convention(block) (String, JSValue) -> [String: Double] = { [weak self] text, spec in
            let size = spec.forProperty("size")?.toDouble() ?? 14
            let bold = spec.forProperty("weight")?.toString() == "bold"
            let italic = spec.forProperty("style")?.toString() == "italic"
            return self?.measure(text, size: size, bold: bold, italic: italic)
                ?? ["width": Double(text.count) * size * 0.5, "height": size * 1.2]
        }
        context.setObject(measure, forKeyedSubscript: "nativeMeasure" as NSString)

        guard let source = try? String(contentsOf: Res.diagrams, encoding: .utf8) else {
            NSLog("SinMdReader diagrams: %@ is missing", Res.diagrams.path)
            return
        }
        context.evaluateScript("var module = { exports: {} }; var exports = module.exports;")
        context.evaluateScript(source)
        render = context.evaluateScript("""
        (function (source, syntax) {
          try {
            var options = { measureText: function (t, f) { return nativeMeasure(t, f); } };
            if (syntax) options.syntax = syntax;
            return { svg: module.exports.render(source, options).svg };
          } catch (e) {
            return { error: String((e && (e.message || e.toString())) || 'не удалось нарисовать диаграмму') };
          }
        })
        """)
    }

    private func measure(_ text: String, size: Double, bold: Bool, italic: Bool) -> [String: Double] {
        let key = "\(size)|\(bold)|\(italic)"
        let font: CTFont
        if let cached = fonts[key] {
            font = cached
        } else {
            var descriptor = NSFont.systemFont(ofSize: size, weight: bold ? .bold : .regular).fontDescriptor
            if italic {
                descriptor = descriptor.withSymbolicTraits(.italic)
            }
            let made = NSFont(descriptor: descriptor, size: size) ?? NSFont.systemFont(ofSize: size)
            font = made as CTFont
            fonts[key] = font
        }
        let attributed = NSAttributedString(string: text, attributes: [.font: font as Any])
        let line = CTLineCreateWithAttributedString(attributed)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        return ["width": Double(width), "height": Double(ascent + descent)]
    }

    /// `syntax` may be nil: the renderer recognises it from the source.
    func svg(for source: String, syntax: String?) -> Result<String, DiagramError> {
        loadIfNeeded()
        let key = "\(syntax ?? "auto")\u{1}\(source)"
        if let hit = cache[key] { return hit }
        guard let render else {
            return .failure(DiagramError(message: "рендер диаграмм не загружен"))
        }
        var arguments: [Any] = [source]
        arguments.append(syntax ?? NSNull())
        let result: Result<String, DiagramError>
        if let value = render.call(withArguments: arguments),
           let svg = value.forProperty("svg")?.toString(), !svg.isEmpty, svg != "undefined" {
            result = .success(svg)
        } else {
            let message = render.call(withArguments: arguments)?.forProperty("error")?.toString()
            result = .failure(DiagramError(message: message ?? "не удалось нарисовать диаграмму"))
        }
        if cache.count > 200 { cache.removeAll() }
        cache[key] = result
        return result
    }
}
