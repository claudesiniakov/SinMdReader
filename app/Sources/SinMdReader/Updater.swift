import SwiftUI
import AppKit

struct UpdateError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Проверка, загрузка и установка обновлений из GitHub Releases.
/// Ничего не скачивается и не устанавливается без нажатия «Обновить».
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(ReleaseInfo)
        case downloading(ReleaseInfo, Int)
        case installing(ReleaseInfo)
        case failed(String, ReleaseInfo?)
    }

    @Published private(set) var state: State = .idle
    @Published var showSheet = false
    @Published var autoCheck: Bool {
        didSet { UserDefaults.standard.set(autoCheck, forKey: Keys.autoCheck) }
    }

    /// Спрашивает о несохранённых правках; false — пользователь отменил обновление.
    var confirmQuit: () -> Bool = { true }

    private var lastCheck = UserDefaults.standard.object(forKey: Keys.lastCheck) as? Date
    private var installTask: Task<Void, Never>?

    private enum Keys {
        static let autoCheck = "autoCheckUpdates"
        static let lastCheck = "lastUpdateCheck"
    }

    /// Подпись кода ad hoc, сертификат не закрепить: codesign проверяет целостность и что это
    /// именно наше приложение, а подлинность архива держится на офлайн-подписи Ed25519.
    nonisolated static let bundleID = "com.claudesiniakov.sinmdreader"
    nonisolated static let codeRequirement = "identifier \"\(bundleID)\""

    let currentVersion: AppVersion?
    let currentVersionString: String

    private init() {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        currentVersion = short.flatMap(AppVersion.init)
        currentVersionString = short ?? "dev"
        autoCheck = UserDefaults.standard.object(forKey: Keys.autoCheck) as? Bool ?? true
    }

    // MARK: - Состояние для интерфейса

    var offered: ReleaseInfo? {
        switch state {
        case let .available(r), let .downloading(r, _), let .installing(r), let .failed(_, .some(r)): return r
        default: return nil
        }
    }

    var isBusy: Bool {
        switch state {
        case .checking, .downloading, .installing: return true
        default: return false
        }
    }

    /// Строка в строке состояния окна; nil — показывать нечего.
    var badge: String? {
        switch state {
        case let .available(r): return L10n.text("Доступна версия \(r.version)")
        case let .downloading(r, percent): return L10n.text("Загрузка \(r.version)… \(percent) %")
        case .installing: return L10n.text("Перезапуск…")
        case .failed(_, .some): return L10n.text("Обновление не удалось")
        default: return nil
        }
    }

    var failure: String? {
        if case let .failed(message, _) = state { return message }
        return nil
    }

    // MARK: - Проверка

    /// Автоматическая проверка: при запуске и затем не чаще раза в сутки.
    func checkIfDue() async {
        guard autoCheck, currentVersion != nil else { return }
        if let last = lastCheck, Date().timeIntervalSince(last) < 24 * 3600 { return }
        await check(userInitiated: false)
    }

    func checkFromMenu() {
        Task { await check(userInitiated: true) }
    }

    func check(userInitiated: Bool) async {
        if isBusy { return }
        let previous = state
        state = .checking
        do {
            let release = try await fetchLatest()
            lastCheck = Date()
            UserDefaults.standard.set(lastCheck, forKey: Keys.lastCheck)
            guard let release, currentVersion.map({ release.version > $0 }) ?? true else {
                state = .upToDate
                if userInitiated { inform(L10n.text("Установлена последняя версия"), L10n.text("SinMdReader \(currentVersionString) — актуальная версия.")) }
                return
            }
            state = .available(release)
            if userInitiated { showSheet = true }
        } catch {
            // Фоновая проверка ошибок не показывает — только ручная.
            if userInitiated {
                state = .failed(error.localizedDescription, nil)
                inform(L10n.text("Не удалось проверить обновления"), error.localizedDescription)
            } else {
                state = previous == .checking ? .idle : previous
            }
        }
    }

    /// Последний опубликованный релиз; nil — релизов ещё нет.
    private func fetchLatest() async throws -> ReleaseInfo? {
        var request = URLRequest(url: ReleaseFeed.latestURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        let (data, response) = try await UpdateNetwork.session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200:
            do { return try ReleaseFeed.parse(data) }
            catch ReleaseFeedError.invalidResponse { return try await latestFromPage(rateLimited: false) }
        case 404:
            return nil
        case 403, 429:
            return try await latestFromPage(rateLimited: true)
        default:
            throw ReleaseFeedError.invalidResponse
        }
    }

    /// Запасной путь без API: страница `/releases/latest` перенаправляет на тег.
    private func latestFromPage(rateLimited: Bool) async throws -> ReleaseInfo {
        var request = URLRequest(url: ReleaseFeed.latestPageURL)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 20
        let (_, response) = try await UpdateNetwork.session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let url = response.url, let tag = ReleaseFeed.tag(fromLocation: url) else {
            throw rateLimited ? ReleaseFeedError.rateLimited : ReleaseFeedError.invalidResponse
        }
        guard let release = ReleaseFeed.fallback(tag: tag) else { throw ReleaseFeedError.badVersion(tag) }
        return release
    }

    private func inform(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }

    // MARK: - Установка

    /// Настоящее расположение бандла. Приложение из карантина (например, прямо из «Загрузок»)
    /// система запускает из временной копии только для чтения (App Translocation).
    static let installURL: URL = {
        let running = Bundle.main.bundleURL
        guard running.path.contains("/AppTranslocation/") else { return running }
        typealias Resolver = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?
        guard let security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
              let symbol = dlsym(security, "SecTranslocateCreateOriginalPathForURL") else { return running }
        let resolve = unsafeBitCast(symbol, to: Resolver.self)
        guard let original = resolve(running as CFURL, nil)?.takeRetainedValue() else { return running }
        return original as URL
    }()

    /// Почему установка на месте невозможна; nil — можно устанавливать.
    var installBlocker: String? {
        let bundle = Self.installURL
        if bundle.pathExtension != "app" || currentVersion == nil {
            return L10n.text("Приложение запущено не из собранного SinMdReader.app")
        }
        if bundle.path.contains("/AppTranslocation/") {
            return L10n.text("Перенесите SinMdReader в «Программы» через Finder и запустите оттуда")
        }
        let folder = bundle.deletingLastPathComponent().path
        if !FileManager.default.isWritableFile(atPath: folder) {
            return L10n.text("Нет права записи в папку \(folder)")
        }
        return nil
    }

    func install() {
        guard let release = offered, installTask == nil, !isBusy else { return }
        if let blocker = installBlocker {
            UpdateLog.write(L10n.text("Установка невозможна: \(blocker); бандл \(Self.installURL.path)"))
            state = .failed(blocker, release)
            return
        }
        guard confirmQuit() else { return }
        installTask = Task {
            await install(release)
            installTask = nil
        }
    }

    /// SINMD_UPDATE_NOW=1: проверить и сразу установить, без окон — для проверки обновления целиком.
    func installLatestNow() async {
        await check(userInitiated: false)
        guard case .available = state else {
            UpdateLog.write(L10n.text("SINMD_UPDATE_NOW: устанавливать нечего, состояние \(state)"))
            NSLog("update: устанавливать нечего, состояние %@", "\(state)")
            return
        }
        install()
    }

    private func install(_ release: ReleaseInfo) async {
        UpdateLog.write(L10n.text("— Обновление \(currentVersionString) → \(release.version), бандл \(Self.installURL.path)"))
        state = .downloading(release, 0)
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("SinMdReader-update-\(UUID().uuidString)", isDirectory: true)
        do {
            // Только для владельца: здесь лежит распакованное приложение до замены.
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let archive = work.appendingPathComponent(ReleaseFeed.archiveName)

            let code = try await Self.download(release.archiveURL, to: archive) { [weak self] fraction in
                Task { @MainActor in self?.report(fraction, for: release) }
            }
            guard code == 200 else { throw UpdateError(L10n.text("Не удалось скачать обновление (HTTP \(code))")) }
            state = .downloading(release, 100)
            let size = (try? FileManager.default.attributesOfItem(atPath: archive.path)[.size] as? Int64) ?? 0
            guard size <= UpdateSignature.maxArchiveBytes else {
                throw UpdateError(L10n.text("Архив обновления слишком большой — установка отменена"))
            }
            if release.archiveSize > 0, size != release.archiveSize {
                throw UpdateError(L10n.text("Размер архива не совпал с релизом — установка отменена"))
            }

            guard let sumURL = release.checksumURL else {
                throw UpdateError(L10n.text("В релизе нет контрольной суммы — установка отменена"))
            }
            let (sumData, sumResponse) = try await UpdateNetwork.session.data(from: sumURL)
            guard (sumResponse as? HTTPURLResponse)?.statusCode == 200, sumData.count <= 1024,
                  let expected = UpdateVerifier.parseChecksum(String(decoding: sumData, as: UTF8.self)) else {
                throw UpdateError(L10n.text("Некорректная контрольная сумма в релизе"))
            }
            let actual = try await Self.background { try UpdateVerifier.sha256(of: archive) }
            guard actual == expected else {
                throw UpdateError(L10n.text("Контрольная сумма архива не совпала — установка отменена"))
            }

            // Офлайн-подпись проверяется до распаковки: чужой архив не попадает даже в ditto.
            guard let signatureURL = release.signatureURL else {
                throw UpdateError(L10n.text("В релизе нет подписи обновления — установка отменена"))
            }
            let (signatureData, signatureResponse) = try await UpdateNetwork.session.data(from: signatureURL)
            guard (signatureResponse as? HTTPURLResponse)?.statusCode == 200,
                  signatureData.count <= UpdateSignature.maxSignatureBytes,
                  let signature = UpdateSignature.parse(String(decoding: signatureData, as: UTF8.self)) else {
                throw UpdateError(L10n.text("Некорректная подпись обновления в релизе"))
            }
            let signed = try await Self.background { try UpdateSignature.isValid(signature: signature, forArchiveAt: archive) }
            guard signed else { throw UpdateError(L10n.text("Подпись архива не совпала — установка отменена")) }
            UpdateLog.write(L10n.text("Подпись архива подтверждена"))

            let newApp = try await Self.background { try Self.unpack(archive: archive, in: work) }
            try await Self.background { try Self.verify(newApp: newApp, expected: release.version) }

            state = .installing(release)
            try launchReplacement(newApp: newApp)
            try? await Task.sleep(nanoseconds: 300_000_000)
            UpdateLog.write(L10n.text("Завершение приложения для замены"))
            NSApp.terminate(nil)
            // Скрипт замены ждёт нашего PID: если штатный выход не сработал, завершаемся сами.
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            exit(0)
        } catch {
            UpdateLog.write(L10n.text("Ошибка: \(error.localizedDescription)"))
            NSLog("update: ошибка — %@", error.localizedDescription)
            try? FileManager.default.removeItem(at: work)
            state = .failed(error.localizedDescription + L10n.text("\nЖурнал: ~/Library/Logs/SinMdReader/update.log"), release)
        }
    }

    private func report(_ fraction: Double, for release: ReleaseInfo) {
        guard case .downloading = state else { return }
        state = .downloading(release, min(99, max(0, Int(fraction * 100))))
    }

    /// Загрузка с отчётом о ходе и пределом размера; возвращает код HTTP.
    nonisolated private static func download(
        _ url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> Int {
        final class Box: @unchecked Sendable {
            var observation: NSKeyValueObservation?
            var tooLarge = false
        }
        let box = Box()
        let limit = UpdateSignature.maxArchiveBytes
        return try await withCheckedThrowingContinuation { continuation in
            let task = UpdateNetwork.session.downloadTask(with: url) { location, response, error in
                box.observation = nil
                if box.tooLarge {
                    continuation.resume(throwing: UpdateError(L10n.text("Архив обновления слишком большой — установка отменена")))
                    return
                }
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let location else {
                    continuation.resume(throwing: UpdateError(L10n.text("Загрузка не вернула файл")))
                    return
                }
                do {
                    // Временный файл нужно забрать до выхода из обработчика.
                    try FileManager.default.moveItem(at: location, to: destination)
                    continuation.resume(returning: (response as? HTTPURLResponse)?.statusCode ?? 0)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
            box.observation = task.progress.observe(\.fractionCompleted) { [weak task] value, _ in
                if value.totalUnitCount > limit || value.completedUnitCount > limit {
                    box.tooLarge = true
                    task?.cancel()
                    return
                }
                progress(value.fractionCompleted)
            }
            task.resume()
        }
    }

    /// Блокирующая работа — на очереди GCD, не в пуле Swift Concurrency.
    nonisolated private static func background<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try work() })
            }
        }
    }

    nonisolated private static func unpack(archive: URL, in work: URL) throws -> URL {
        let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
        try run("/usr/bin/ditto", ["-x", "-k", archive.path, unpacked.path])
        let items = (try? FileManager.default.contentsOfDirectory(atPath: unpacked.path)) ?? []
        let newApp = unpacked.appendingPathComponent("SinMdReader.app")
        guard items == ["SinMdReader.app"], FileManager.default.fileExists(atPath: newApp.path) else {
            throw UpdateError(L10n.text("В архиве должно быть только приложение SinMdReader.app"))
        }
        return newApp
    }

    nonisolated static func verify(newApp: URL, expected: AppVersion) throws {
        guard let info = NSDictionary(contentsOf: newApp.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == bundleID else {
            throw UpdateError(L10n.text("Архив содержит другое приложение"))
        }
        let version = (info["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init)
        guard version == expected else {
            throw UpdateError(L10n.text("Версия в архиве (\(version?.description ?? "?")) не совпадает с релизом \(expected)"))
        }
        try run("/usr/bin/codesign", ["--verify", "--strict", "--deep", "-R=\(codeRequirement)", newApp.path])
        _ = try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newApp.path])
    }

    /// Запуск внешней утилиты с тайм-аутом.
    @discardableResult
    nonisolated static func run(_ tool: String, _ args: [String], timeout: TimeInterval = 60) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        try p.run()
        let name = (tool as NSString).lastPathComponent
        if done.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            throw UpdateError(L10n.text("\(name) не ответил за \(Int(timeout)) с"))
        }
        UpdateLog.write(L10n.text("\(name) → код \(p.terminationStatus)"))
        guard p.terminationStatus == 0 else { throw UpdateError(L10n.text("\(name) завершился с кодом \(p.terminationStatus)")) }
        return p.terminationStatus
    }

    private static func launchMarker(_ token: UUID) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("SinMdReader-started-" + token.uuidString)
    }

    /// Новая версия подтверждает запуск, когда цикл событий уже крутится после создания окон;
    /// без подтверждения скрипт замены возвращает прежнюю версию.
    static func confirmUpdatedLaunch() {
        guard let value = ProcessInfo.processInfo.environment["SINMD_UPDATE_TOKEN"],
              let token = UUID(uuidString: value) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            FileManager.default.createFile(atPath: launchMarker(token).path, contents: Data())
            UpdateLog.write(L10n.text("Новая версия запустилась"))
        }
    }

    /// Скрипт ждёт выхода приложения (не дольше 30 с), меняет бандл с откатом при ошибке
    /// и запускает новую версию. Весь вывод — в журнал обновлений.
    private func launchReplacement(newApp: URL) throws {
        let script = """
        #!/bin/sh
        PID="$1"; OLD="$2"; NEW="$3"; LOG="$4"; TOKEN="$5"; MARKER="$6"; REQ="$7"
        exec >>"$LOG" 2>&1
        trap '' HUP
        echo "$(date '+%F %T') скрипт: жду выхода PID $PID"
        i=0
        while kill -0 "$PID" 2>/dev/null; do
          i=$((i+1))
          if [ $i -gt 150 ]; then echo "приложение не вышло за 30 с — завершаю"; kill -9 "$PID"; sleep 1; fi
          sleep 0.2
        done
        # Отдельная папка на том же томе: переименование старого бандла атомарно.
        STORE=$(mktemp -d "$OLD.rollback.XXXXXX") || { open "$OLD"; exit 1; }
        BACKUP="$STORE/SinMdReader.app"
        mv "$OLD" "$BACKUP" || { rmdir "$STORE"; open "$OLD"; exit 1; }
        # Ещё одна проверка подписи прямо перед копированием: файл мог измениться после проверки в приложении.
        /usr/bin/codesign --verify --strict --deep -R="$REQ" "$NEW" || { echo "подпись не сошлась — отмена"; mv "$BACKUP" "$OLD" && rmdir "$STORE" && open "$OLD"; exit 1; }
        if ditto "$NEW" "$OLD"; then
          SINMD_UPDATE_TOKEN="$TOKEN" "$OLD/Contents/MacOS/SinMdReader" &
          CHILD=$!
          i=0
          while kill -0 "$CHILD" 2>/dev/null && [ "$i" -lt 150 ]; do
            if [ -f "$MARKER" ]; then
              echo "$(date '+%F %T') новая версия подтвердила запуск"
              rm -rf "$STORE" "$MARKER" "$(dirname "$(dirname "$NEW")")"
              exit 0
            fi
            sleep 0.2
            i=$((i+1))
          done
          kill -KILL "$CHILD" 2>/dev/null || true
          wait "$CHILD" 2>/dev/null || true
        fi
        echo "Новая версия не подтвердила запуск, восстанавливаю прежнюю"
        rm -rf "$OLD"
        mv "$BACKUP" "$OLD" && rmdir "$STORE" && open "$OLD"
        """
        let scriptURL = newApp.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("install.sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        let token = UUID()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [scriptURL.path, String(ProcessInfo.processInfo.processIdentifier),
                       Self.installURL.path, newApp.path, UpdateLog.url.path, token.uuidString,
                       Self.launchMarker(token).path, Self.codeRequirement]
        // Отладочные переключатели (самопроверка, немедленное обновление) новой версии не передаются.
        p.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("SINMD_") }
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        UpdateLog.write(L10n.text("Скрипт замены запущен, PID \(p.processIdentifier)"))
    }
}

/// Сетевая сессия обновлений — вне главного актора, ею пользуется фоновая загрузка.
enum UpdateNetwork {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        config.httpAdditionalHeaders = ["User-Agent": "SinMdReader-Updater"]
        return URLSession(configuration: config)
    }()
}

/// Журнал обновлений: ~/Library/Logs/SinMdReader/update.log
enum UpdateLog {
    static var url: URL {
        let dir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/SinMdReader", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("update.log")
    }

    static func write(_ line: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let data = Data("\(stamp) \(line)\n".utf8)
        let url = url
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}

/// Окно с предложением обновиться: заметки к релизу, ход загрузки, ошибка.
struct UpdateSheet: View {
    @ObservedObject var updater: Updater
    @Environment(\.dismiss) private var dismiss

    private var notes: AttributedString {
        let text = updater.offered?.notes ?? ""
        return (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let release = updater.offered {
                Text(L10n.text("Доступна версия \(release.version.description)")).font(.title3.weight(.semibold))
                Text(L10n.text("Установлена \(updater.currentVersionString). Обновление проверяется по контрольной сумме и офлайн-подписи, после установки приложение перезапустится."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    Text(release.notes.isEmpty ? AttributedString(L10n.text("Заметки к выпуску — на странице релиза.")) : notes)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(minHeight: 120, maxHeight: 260)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))

                switch updater.state {
                case let .downloading(_, percent):
                    ProgressView(value: Double(percent), total: 100) { Text(L10n.text("Загрузка… \(percent) %")) }
                case .installing:
                    ProgressView { Text(L10n.text("Перезапуск…")) }
                default:
                    EmptyView()
                }
                if let failure = updater.failure {
                    Text(failure).font(.callout).foregroundStyle(.red).textSelection(.enabled)
                } else if let blocker = updater.installBlocker {
                    Text(blocker).font(.callout).foregroundStyle(.orange)
                }

                HStack {
                    Button(L10n.text("Страница релиза")) { NSWorkspace.shared.open(release.pageURL) }
                    Spacer()
                    Button(L10n.text("Позже")) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .disabled(updater.isBusy)
                    Button(updater.failure == nil ? L10n.text("Обновить и перезапустить") : L10n.text("Повторить")) { updater.install() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(updater.isBusy || updater.installBlocker != nil)
                }
            } else {
                Text(L10n.text("Обновлений нет"))
                Button(L10n.text("Закрыть")) { dismiss() }
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
