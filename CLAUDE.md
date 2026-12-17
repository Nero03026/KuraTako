# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

KuraTako is a native macOS (14+) SwiftUI app that manages local database instances (MySQL, MariaDB, PostgreSQL, Redis, Valkey, MongoDB, Memcached) as plain child processes — no Docker, no root. The product name is **KuraTako**, but the SwiftPM package, target, executable, source folder (`Sources/DBDock`), app struct, log prefixes (`[DBDock]`) and on-disk data dir (`~/Library/Application Support/DBDock/`) still use the codename **DBDock**. Don't rename these piecemeal; renaming the data dir would orphan existing users' instances.

`SPEC.md` is the design spec (in Traditional Chinese) and describes intended behavior; `README.md` has the user-facing overview and roadmap.

## Commands

```bash
swift build                      # debug build (the only CI-style check; no tests or linter exist)
swift run                        # build and launch the app in dev mode
swift build -c release
./scripts/bundle-app.sh          # release build → dist/KuraTako.app (ad-hoc codesigned); --skip-build reuses .build/release
./scripts/package-dmg.sh         # dist/KuraTako.app → dist/KuraTako-<ver>-<arch>.dmg (needs Finder/AppleScript for layout)
```

Version/bundle ID are hardcoded at the top of both scripts (`VERSION="0.1.0"`, `dev.kuratako.app`); bump them together with `CHANGELOG.md`.

There is no test target. Verification means `swift build` with zero Swift 6 strict-concurrency warnings, then running the app and exercising the affected flow (ideally with Homebrew-installed engines such as `postgresql@17`, `redis`, `mysql`).

## Architecture

Single executable target, layered `App → UI → Core → Engines/Models`.

- **`InstanceStore`** (`Core/InstanceStore.swift`, `@MainActor @Observable`) is the single state hub, injected into every scene via `.environment(store)` from `DBDockApp`. All UI actions go through it. It owns the actors below, persists `settings.json` and each instance's `meta.json`, and on init runs: orphan recovery → binary scan + manifest load → auto-start → a 3s resource-monitor loop (memory via libproc, client connections via `PortScanner`). If `settings.customDataDirectory` is set, `StoragePaths`/`BinaryManager`/`DownloadManager` are rebuilt against it.
- **Background work lives in actors**: `ProcessManager` (spawn/stop/log streaming/PID recovery), `BinaryManager` (scan Homebrew `/opt/homebrew/opt` + `/usr/local/opt` and managed `bin/<engine>/<version>/`, load remote manifest, also scan PHP/Node "dev runtimes"), `DownloadManager` (download → SHA-256 verify → untar → strip quarantine), `HomebrewManager` (runs `brew install/uninstall/link`, streams output). Stateless helpers are enums: `PortScanner` (POSIX sockets + `lsof`), `ResourceMonitor` (libproc), `ExternalAppBridge` (`@MainActor`, NSWorkspace detection of DB clients/terminals).
- **Engines**: `DatabaseEngine` protocol (`Engines/DatabaseEngine.swift`) defines `isInitialized / initialize / generateConfig / launchSpec / healthCheck / testConnection / gracefulStop / connectionURL / cliCommand`. Protocol extension supplies defaults (TCP-port health check, SIGTERM stop) plus shared helpers (`resolveSiblingBinary`, `runOneShotCommand`, `summarizeErrorOutput`). `EngineRegistry` maps `DatabaseEngineType` → driver; `RedisEngine` serves both Redis and Valkey.
- **Start flow** (`ProcessManager.start`): ensure instance dirs → port conflict check (throws `EngineError.portConflict` with `lsof` owner) → `initialize` if first run → regenerate config unless `options.lockCustomConfig` and the file exists → spawn `Process` with stdout/stderr piped to `logs/service.log` + in-memory buffer (600 lines) → write `run.pid` → poll `healthCheck` every 250ms for up to 15s. Stop tries `engine.gracefulStop` first, then SIGTERM.
- **Per-instance layout** comes from `InstanceDirectoryLayout` (`instances/<UUID>/{meta.json,data/,config/,logs/service.log,run.pid}`); always derive paths through it / `StoragePaths` rather than building them by hand.
- **Binaries have two sources** (`BinarySource`): Homebrew (detected, installable from `HomebrewFormulaCatalog` in `HomebrewManager.swift`) and managed downloads described by a `RemoteManifest` (schema example: `Resources/manifest.example.json`, bundled as a SwiftPM resource). Removal is guarded by `instanceReferenceCount`.

### Adding or changing an engine

Touch points: the `DatabaseEngineType` enum and its metadata switches, a new `*Engine.swift` driver, `EngineRegistry`, `BinaryManager` (formula matching + server/client binary candidates), and `HomebrewFormulaCatalog`. Version-specific quirks are handled inside drivers via `SemanticVersion` (e.g. MySQL auth-plugin flags differ for 5.7/8.0 vs 8.4 vs 9.x; MariaDB 11.x prefers `mariadbd`/`mariadb-install-db` with fallback; MySQL sockets go in `/tmp` to stay under macOS's 104-byte socket path limit).

## Conventions

- Swift 6 strict concurrency: UI/state on `@MainActor` + `@Observable`; process/file/network I/O in `actor`s with `async/await`; models are `Sendable` value types.
- Zero-root design: generated configs bind `127.0.0.1` only, ports > 1024, never touch system files like `/etc/hosts`.
- UI strings, error messages and docs are Traditional Chinese (Taiwan technical terminology); keep new user-facing text consistent.
- Conventional Commits (`feat:`, `fix:`, `docs:`, `refactor:`), messages may be in Chinese. If a change affects public features or architecture, update `README.md` / `SPEC.md` / `CHANGELOG.md`.
