import Foundation
import CryptoKit

/// Проверки обновлений без сети: разбор ленты, версии, контрольные суммы, подпись Ed25519
/// и codesign собственного бандла тем же требованием, что и у нового.
enum UpdateChecks {
    static func run(_ expect: (Bool, String) -> Void) {
        let v = { (s: String) in AppVersion(s) }
        expect(v("v0.2.0")! > v("0.1.9")! && v("1.10")! > v("1.9")! && v("0.2")! == v("0.2.0")!
               && v("0.2.0-beta") == v("0.2.0") && v("abc") == nil && v("1..2") == nil,
               "обновления: сравнение версий")

        let hex = String(repeating: "ab", count: 32)
        expect(UpdateVerifier.parseChecksum("\(hex)  SinMdReader.zip\n") == hex
               && UpdateVerifier.parseChecksum("xyz  SinMdReader.zip") == nil,
               "обновления: разбор .sha256")

        let base = "https://github.com/claudesiniakov/SinMdReader/releases/download/v9.0.0/"
        func feed(_ zipURL: String, draft: Bool = false) -> Data {
            let json: [String: Any] = [
                "tag_name": "v9.0.0", "name": "v9.0.0", "body": "Что нового", "draft": draft,
                "html_url": "https://github.com/claudesiniakov/SinMdReader/releases/tag/v9.0.0",
                "assets": [
                    ["name": "SinMdReader.zip", "browser_download_url": zipURL, "size": 123],
                    ["name": "SinMdReader.zip.sha256", "browser_download_url": base + "SinMdReader.zip.sha256"],
                    ["name": "SinMdReader.zip.sig", "browser_download_url": base + "SinMdReader.zip.sig"],
                ],
            ]
            return try! JSONSerialization.data(withJSONObject: json)
        }
        let release = try? ReleaseFeed.parse(feed(base + "SinMdReader.zip"))
        expect(release?.version == v("9.0.0") && release?.archiveSize == 123
               && release?.signatureURL?.lastPathComponent == "SinMdReader.zip.sig"
               && release?.checksumURL != nil,
               "обновления: разбор ответа GitHub")
        let foreign = (try? ReleaseFeed.parse(feed("https://evil.example/SinMdReader.zip"))) == nil
        let draft = (try? ReleaseFeed.parse(feed(base + "SinMdReader.zip", draft: true))) == nil
        expect(foreign && draft, "обновления: чужой адрес архива и черновик отвергаются")

        let trusted = ReleaseFeed.isTrustedDownload
        expect(trusted(URL(string: base + "SinMdReader.zip")!)
               && !trusted(URL(string: "http://github.com/claudesiniakov/SinMdReader/releases/download/v1/SinMdReader.zip")!)
               && !trusted(URL(string: "https://github.com/someone/SinMdReader/releases/download/v1/SinMdReader.zip")!)
               && !trusted(URL(string: "https://github.com.evil.example/claudesiniakov/SinMdReader/releases/download/v1/x.zip")!),
               "обновления: скачивание только из релизов репозитория")
        expect(ReleaseFeed.tag(fromLocation: URL(string: "https://github.com/claudesiniakov/SinMdReader/releases/tag/v1.2.3")!) == "v1.2.3"
               && ReleaseFeed.tag(fromLocation: URL(string: "https://github.com/claudesiniakov/SinMdReader/releases")!) == nil,
               "обновления: тег из адреса страницы")

        expect(!UpdateSignature.publicKeys.isEmpty && UpdateSignature.trustedKeys.count == UpdateSignature.publicKeys.count,
               "обновления: встроенный открытый ключ читается")
        let key = Curve25519.Signing.PrivateKey()
        let archive = Data("архив обновления".utf8)
        let signature = try! key.signature(for: archive)
        var tampered = archive
        tampered[0] ^= 1
        let parsed = UpdateSignature.parse(" \(signature.base64EncodedString())\n")
        expect(parsed == signature
               && UpdateSignature.isValid(signature: signature, for: archive, keys: [key.publicKey])
               && !UpdateSignature.isValid(signature: signature, for: tampered, keys: [key.publicKey])
               && !UpdateSignature.isValid(signature: signature, for: archive)
               && UpdateSignature.parse("AAAA") == nil,
               "обновления: подпись Ed25519 — верная принимается, чужой ключ и правка архива отвергаются")

        let bundle = Bundle.main.bundleURL
        if bundle.pathExtension == "app" {
            let ok = (try? Updater.run("/usr/bin/codesign", ["--verify", "--strict", "--deep", "-R=\(Updater.codeRequirement)", bundle.path])) != nil
            let wrong = (try? Updater.run("/usr/bin/codesign", ["--verify", "--strict", "-R=identifier \"com.example.other\"", bundle.path])) == nil
            expect(ok && wrong, "обновления: codesign проверяет бандл и его идентификатор")
        }
    }
}
