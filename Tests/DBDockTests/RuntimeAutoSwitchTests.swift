import Foundation
import XCTest
@testable import DBDock

/// Covers the per-project PHP / Node.js switching hook: `~/.zshrc` registration and the zsh version resolution itself,
/// exercised against a fake Homebrew `opt/` + `Cellar/` tree.
final class RuntimeAutoSwitchTests: XCTestCase {
    private var tmp: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        tmp = fm.temporaryDirectory.appendingPathComponent("kuratako-autoswitch-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: tmp) }

    // MARK: - ~/.zshrc registration

    func testZshrcAppendixIsIdempotentAndKeepsExistingContent() {
        for original in ["", "export PATH=\"$HOME/bin:$PATH\"", "alias ll='ls -l'\n", "# 中文註解\nsetopt autocd\n\n"] {
            guard let appendix = RuntimeAutoSwitch.zshrcAppendix(forExisting: original) else { return XCTFail("expected an appendix for \(original.debugDescription)") }
            let updated = original + appendix
            XCTAssertTrue(updated.hasPrefix(original))
            XCTAssertTrue(updated.hasSuffix(RuntimeAutoSwitch.zshrcBlock))
            XCTAssertEqual(updated.components(separatedBy: RuntimeAutoSwitch.beginMarker).count, 2)
            XCTAssertNil(RuntimeAutoSwitch.zshrcAppendix(forExisting: updated), "second pass must not add the block again")
            if !original.isEmpty { XCTAssertTrue(updated.contains(original.hasSuffix("\n") ? original + "\n" + RuntimeAutoSwitch.beginMarker : original + "\n\n" + RuntimeAutoSwitch.beginMarker)) }
        }
    }

    func testInstallWritesScriptAndRegistersOnce() throws {
        let zshrc = tmp.appendingPathComponent(".zshrc")
        try "export EDITOR=vim\n".write(to: zshrc, atomically: true, encoding: .utf8)

        XCTAssertEqual(RuntimeAutoSwitch.install(home: tmp), .active)
        let first = try String(contentsOf: zshrc, encoding: .utf8)
        XCTAssertTrue(first.hasPrefix("export EDITOR=vim\n"))
        XCTAssertTrue(first.contains(RuntimeAutoSwitch.beginMarker))
        XCTAssertEqual(try String(contentsOf: RuntimeAutoSwitch.scriptURL(home: tmp), encoding: .utf8), RuntimeAutoSwitch.script)

        XCTAssertEqual(RuntimeAutoSwitch.install(home: tmp), .active)
        XCTAssertEqual(try String(contentsOf: zshrc, encoding: .utf8), first, "re-running must not touch ~/.zshrc")
    }

    func testInstallCreatesMissingZshrc() throws {
        XCTAssertEqual(RuntimeAutoSwitch.install(home: tmp), .active)
        XCTAssertEqual(try String(contentsOf: tmp.appendingPathComponent(".zshrc"), encoding: .utf8), RuntimeAutoSwitch.zshrcBlock)
    }

    func testInstallFollowsSymlinkedZshrc() throws {
        let dotfiles = tmp.appendingPathComponent("dotfiles", isDirectory: true)
        try fm.createDirectory(at: dotfiles, withIntermediateDirectories: true)
        let real = dotfiles.appendingPathComponent("zshrc")
        try "setopt autocd\n".write(to: real, atomically: true, encoding: .utf8)
        let link = tmp.appendingPathComponent(".zshrc")
        try fm.createSymbolicLink(at: link, withDestinationURL: real)

        XCTAssertEqual(RuntimeAutoSwitch.install(home: tmp), .active)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: link.path), real.path, "the symlink itself must survive")
        XCTAssertTrue(try String(contentsOf: real, encoding: .utf8).contains(RuntimeAutoSwitch.beginMarker))
    }

    func testBlockRemovedByUserIsNotReAddedUnlessForced() throws {
        let zshrc = tmp.appendingPathComponent(".zshrc")
        try "setopt autocd\n".write(to: zshrc, atomically: true, encoding: .utf8)
        XCTAssertEqual(RuntimeAutoSwitch.install(home: tmp), .active)

        try "setopt autocd\n".write(to: zshrc, atomically: true, encoding: .utf8)   // user deletes the block
        XCTAssertEqual(RuntimeAutoSwitch.install(home: tmp), .removedByUser)
        XCTAssertEqual(try String(contentsOf: zshrc, encoding: .utf8), "setopt autocd\n")

        XCTAssertEqual(RuntimeAutoSwitch.install(home: tmp, force: true), .active)
        XCTAssertTrue(try String(contentsOf: zshrc, encoding: .utf8).contains(RuntimeAutoSwitch.beginMarker))
    }

    // MARK: - zsh hook: version resolution

    private struct Case {
        let file: String, content: String, node: String, php: String, message: String?
        init(_ file: String, _ content: String, node: String = "default", php: String = "default", message: String? = nil) {
            self.file = file; self.content = content; self.node = node; self.php = php; self.message = message
        }
    }

    func testNodeVersionResolution() throws {
        try runCases([
            Case(".nvmrc", "20", node: "20.19.5"),
            Case(".nvmrc", "v22.3.0\n", node: "22.20.0", message: "改用已安裝的 22.20.0"),
            Case(".nvmrc", "20.19.5", node: "20.19.5"),
            Case(".nvmrc", "22.x", node: "22.20.0"),
            Case(".nvmrc", "lts/jod", node: "22.20.0"),
            Case(".nvmrc", "lts/*", node: "26.15.0"),
            Case(".nvmrc", "node", node: "26.15.0"),
            Case(".nvmrc", "18", message: "尚未安裝符合的版本"),
            Case(".nvmrc", "lts/nonexistent", message: "無法解析"),
            Case(".node-version", "# pinned\r\n\r\n24.1\r\n", node: "24.9.1"),
            Case("package.json", #"{"name":"x","engines":{"npm":">=9","node":">=20 <25"}}"#, node: "24.9.1"),
            Case("package.json", "{\n  \"engines\": {\n    \"node\": \"^22 || ^20\"\n  }\n}", node: "22.20.0"),
            Case("package.json", #"{"engines":{"node":"18 - 20"}}"#, node: "20.19.5"),
            Case("package.json", #"{"engines":{"node":"~22.20.0"}}"#, node: "22.20.0"),
            Case("package.json", #"{"engines":{"node":">20.19.5 <24"}}"#, node: "22.20.0"),
            Case("package.json", #"{"engines":{"node":">=27"}}"#, message: "尚未安裝符合的版本"),
            Case("package.json", #"{"name":"no-engines","dependencies":{"node":"1.0.0"}}"#),
        ])
    }

    func testPHPVersionResolution() throws {
        try runCases([
            Case(".php-version", "8.3", php: "8.3.37"),
            Case(".php-version", "php@8.4", php: "8.4.28"),
            Case(".php-version", "8.3.12", php: "8.3.37", message: "改用已安裝的 8.3.37"),
            Case(".php-version", "8.6", php: "8.6.0"),
            Case(".php-version", "8.2", message: "尚未安裝符合的版本"),
            Case("composer.json", #"{"require":{"php":"^8.2","ext-json":"*"},"require-dev":{"php":"^7"}}"#, php: "8.6.0"),
            Case("composer.json", #"{"require":{"php":"~8.3.0"}}"#, php: "8.3.37"),
            Case("composer.json", #"{"require":{"php":"~8.3"}}"#, php: "8.6.0"),
            Case("composer.json", #"{"require":{"php":">=8.1 <8.5"}}"#, php: "8.4.28"),
            Case("composer.json", #"{"require":{"php":">=8.1,<8.4"}}"#, php: "8.3.37"),
            Case("composer.json", #"{"require":{"php":"8.4.*|8.3.*"}}"#, php: "8.4.28"),
            Case("composer.json", #"{"config":{"platform":{"php":"8.3.0"}},"require":{"php":"^8.4"}}"#, php: "8.3.37"),
            Case("composer.json", #"{"require":{"php":"^7.4"}}"#, message: "尚未安裝符合的版本"),
            Case("composer.json", #"{"require":{"laravel/framework":"^11.0"}}"#),
        ])
    }

    func testNearestDirectoryWinsAndLeavingRestoresDefault() throws {
        let env = try makeFixture()
        let outer = env.projects.appendingPathComponent("outer", isDirectory: true)
        let inner = outer.appendingPathComponent("packages/app", isDirectory: true)
        try fm.createDirectory(at: inner.appendingPathComponent("src", isDirectory: true), withIntermediateDirectories: true)
        try "20\n".write(to: outer.appendingPathComponent(".nvmrc"), atomically: true, encoding: .utf8)
        try "8.3\n".write(to: outer.appendingPathComponent(".php-version"), atomically: true, encoding: .utf8)
        try "24\n".write(to: inner.appendingPathComponent(".node-version"), atomically: true, encoding: .utf8)

        let out = try runZsh(env, """
        cd \(SafeFormat.shellQuote(outer.path)); print -r -- "outer $(node) $(php)"
        cd \(SafeFormat.shellQuote(inner.path))/src; print -r -- "inner $(node) $(php)"
        cd \(SafeFormat.shellQuote(outer.path)); print -r -- "back $(node) $(php)"
        cd /; print -r -- "left $(node) $(php)"
        print -r -- "entries ${#path}"
        """).stdout
        XCTAssertEqual(out, ["outer 20.19.5 8.3.37", "inner 24.9.1 8.3.37", "back 20.19.5 8.3.37", "left default default", "entries 3"])
    }

    func testOptOutAndStartupDirectory() throws {
        let env = try makeFixture()
        let project = env.projects.appendingPathComponent("p", isDirectory: true)
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        try "22\n".write(to: project.appendingPathComponent(".nvmrc"), atomically: true, encoding: .utf8)

        // A shell that starts inside the project is switched without any `cd`.
        XCTAssertEqual(try runZsh(env, "print -r -- $(node)", cwd: project).stdout, ["22.20.0"])
        XCTAssertEqual(try runZsh(env, "print -r -- $(node)", cwd: project, extraEnv: ["KURATAKO_AUTO_SWITCH": "0"]).stdout, ["default"])
    }

    func testProjectFilesAreNeverExecuted() throws {
        let env = try makeFixture()
        let marker = tmp.appendingPathComponent("pwned")
        let payloads = ["$(touch \(marker.path))", "`touch \(marker.path)`", "a[$(touch \(marker.path))]", "20; touch \(marker.path)", "1 || x[`touch \(marker.path)`]", "\u{1B}[31m20"]
        for (i, payload) in payloads.enumerated() {
            let project = env.projects.appendingPathComponent("evil\(i)", isDirectory: true)
            try fm.createDirectory(at: project, withIntermediateDirectories: true)
            try payload.write(to: project.appendingPathComponent(".nvmrc"), atomically: true, encoding: .utf8)
            try payload.write(to: project.appendingPathComponent(".php-version"), atomically: true, encoding: .utf8)
            let json = String(data: try JSONSerialization.data(withJSONObject: ["require": ["php": payload]]), encoding: .utf8)!
            let nested = project.appendingPathComponent("api", isDirectory: true)
            try fm.createDirectory(at: nested, withIntermediateDirectories: true)
            try json.write(to: nested.appendingPathComponent("composer.json"), atomically: true, encoding: .utf8)

            let result = try runZsh(env, "cd \(SafeFormat.shellQuote(nested.path)); print -r -- \"$(node) $(php)\"")
            XCTAssertEqual(result.stdout, ["default default"], "payload \(payload.debugDescription)")
            XCTAssertFalse(result.stderr.contains("\u{1B}"), "untrusted text must not reach the terminal")
        }
        XCTAssertFalse(fm.fileExists(atPath: marker.path), "a project file was executed")
    }

    // MARK: - Fixture

    private struct Fixture { let optRoot: URL, defaultBin: URL, projects: URL, script: URL }

    /// Fake Homebrew layout: `opt/<formula>` → `../Cellar/<formula>/<version>`, each keg's binary prints its version.
    private func makeFixture() throws -> Fixture {
        let opt = tmp.appendingPathComponent("brew/opt", isDirectory: true), cellar = tmp.appendingPathComponent("brew/Cellar", isDirectory: true)
        let defaultBin = tmp.appendingPathComponent("default-bin", isDirectory: true), projects = tmp.appendingPathComponent("projects", isDirectory: true)
        for dir in [opt, cellar, defaultBin, projects] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }

        func executable(_ url: URL, printing text: String) throws {
            try "#!/bin/sh\necho \(text)\n".write(to: url, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        func keg(_ formula: String, _ kegVersion: String, tool: String, aliases: [String] = []) throws {
            let bin = cellar.appendingPathComponent("\(formula)/\(kegVersion)/bin", isDirectory: true)
            try fm.createDirectory(at: bin, withIntermediateDirectories: true)
            try executable(bin.appendingPathComponent(tool), printing: String(kegVersion.split(separator: "_")[0]))
            for name in [formula] + aliases {
                try fm.createSymbolicLink(atPath: opt.appendingPathComponent(name).path, withDestinationPath: "../Cellar/\(formula)/\(kegVersion)")
            }
        }
        try keg("node", "26.15.0", tool: "node", aliases: ["node@26"])
        try keg("node@24", "24.9.1", tool: "node")
        try keg("node@22", "22.20.0_1", tool: "node")
        try keg("node@20", "20.19.5", tool: "node")
        try keg("php", "8.6.0", tool: "php")
        try keg("php@8.4", "8.4.28", tool: "php")
        try keg("php@8.3", "8.3.37", tool: "php")
        try executable(defaultBin.appendingPathComponent("node"), printing: "default")
        try executable(defaultBin.appendingPathComponent("php"), printing: "default")

        let script = tmp.appendingPathComponent("auto-switch.zsh")
        try RuntimeAutoSwitch.script.write(to: script, atomically: true, encoding: .utf8)
        return Fixture(optRoot: opt, defaultBin: defaultBin, projects: projects, script: script)
    }

    private func runZsh(_ env: Fixture, _ body: String, cwd: URL? = nil, extraEnv: [String: String] = [:]) throws -> (stdout: [String], stderr: String) {
        let process = Process(), out = Pipe(), err = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-f", "-c", "source \(SafeFormat.shellQuote(env.script.path))\n\(body)"]
        process.environment = ["PATH": "\(env.defaultBin.path):/usr/bin:/bin", "KURATAKO_OPT_ROOTS": env.optRoot.path, "HOME": tmp.path, "LC_ALL": "en_US.UTF-8"].merging(extraEnv) { _, new in new }
        process.currentDirectoryURL = cwd ?? tmp
        process.standardOutput = out; process.standardError = err
        try process.run()
        let stdout = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let stderr = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, stderr)
        return (stdout.split(separator: "\n").map(String.init), stderr)
    }

    /// Each case gets its own project; the shell enters a nested subdirectory so the upward search is exercised too.
    private func runCases(_ cases: [Case], file: StaticString = #filePath, line: UInt = #line) throws {
        let env = try makeFixture()
        for (i, c) in cases.enumerated() {
            let project = env.projects.appendingPathComponent("case\(i)", isDirectory: true), deep = project.appendingPathComponent("src/deep", isDirectory: true)
            try fm.createDirectory(at: deep, withIntermediateDirectories: true)
            try c.content.write(to: project.appendingPathComponent(c.file), atomically: true, encoding: .utf8)
            let result = try runZsh(env, "cd \(SafeFormat.shellQuote(deep.path)); print -r -- \"$(node) $(php)\"")
            let label = "\(c.file): \(c.content.debugDescription)"
            XCTAssertEqual(result.stdout, ["\(c.node) \(c.php)"], label, file: file, line: line)
            if let message = c.message {
                XCTAssertTrue(result.stderr.contains(message), "\(label) → stderr \(result.stderr.debugDescription)", file: file, line: line)
            } else {
                XCTAssertEqual(result.stderr, "", label, file: file, line: line)
            }
        }
    }
}
