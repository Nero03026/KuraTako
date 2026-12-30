# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

KuraTako is a native macOS (14+) SwiftUI app that manages local database instances (MySQL, MariaDB, PostgreSQL, Redis, Valkey, MongoDB, Memcached) as plain child processes — no Docker, no root. The product name is **KuraTako**, but the SwiftPM package, target, executable, source folder (`Sources/DBDock`), app struct, log prefixes (`[DBDock]`) and on-disk data dir (`~/Library/Application Support/DBDock/`) still use the codename **DBDock**. Don't rename these piecemeal; renaming the data dir would orphan existing users' instances.

`SPEC.md` is the design spec (in Traditional Chinese) and describes intended behavior; `README.md` has the user-facing overview and roadmap.

## Commands

```bash
swift build                      # debug build (no linter exists)
swift test                       # run DBDockTests (property tests + perf benchmarks)
swift test --filter PropertyTests/testProperty_StoragePaths_RejectsPathTraversal   # single test
swift run                        # build and launch the app in dev mode
swift build -c release
./scripts/bundle-app.sh          # release build → dist/KuraTako.app (ad-hoc codesigned); --skip-build reuses .build/release
./scripts/package-dmg.sh         # dist/KuraTako.app → dist/KuraTako-<ver>-<arch>.dmg (needs Finder/AppleScript for layout)
```

Version/bundle ID are hardcoded at the top of both scripts (`VERSION`, `BUILD_NUMBER` in `bundle-app.sh`, `dev.kuratako.app`); bump them together with `CHANGELOG.md`. Releases are published as GitHub Releases tagged `vX.Y.Z` with the DMG attached.

Tests live in `Tests/DBDockTests` (XCTest): `PropertyTests.swift` uses a small randomized harness in `PropertyHarness.swift`; `PerformanceBenchmarks.swift` compares hot paths against reimplemented old versions. Tests cover pure logic only, so verification also means `swift build` with zero Swift 6 strict-concurrency warnings, then running the app and exercising the affected flow (ideally with Homebrew-installed engines such as `postgresql@17`, `redis`, `mysql`).

## Architecture

One executable target plus a test target, layered `App → UI → Core → Engines/Models`. Files are deliberately consolidated (e.g. all models in `Models/Models.swift`, all engine logic in `Engines/DatabaseEngine.swift`, shared SwiftUI pieces in `UI/SharedComponents.swift`), so grep for type names instead of expecting one file per type.

- **`InstanceStore`** (`Core/InstanceStore.swift`, `@MainActor @Observable`) is the single state hub, injected into every scene via `.environment(store)` from `DBDockApp`. All UI actions go through it. It owns the actors below, persists `settings.json` and each instance's `meta.json`, and on init runs: orphan recovery → binary scan + manifest load → auto-start → a 3s resource-monitor loop (memory via libproc, client connections via `PortScanner`). If `settings.customDataDirectory` is set, `StoragePaths`/`BinaryManager`/`DownloadManager` are rebuilt against it.
- **Background work lives in actors**: `ProcessManager` (spawn/stop/log streaming/PID recovery), `BinaryManager` (scan Homebrew `/opt/homebrew/opt` + `/usr/local/opt` and managed `bin/<engine>/<version>/`, load remote manifest, also scan PHP/Node "dev runtimes"), `DownloadManager` and `HomebrewManager` (both in `Core/PackageInstaller.swift`: download → SHA-256 verify → untar → strip quarantine; `brew install/uninstall/link` with streamed output). Stateless helpers are enums: `ProcessRunner` (all one-shot/streamed subprocess execution; drains pipes incrementally to avoid the 64 KB deadlock, splits lines via `LineAccumulator` so multibyte UTF-8 isn't broken, strips ANSI), `PortScanner` + `ResourceMonitor` (`Core/SystemProbe.swift`: POSIX sockets, `lsof`, libproc), `ExternalAppBridge` (`@MainActor`, NSWorkspace detection of DB clients/terminals).
- **Engines are data-driven**: static per-engine facts (port, config filename, Homebrew formula prefixes, server/client binary candidates, icon) live in `EngineMetadata` returned by `DatabaseEngineType.meta`. Behavior lives in one `EngineDriver` struct (`Engines/DatabaseEngine.swift`) that `switch`es on `engineType` in `isInitialized / initialize / generateConfig / launchSpec / healthCheck / testConnection / gracefulStop / connectionURL / cliCommand`. `EngineRegistry.engine(for:)` just wraps it. Any user-supplied value (username, password, name) written into a config file, URL, shell command or AppleScript must go through `SafeFormat` (`shellQuote`, `escapeDoubleQuotedConfig`, `percentEncodeUserInfo`); property tests enforce this and the loopback-only binding.
- **Start flow** (`ProcessManager.start`): ensure instance dirs → port conflict check (throws `EngineError.portConflict` with `lsof` owner) → `initialize` if first run → regenerate config unless `options.lockCustomConfig` and the file exists → spawn `Process` with stdout/stderr piped to `logs/service.log` + in-memory `RingBuffer` → write `run.pid` → poll `healthCheck` with backoff for up to 15s. Stop tries `gracefulStop` (e.g. `pg_ctl stop`), else SIGTERM, waits up to 10s, then SIGKILL. Orphan recovery only adopts a PID whose executable path matches the instance's server binary (`ProcessManager.matchesExpectedServerBinary`).
- **Per-instance layout** comes from `InstanceDirectoryLayout` (`instances/<UUID>/{meta.json,data/,config/,logs/service.log,run.pid}`); always derive paths through it / `StoragePaths` rather than building them by hand. Use `StoragePaths.validatedManagedBinaryDirectory` for any version string coming from a manifest; it rejects path traversal.
- **Binaries have two sources** (`BinarySource`): Homebrew (detected, installable from `HomebrewFormulaCatalog` in `Models.swift`; PHP/Node use `RuntimeFormulaCatalog`, both built on `FormulaSpec<Owner>`) and managed downloads described by a `RemoteManifest` (schema example: `Resources/manifest.example.json`, bundled as a SwiftPM resource). Removal is guarded by `instanceReferenceCount`.
- **Per-project PHP/Node switching** (`Core/ShellIntegration.swift`, `RuntimeAutoSwitch`): on launch the app writes a zsh `chpwd` hook to `~/Library/Application Support/DBDock/shell/auto-switch.zsh` (fixed path, ignores `customDataDirectory`) and appends one marked block to `~/.zshrc` (append-only, once; a block the user deleted is not re-added unless forced from the UI). The hook is embedded as a Swift raw string and must stay pure zsh: it runs while the app is closed and treats project files (`.nvmrc`, `package.json`, `.php-version`, `composer.json`) as untrusted, so never `eval` them or feed them to arithmetic. `RuntimeAutoSwitchTests` runs the real script under `/bin/zsh` against a fake `opt/`+`Cellar/` tree (override roots with `KURATAKO_OPT_ROOTS`).
- **Updates** (`Core/UpdateSupport.swift` + `InstanceStore.checkForUpdates/upgrade*`): `brew outdated --json=v2` drives "可更新" state; `UpdatePolicy` decides what may be upgraded (series change blocked for MySQL/MariaDB/PostgreSQL/MongoDB while instances use the binary; pinned formulae never). Instances store the versioned Cellar path and `brew upgrade` deletes the old keg, so after an upgrade `performUpgrade` must re-point every affected instance at the new keg before restarting it. Keep that step if you touch the flow.

### Adding or changing an engine

Touch points: add the case and its `EngineMetadata` in `DatabaseEngineType.meta` (`BinaryManager` derives formula matching and binary lookup from it), add the case to each `switch` in `EngineDriver`, and add formulas to `HomebrewFormulaCatalog`. Version-specific quirks are handled inside `EngineDriver` via `SemanticVersion` (e.g. MySQL auth-plugin flags differ for 5.7/8.0 vs 8.4 vs 9.x; MariaDB 11.x prefers `mariadbd`/`mariadb-install-db` with fallback; MySQL sockets go in `/tmp` to stay under macOS's 104-byte socket path limit).

## Conventions

- Swift 6 strict concurrency: UI/state on `@MainActor` + `@Observable`; process/file/network I/O in `actor`s with `async/await`; models are `Sendable` value types.
- Zero-root design: generated configs bind `127.0.0.1` only, ports > 1024, never touch system files like `/etc/hosts`.
- UI strings, error messages and docs are Traditional Chinese (Taiwan technical terminology); keep new user-facing text consistent.
- Conventional Commits (`feat:`, `fix:`, `docs:`, `refactor:`), messages may be in Chinese. If a change affects public features or architecture, update `README.md` / `SPEC.md` / `CHANGELOG.md`.
