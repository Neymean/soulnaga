import XCTest
@testable import SoulNaga

final class ExtensionManagerTests: XCTestCase {
    private var workDir: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUpWithError() throws {
        workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExtensionManagerTests-\(UUID().uuidString)", isDirectory: true)
        suiteName = "ExtensionManagerTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: workDir)
        defaults.removePersistentDomain(forName: suiteName)
    }

    private var bundledIndex: URL? {
        Bundle.main.url(forResource: "index", withExtension: "json", subdirectory: "extensions")
    }

    private func makeManager() -> ExtensionManager {
        ExtensionManager(directory: workDir.appendingPathComponent("Extensions"),
                         bundledIndexURL: bundledIndex, defaults: defaults)
    }

    func testBundledMangaDexIsInstalledOnFirstLaunch() throws {
        XCTAssertNotNil(bundledIndex, "extensions/index.json должен быть в бандле")
        let manager = makeManager()

        XCTAssertNotNil(manager.installedManifest(id: "mangadex"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: manager.scriptURL(for: "mangadex").path))
    }

    func testRemovedBundledExtensionStaysRemoved() {
        makeManager().uninstall(id: "mangadex")

        let relaunched = makeManager()
        XCTAssertNil(relaunched.installedManifest(id: "mangadex"))
    }

    func testInstallValidatesScript() {
        let manager = makeManager()
        let bad = Data("globalThis.source = {".utf8)
        XCTAssertThrowsError(try manager.install(TestFiles.manifest(id: "broken"), script: bad))
        XCTAssertNil(manager.installedManifest(id: "broken"))

        let good = Data("globalThis.source = { async browse() { return { items: [] }; } };".utf8)
        XCTAssertNoThrow(try manager.install(TestFiles.manifest(id: "good", version: 3), script: good))
        XCTAssertEqual(manager.installedManifest(id: "good")?.version, 3)
    }

    func testInstallRejectsUnsafeID() {
        let manager = makeManager()
        let script = Data("globalThis.source = {};".utf8)
        XCTAssertThrowsError(try manager.install(TestFiles.manifest(id: "../evil"), script: script))
    }

    func testUpdateDetection() throws {
        let manager = makeManager()
        let script = Data("globalThis.source = {};".utf8)
        try manager.install(TestFiles.manifest(id: "site", version: 1), script: script)

        let newer = AvailableExtension(manifest: TestFiles.manifest(id: "site", version: 2),
                                       scriptURL: URL(string: "https://example.org/site.js")!, repositoryName: "Repo")
        let same = AvailableExtension(manifest: TestFiles.manifest(id: "site", version: 1),
                                      scriptURL: URL(string: "https://example.org/site.js")!, repositoryName: "Repo")
        XCTAssertTrue(manager.hasUpdate(newer))
        XCTAssertFalse(manager.hasUpdate(same))
    }

    func testRepositoryURLNormalization() {
        XCTAssertEqual(ExtensionManager.normalizeRepositoryURL("example.org/repo")?.absoluteString,
                       "https://example.org/repo/index.json")
        XCTAssertEqual(ExtensionManager.normalizeRepositoryURL(" https://example.org/r/index.json ")?.absoluteString,
                       "https://example.org/r/index.json")
        XCTAssertNil(ExtensionManager.normalizeRepositoryURL("http://insecure.org/index.json"))
        XCTAssertNil(ExtensionManager.normalizeRepositoryURL(""))
    }

    func testAddRepositoryPersistsWithoutDuplicates() {
        let manager = makeManager()
        XCTAssertTrue(manager.addRepository("example.org/repo"))
        XCTAssertTrue(manager.addRepository("https://example.org/repo/index.json"))
        XCTAssertFalse(manager.addRepository("   "))
        XCTAssertEqual(makeManager().repositories, ["https://example.org/repo/index.json"])
    }
}
