import Foundation
import CryptoKit

/// Номер версии вида `1.2.3` (префикс `v` и суффиксы вроде `-beta` при сравнении не учитываются).
struct AppVersion: Comparable, CustomStringConvertible, Hashable {
    let components: [Int]

    init?(_ raw: String) {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        if let dash = s.firstIndex(where: { $0 == "-" || $0 == "+" }) { s = String(s[..<dash]) }
        var nums: [Int] = []
        for part in s.split(separator: ".", omittingEmptySubsequences: false) {
            guard let n = Int(part), n >= 0 else { return nil }
            nums.append(n)
        }
        guard !nums.isEmpty else { return nil }
        while nums.count > 1, nums.last == 0 { nums.removeLast() }
        components = nums
    }

    var description: String {
        var c = components
        while c.count < 3 { c.append(0) }
        return c.map(String.init).joined(separator: ".")
    }

    static func < (a: AppVersion, b: AppVersion) -> Bool {
        for i in 0..<max(a.components.count, b.components.count) {
            let x = i < a.components.count ? a.components[i] : 0
            let y = i < b.components.count ? b.components[i] : 0
            if x != y { return x < y }
        }
        return false
    }
}

struct ReleaseInfo: Equatable {
    let version: AppVersion
    let tag: String
    let title: String
    let notes: String
    let pageURL: URL
    let archiveURL: URL
    /// Размер из API; 0, если релиз найден запасным путём через страницу.
    let archiveSize: Int64
    let checksumURL: URL?
    /// Офлайн-подпись архива; без неё обновление не устанавливается.
    let signatureURL: URL?
}

enum ReleaseFeedError: LocalizedError, Equatable {
    case invalidResponse
    case noArchive
    case badVersion(String)
    case rateLimited

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return L10n.text("Сервер обновлений вернул неожиданный ответ")
        case .noArchive: return L10n.text("В релизе нет архива \(ReleaseFeed.archiveName)")
        case let .badVersion(tag): return L10n.text("Не удалось разобрать номер версии «\(tag)»")
        case .rateLimited: return L10n.text("GitHub ограничил частоту запросов — попробуйте через несколько минут")
        }
    }
}

/// Лента обновлений — последний опубликованный релиз на GitHub. Черновики в неё не попадают:
/// CI выкладывает черновик, а публикует его только офлайн-подпись (`scripts/sign-release.sh`).
enum ReleaseFeed {
    static let owner = "claudesiniakov"
    static let repo = "SinMdReader"
    static let archiveName = "SinMdReader.zip"

    static var latestURL: URL { URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest")! }
    static var releasesPage: URL { URL(string: "https://github.com/\(owner)/\(repo)/releases")! }
    /// Страница перенаправляет на тег последнего релиза; у неё нет лимита API в 60 запросов в час.
    static var latestPageURL: URL { URL(string: "https://github.com/\(owner)/\(repo)/releases/latest")! }

    private static func isOurs(_ parts: [String]) -> Bool {
        parts.count >= 2 && parts[0].lowercased() == owner.lowercased() && parts[1].lowercased() == repo.lowercased()
    }

    /// Тег из адреса вида `https://github.com/<owner>/<repo>/releases/tag/v1.2.3`.
    static func tag(fromLocation url: URL) -> String? {
        guard url.scheme == "https", url.host == "github.com" else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count == 5, isOurs(parts), parts[2] == "releases", parts[3] == "tag", !parts[4].isEmpty
        else { return nil }
        return parts[4]
    }

    /// Релиз по одному тегу: адреса файлов у GitHub предсказуемы. Заметок здесь нет — их отдаёт только API.
    static func fallback(tag: String) -> ReleaseInfo? {
        guard let version = AppVersion(tag),
              let page = URL(string: "https://github.com/\(owner)/\(repo)/releases/tag/\(tag)") else { return nil }
        let base = "https://github.com/\(owner)/\(repo)/releases/download/\(tag)/"
        func asset(_ name: String) -> URL? { URL(string: base + name).flatMap { isTrustedDownload($0) ? $0 : nil } }
        guard let archive = asset(archiveName) else { return nil }
        return ReleaseInfo(
            version: version, tag: tag, title: "SinMdReader \(version)", notes: "",
            pageURL: page, archiveURL: archive, archiveSize: 0,
            checksumURL: asset(archiveName + ".sha256"), signatureURL: asset(UpdateSignature.fileName)
        )
    }

    private struct Release: Decodable {
        let tag_name: String
        let name: String?
        let body: String?
        let html_url: String
        let draft: Bool?
        let assets: [Asset]
    }

    private struct Asset: Decodable {
        let name: String
        let browser_download_url: String
        let size: Int64?
    }

    static func parse(_ data: Data) throws -> ReleaseInfo {
        guard let r = try? JSONDecoder().decode(Release.self, from: data),
              let page = URL(string: r.html_url) else { throw ReleaseFeedError.invalidResponse }
        guard r.draft != true else { throw ReleaseFeedError.invalidResponse }
        guard let version = AppVersion(r.tag_name) else { throw ReleaseFeedError.badVersion(r.tag_name) }
        func asset(_ name: String) -> URL? {
            r.assets.first { $0.name == name }
                .flatMap { URL(string: $0.browser_download_url) }
                .flatMap { isTrustedDownload($0) ? $0 : nil }
        }
        guard let zipURL = asset(archiveName) else { throw ReleaseFeedError.noArchive }
        let size = r.assets.first { $0.name == archiveName }?.size ?? 0
        let title = (r.name?.isEmpty == false) ? r.name! : "SinMdReader \(version)"
        return ReleaseInfo(
            version: version, tag: r.tag_name, title: title, notes: r.body ?? "",
            pageURL: page, archiveURL: zipURL, archiveSize: size,
            checksumURL: asset(archiveName + ".sha256"), signatureURL: asset(UpdateSignature.fileName)
        )
    }

    /// Скачиваем только по HTTPS с github.com и только файлы релизов этого репозитория.
    static func isTrustedDownload(_ url: URL) -> Bool {
        guard url.scheme == "https", url.host == "github.com" else { return false }
        let parts = url.path.split(separator: "/").map(String.init)
        return parts.count == 6 && isOurs(parts) && parts[2] == "releases" && parts[3] == "download"
            && !parts.contains("..")
    }
}

enum UpdateVerifier {
    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Хэш из строки формата `shasum`: `<64 hex>  SinMdReader.zip`.
    static func parseChecksum(_ text: String) -> String? {
        guard let token = text.split(whereSeparator: { $0.isWhitespace }).first else { return nil }
        let hex = token.lowercased()
        guard hex.count == 64, hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        return hex
    }
}

/// Подпись архива обновления офлайн-ключом Ed25519.
///
/// Подпись кода у приложения ad hoc: сертификата, который можно закрепить, нет. Поэтому
/// доверие держится на этой подписи: закрытый ключ хранится вне GitHub, архив подписывается
/// после сборки (`scripts/sign-release.sh`). Взлом аккаунта или токена CI не даёт выпустить
/// обновление, которое примет приложение.
///
/// Ключей может быть несколько: при смене ключа выходит переходная версия с двумя.
enum UpdateSignature {
    /// Ed25519, 32 байта открытого ключа в base64.
    static let publicKeys: [String] = [
        "yETqPhu/DvF0WMBf5CXD26Uk+bcU5yBZ1EWp8pVkp5o=",
    ]

    static let fileName = ReleaseFeed.archiveName + ".sig"
    /// Предел размера архива: проверка подписи читает его целиком.
    static let maxArchiveBytes: Int64 = 100 * 1024 * 1024
    static let maxSignatureBytes = 1024

    static var trustedKeys: [Curve25519.Signing.PublicKey] {
        publicKeys
            .compactMap { Data(base64Encoded: $0) }
            .compactMap { try? Curve25519.Signing.PublicKey(rawRepresentation: $0) }
    }

    /// Подпись из файла `.sig`: 64 байта в base64, пробелы и переводы строк по краям допустимы.
    static func parse(_ text: String) -> Data? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = Data(base64Encoded: trimmed), data.count == 64 else { return nil }
        return data
    }

    static func isValid(signature: Data, for archive: Data, keys: [Curve25519.Signing.PublicKey] = trustedKeys) -> Bool {
        keys.contains { $0.isValidSignature(signature, for: archive) }
    }

    static func isValid(signature: Data, forArchiveAt url: URL) throws -> Bool {
        isValid(signature: signature, for: try Data(contentsOf: url, options: .mappedIfSafe))
    }
}
