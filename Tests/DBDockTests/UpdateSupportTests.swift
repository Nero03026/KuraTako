import Foundation
import XCTest
@testable import DBDock

final class UpdateSupportTests: XCTestCase {

    // MARK: - brew outdated parsing

    func testParsesOutdatedJSONSurroundedByBrewWarnings() throws {
        let output = """
        Warning: some formulae have been deprecated.
        {
          "formulae": [
            { "name": "postgresql@16", "installed_versions": ["16.4"], "current_version": "16.6_1", "pinned": false, "pinned_version": null },
            { "name": "mongodb/brew/mongodb-community", "installed_versions": ["8.0.3"], "current_version": "8.0.4", "pinned": true, "pinned_version": "8.0.3" }
          ],
          "casks": []
        }
        Error: some trailing noise
        """
        let list = try HomebrewOutdatedFormula.parse(brewOutput: output)
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list[0].shortName, "postgresql@16")
        XCTAssertEqual(list[0].displayCurrentVersion, "16.6")
        XCTAssertEqual(list[1].shortName, "mongodb-community")
        XCTAssertTrue(list[1].pinned)
    }

    // MARK: - latest-version labels

    func testParsesStableVersionsFromBrewInfo() {
        let output = """
        Warning: noise
        { "formulae": [
            { "name": "node", "full_name": "node", "versions": { "stable": "26.15.0", "head": "HEAD" } },
            { "name": "mongodb-community", "full_name": "mongodb/brew/mongodb-community", "versions": { "stable": "8.0.4" } },
            { "name": "headonly", "full_name": "headonly", "versions": { "stable": null } }
          ], "casks": [] }
        """
        let versions = HomebrewFormulaInfo.parseStableVersions(brewOutput: output)
        XCTAssertEqual(versions["node"], "26.15.0")
        XCTAssertEqual(versions["mongodb/brew/mongodb-community"], "8.0.4")
        XCTAssertNil(versions["headonly"])
        XCTAssertTrue(HomebrewFormulaInfo.parseStableVersions(brewOutput: "Error: No available formula").isEmpty)
    }

    func testLatestFormulaTitlesFollowHomebrewVersion() {
        let node = RuntimeFormulaSpec(.node, "node", "26.x", "", latest: .major)
        XCTAssertEqual(node.displayTitle(latestStable: "27.1.0"), "27.x (最新版)")
        XCTAssertEqual(node.displayTitle(latestStable: nil), "26.x (最新版)")
        XCTAssertEqual(node.displayTitle(latestStable: "garbage"), "26.x (最新版)")
        let php = RuntimeFormulaSpec(.php, "php", "8.6", "", lts: true, latest: .majorMinor)
        XCTAssertEqual(php.displayTitle(latestStable: "8.7.2_1"), "8.7 (最新版)")
        let pinned = RuntimeFormulaSpec(.node, "node@24", "24 LTS", "", lts: true)
        XCTAssertEqual(pinned.displayTitle(latestStable: "24.9.0"), "24 LTS")
    }

    func testRejectsNonJSONOutput() {
        XCTAssertThrowsError(try HomebrewOutdatedFormula.parse(brewOutput: "Error: No available formula"))
        XCTAssertThrowsError(try HomebrewOutdatedFormula.parse(brewOutput: "{ not json }"))
    }

    func testStripRevisionOnlyRemovesNumericSuffix() {
        XCTAssertEqual(HomebrewOutdatedFormula.stripRevision("1.92.0_1"), "1.92.0")
        XCTAssertEqual(HomebrewOutdatedFormula.stripRevision("8.4.3"), "8.4.3")
        XCTAssertEqual(HomebrewOutdatedFormula.stripRevision("2024_beta"), "2024_beta")
    }

    // MARK: - Update policy

    func testPatchUpdatesWithinSeriesAreAllowedEvenWithInstances() {
        let cases: [(DatabaseEngineType, String, String)] = [
            (.postgresql, "16.4", "16.6_1"), (.postgresql, "16.4", "16.10"),
            (.mysql, "8.4.3", "8.4.4"), (.mariadb, "11.4.2", "11.4.5"),
            (.mongodb, "8.0.3", "8.0.4"), (.postgresql, "9.6.1", "9.6.24"),
        ]
        for (engine, from, to) in cases {
            XCTAssertEqual(UpdatePolicy.evaluate(engine: engine, installed: from, latest: to, instancesUsing: 3), .allowed, "\(engine) \(from) → \(to)")
        }
    }

    func testSeriesChangesAreBlockedForVersionBoundDataWhenInstancesExist() {
        let cases: [(DatabaseEngineType, String, String)] = [
            (.postgresql, "16.4", "17.2"), (.mysql, "8.0.40", "8.4.3"), (.mysql, "8.4.3", "9.1.0"),
            (.mariadb, "10.11.9", "11.4.4"), (.mongodb, "7.0.14", "8.0.4"), (.postgresql, "9.5.25", "9.6.24"),
        ]
        for (engine, from, to) in cases {
            let decision = UpdatePolicy.evaluate(engine: engine, installed: from, latest: to, instancesUsing: 1)
            XCTAssertFalse(decision.isAllowed, "\(engine) \(from) → \(to) should be blocked")
            XCTAssertNotNil(decision.explanation)
            XCTAssertEqual(UpdatePolicy.evaluate(engine: engine, installed: from, latest: to, instancesUsing: 0), .allowed, "no instances → allowed")
        }
    }

    func testCacheEnginesMayCrossSeries() {
        for engine in [DatabaseEngineType.redis, .valkey, .memcached] {
            XCTAssertEqual(UpdatePolicy.evaluate(engine: engine, installed: "7.2.4", latest: "8.0.1", instancesUsing: 2), .allowed)
        }
    }

    func testPinnedFormulaeAreNeverUpgraded() {
        XCTAssertEqual(UpdatePolicy.evaluate(engine: .redis, installed: "7.2.4", latest: "7.2.5", pinned: true, instancesUsing: 0), .blockedPinned)
        XCTAssertEqual(UpdatePolicy.evaluateRuntime(pinned: true), .blockedPinned)
        XCTAssertEqual(UpdatePolicy.evaluateRuntime(pinned: false), .allowed)
    }

    func testRuntimeSeriesChangeDetection() {
        XCTAssertTrue(UpdatePolicy.runtimeChangesSeries(.node, installed: "24.8.0", latest: "26.15.0"))
        XCTAssertFalse(UpdatePolicy.runtimeChangesSeries(.node, installed: "24.8.0", latest: "24.11.1_1"))
        XCTAssertTrue(UpdatePolicy.runtimeChangesSeries(.php, installed: "8.3.37", latest: "8.4.2"))
        XCTAssertFalse(UpdatePolicy.runtimeChangesSeries(.php, installed: "8.3.37", latest: "8.3.38"))
    }

    // MARK: - Store wiring

    @MainActor
    func testStoreReportsUpdateDecisionsPerBinary() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dbdock-update-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = InstanceStore(customPaths: StoragePaths(customPath: tmp.path), autoBootstrap: false)

        let pg = InstalledBinary(
            id: "pg", engine: .postgresql, version: "16.4", source: .homebrew,
            rootDirectory: "/opt/homebrew/Cellar/postgresql@16/16.4",
            serverBinaryPath: "/opt/homebrew/Cellar/postgresql@16/16.4/bin/postgres",
            clientBinaryPath: nil, requiresRosetta: false, formulaName: "postgresql@16"
        )
        let mysql = InstalledBinary(
            id: "my", engine: .mysql, version: "8.4.3", source: .homebrew,
            rootDirectory: "/opt/homebrew/Cellar/mysql/8.4.3",
            serverBinaryPath: "/opt/homebrew/Cellar/mysql/8.4.3/bin/mysqld",
            clientBinaryPath: nil, requiresRosetta: false, formulaName: "mysql"
        )
        store.installedBinaries = [pg, mysql]
        store.outdatedFormulae = [
            "postgresql@16": HomebrewOutdatedFormula(name: "postgresql@16", installedVersions: ["16.4"], currentVersion: "16.6", pinned: false),
            "mysql": HomebrewOutdatedFormula(name: "mysql", installedVersions: ["8.4.3"], currentVersion: "9.1.0", pinned: false),
        ]

        // No instances yet: both upgrades are allowed.
        XCTAssertEqual(store.updateDecision(for: pg), .allowed)
        XCTAssertEqual(store.updateDecision(for: mysql), .allowed)
        XCTAssertEqual(store.availableUpdateCount, 2)

        _ = try store.createInstance(name: "pg", binary: pg, port: 15432, options: InstanceOptions())
        _ = try store.createInstance(name: "my", binary: mysql, port: 13306, options: InstanceOptions())

        XCTAssertEqual(store.updateDecision(for: pg), .allowed, "16.4 → 16.6 stays in series")
        XCTAssertFalse(store.updateDecision(for: mysql)?.isAllowed ?? true, "8.4 → 9.1 must be blocked while an instance uses it")
        XCTAssertTrue(store.runningInstances(using: pg).isEmpty)

        store.outdatedFormulae = [:]
        XCTAssertNil(store.updateDecision(for: pg))
        XCTAssertEqual(store.availableUpdateCount, 0)
    }
}
