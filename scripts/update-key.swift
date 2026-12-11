// Ключ офлайн-подписи обновлений SinMdReader (Ed25519 через CryptoKit).
//
//   swift scripts/update-key.swift generate <ключ>         создать ключ (файл 0600), напечатать открытый
//   swift scripts/update-key.swift public <ключ>           открытый ключ в base64 — для UpdateSignature.publicKeys
//   swift scripts/update-key.swift sign <ключ> <файл>      подпись файла в base64 (сразу проверяется)
//
// Файл ключа — 32 байта закрытого ключа в base64. Он не должен попадать на GitHub:
// подпись — второй замок, независимый от аккаунта и токенов CI.
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func loadKey(_ path: String) -> Curve25519.Signing.PrivateKey {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8),
          let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw)
    else { fail("Не удалось прочитать ключ \(path)") }
    return key
}

let args = CommandLine.arguments.dropFirst().map { $0 }
switch (args.first, args.count) {
case ("generate", 2):
    let path = args[1]
    let url = URL(fileURLWithPath: path)
    guard !FileManager.default.fileExists(atPath: path) else { fail("Ключ \(path) уже есть — не перезаписываю") }
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700]
    )
    let key = Curve25519.Signing.PrivateKey()
    guard FileManager.default.createFile(
        atPath: path, contents: Data((key.rawRepresentation.base64EncodedString() + "\n").utf8),
        attributes: [.posixPermissions: 0o600]
    ) else { fail("Не удалось записать \(path)") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case ("public", 2):
    print(loadKey(args[1]).publicKey.rawRepresentation.base64EncodedString())
case ("sign", 3):
    let key = loadKey(args[1])
    guard let data = FileManager.default.contents(atPath: args[2]) else { fail("Нет файла \(args[2])") }
    let signature = try key.signature(for: data)
    guard key.publicKey.isValidSignature(signature, for: data) else { fail("Подпись не прошла проверку") }
    print(signature.base64EncodedString())
default:
    fail("Использование: update-key.swift generate|public <ключ> | sign <ключ> <файл>")
}
