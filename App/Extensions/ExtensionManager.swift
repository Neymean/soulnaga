import Foundation
import Observation

/// Установка, обновление и удаление расширений.
/// Установленные лежат в Application Support/Extensions/<id>/{manifest.json, source.js}.
@Observable
final class ExtensionManager {
    static let shared = ExtensionManager()

    private(set) var installed: [ExtensionManifest] = []
    private(set) var available: [AvailableExtension] = []
    private(set) var repositories: [String] = []
    private(set) var repositoryErrors: [String: String] = [:]
    private(set) var isRefreshing = false

    @ObservationIgnored let directory: URL
    @ObservationIgnored private let bundledIndexURL: URL?
    @ObservationIgnored private let defaults: UserDefaults

    private static let repositoriesKey = "extensions.repositories"
    private static let removedBundledKey = "extensions.removedBundled"

    convenience init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.init(
            directory: support.appendingPathComponent("Extensions", isDirectory: true),
            bundledIndexURL: Bundle.main.url(forResource: "index", withExtension: "json", subdirectory: "extensions")
        )
    }

    init(directory: URL, bundledIndexURL: URL?, defaults: UserDefaults = .standard) {
        self.directory = directory
        self.bundledIndexURL = bundledIndexURL
        self.defaults = defaults
        repositories = defaults.stringArray(forKey: Self.repositoriesKey) ?? []
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        installBundled()
        loadInstalled()
    }

    // MARK: - Установленные

    func scriptURL(for id: String) -> URL {
        directory.appendingPathComponent(id, isDirectory: true).appendingPathComponent("source.js")
    }

    func installedManifest(id: String) -> ExtensionManifest? {
        installed.first { $0.id == id }
    }

    func hasUpdate(_ item: AvailableExtension) -> Bool {
        guard let current = installedManifest(id: item.manifest.id) else { return false }
        return item.manifest.version > current.version
    }

    func loadInstalled() {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                                 options: [.skipsHiddenFiles])) ?? []
        installed = dirs
            .compactMap(Self.readManifest(in:))
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func readManifest(in dir: URL) -> ExtensionManifest? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")) else { return nil }
        return try? JSONDecoder().decode(ExtensionManifest.self, from: data)
    }

    /// Проверяет скрипт и сохраняет расширение.
    func install(_ manifest: ExtensionManifest, script: Data) throws {
        guard manifest.isValidID else {
            throw ScriptError.evaluation("некорректный id расширения «\(manifest.id)»")
        }
        let source = String(decoding: script, as: UTF8.self)
        // Скрипт должен загружаться и объявлять source — иначе не ставим.
        _ = try JSRuntime(name: manifest.id, script: source, transport: URLSessionTransport())

        try write(manifest, script: script)
        var removed = Set(defaults.stringArray(forKey: Self.removedBundledKey) ?? [])
        if removed.remove(manifest.id) != nil {
            defaults.set(Array(removed), forKey: Self.removedBundledKey)
        }
        loadInstalled()
    }

    func install(_ item: AvailableExtension) async throws {
        var request = URLRequest(url: item.scriptURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let data = try await HTTPClient.shared.data(for: request)
        try install(item.manifest, script: data)
    }

    func uninstall(id: String) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(id, isDirectory: true))
        var removed = Set(defaults.stringArray(forKey: Self.removedBundledKey) ?? [])
        removed.insert(id)
        defaults.set(Array(removed), forKey: Self.removedBundledKey)
        loadInstalled()
    }

    private func write(_ manifest: ExtensionManifest, script: Data) throws {
        let fm = FileManager.default
        let dir = directory.appendingPathComponent(manifest.id, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try script.write(to: dir.appendingPathComponent("source.js"), options: .atomic)
        var stored = manifest
        stored.script = "source.js"
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(stored).write(to: dir.appendingPathComponent("manifest.json"), options: .atomic)
    }

    /// Расширения, вшитые в приложение (папка extensions/): ставятся и обновляются автоматически,
    /// если пользователь сам их не удалил.
    private func installBundled() {
        guard let indexURL = bundledIndexURL,
              let data = try? Data(contentsOf: indexURL),
              let index = try? JSONDecoder().decode(ExtensionRepository.self, from: data)
        else { return }

        let removed = Set(defaults.stringArray(forKey: Self.removedBundledKey) ?? [])
        let base = indexURL.deletingLastPathComponent()
        for manifest in index.extensions where !removed.contains(manifest.id) && manifest.isValidID {
            let current = Self.readManifest(in: directory.appendingPathComponent(manifest.id, isDirectory: true))
            guard (current?.version ?? -1) < manifest.version,
                  let script = try? Data(contentsOf: base.appendingPathComponent(manifest.script))
            else { continue }
            try? write(manifest, script: script)
        }
    }

    // MARK: - Репозитории

    /// Принимает ссылку на index.json или на папку с ним.
    static func normalizeRepositoryURL(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.lowercased().hasPrefix("http") { text = "https://" + text }
        if !text.lowercased().hasSuffix(".json") {
            text += text.hasSuffix("/") ? "index.json" : "/index.json"
        }
        guard let url = URL(string: text), url.scheme?.lowercased() == "https", url.host != nil else { return nil }
        return url
    }

    @discardableResult
    func addRepository(_ input: String) -> Bool {
        guard let url = Self.normalizeRepositoryURL(input) else { return false }
        let string = url.absoluteString
        if !repositories.contains(string) {
            repositories.append(string)
            defaults.set(repositories, forKey: Self.repositoriesKey)
        }
        return true
    }

    func removeRepository(_ string: String) {
        repositories.removeAll { $0 == string }
        defaults.set(repositories, forKey: Self.repositoriesKey)
        repositoryErrors[string] = nil
    }

    func refreshAvailable() async {
        isRefreshing = true
        var result: [AvailableExtension] = []
        var errors: [String: String] = [:]

        for repo in repositories {
            guard let url = URL(string: repo) else { continue }
            do {
                var request = URLRequest(url: url)
                request.cachePolicy = .reloadIgnoringLocalCacheData
                let data = try await HTTPClient.shared.data(for: request)
                let index = try JSONDecoder().decode(ExtensionRepository.self, from: data)
                for manifest in index.extensions where manifest.isValidID {
                    if let scriptURL = URL(string: manifest.script, relativeTo: url)?.absoluteURL {
                        result.append(AvailableExtension(manifest: manifest, scriptURL: scriptURL,
                                                         repositoryName: index.name))
                    }
                }
            } catch {
                errors[repo] = error.localizedDescription
            }
        }
        available = result
        repositoryErrors = errors
        isRefreshing = false
    }
}
