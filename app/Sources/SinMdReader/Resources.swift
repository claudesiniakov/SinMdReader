import Foundation

/// Where the app's bundled web page and the diagram renderer live.
enum Res {
    static let dir: URL = {
        if let path = ProcessInfo.processInfo.environment["SINMD_RESOURCES"] {
            return URL(fileURLWithPath: path)
        }
        return Bundle.main.resourceURL ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    }()

    static let web = dir.appendingPathComponent("web", isDirectory: true)
    static let diagrams = dir.appendingPathComponent("diagrams.cjs")
}

/// A JavaScript string literal: the app passes markdown into the page this way.
func jsString(_ value: String) -> String {
    var out = "\""
    for scalar in value.unicodeScalars {
        switch scalar {
        case "\"": out += "\\\""
        case "\\": out += "\\\\"
        case "\n": out += "\\n"
        case "\r": out += "\\r"
        case "\t": out += "\\t"
        // Valid in JSON but not in a JavaScript string literal.
        case "\u{2028}": out += "\\u2028"
        case "\u{2029}": out += "\\u2029"
        default:
            if scalar.value < 0x20 {
                out += String(format: "\\u%04x", scalar.value)
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
    }
    return out + "\""
}
