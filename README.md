<div align="center">
  <img src="Resources/AppIcon.png" alt="KuraTako App Icon" width="128" height="128" />
  <h1>KuraTako（クラタコ）</h1>
  <p><strong>One dock, all DBs. · Eight arms, zero Docker.</strong></p>
  <p>專為 macOS 打造的原生輕量級多引擎、多版本本機資料庫管理工具</p>

  <p>
    <img src="https://img.shields.io/badge/platform-macOS%2014%2B-000000?logo=apple" alt="macOS 14+" />
    <img src="https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white" alt="Swift 6.0" />
    <img src="https://img.shields.io/badge/UI-SwiftUI-0071E3?logo=swift&logoColor=white" alt="SwiftUI" />
    <img src="https://img.shields.io/github/license/Nero03026/KuraTako" alt="MIT License" />
  </p>
</div>

<p align="center">
  <img src="Resources/dmg/dmg_preview.png" alt="KuraTako DMG 安裝畫面預覽" width="760" />
</p>

---

## 專案簡介

**KuraTako（クラタコ）** 是一款採用 Swift 6 與 SwiftUI 開發的 macOS 原生本機資料庫管理工具（類似 DBngin / Postgres.app，但一次整合 7 種主流資料庫引擎與完整多版本管理）。

名字結合日文「**蔵（Kura，倉庫）**」與「**蛸（Tako，章魚）**」，象徵像八隻觸手一樣靈活管理各種資料庫實例，讓你不需啟動笨重的 Docker Desktop，也能一鍵啟停、即時監控並快速切換多個資料庫版本。

> [!NOTE]
> 本專案目前處於早期開發階段（`v0.2.1`），原始碼與 SwiftPM 套件內部暫時沿用開發代號 `DBDock`，詳細架構與規劃請參閱 [規格說明書（SPEC.md）](SPEC.md)。

---

## 核心特色

- **極致輕量、零 Docker 依賴**：直接以原生執行檔管理本機資料庫行程，不需虛擬機或容器引擎，常駐記憶體目標低於 60 MB。
- **完全免 Root 權限**：所有資料庫預設僅監聽本機迴路 `127.0.0.1` 與使用者空間連接埠（Port > 1024），不更動 `/etc/hosts`、不安裝系統憑證，開箱即用。
- **多版本共存與實例隔離**：同一種資料庫引擎可同時運行多個不同版本（例如 `MySQL 5.7 :3306`、`MySQL 8.4 :3307`、`PostgreSQL 17 :5432`、`MongoDB 8.0 :27017`），資料目錄、設定檔與日誌完全獨立，刪除實例即乾淨清除。
- **雙軌執行檔來源**：
  - **Homebrew 深度整合**：自動偵測 `/opt/homebrew/opt/`（Apple Silicon）與 `/usr/local/opt/`（Intel）已安裝的資料庫，並支援於版本管理中心**一鍵呼叫 Homebrew 安裝／移除各資料庫版本**與即時檢視安裝日誌。
  - **遠端版本管理中心**：支援透過自訂宣告式 `manifest.json` 下載獨立可攜執行檔，內建 SHA-256 校驗、自動清除隔離屬性與引用計數防誤刪機制。
- **穩定可靠的行程生命週期**：支援連接埠衝突偵測（含 `lsof` 佔用程式查詢）、優雅關閉（Graceful Shutdown 防止資料損毀）、孤兒行程自動接管（App 重開後無縫恢復運行狀態）與即時日誌串流。
- **選單列快速控制（Menu Bar Extra）**：隨時從 macOS 頂部選單列查看執行中實例數量、一鍵全部啟動／停止或複製連線字串。
- **PHP / Node.js 依專案自動切換**：在終端機（zsh）`cd` 進專案時，自動改用該專案指定的 PHP 與 Node.js 版本，離開後恢復系統預設；只影響當下的終端機，不更動 `brew link`，KuraTako 沒開著也能運作（詳見下方說明）。
- **無縫整合本機開發工具**：自動偵測已安裝的資料庫 GUI 用戶端與終端機，一鍵開啟對應版本的 CLI 或直接連線。

---

## 支援的資料庫引擎

| 引擎 | 分類 | 目標支援版本 | 預設 Port | 專屬適配與特色 |
| :--- | :--- | :--- | :---: | :--- |
| **MySQL** | 關聯式 (SQL) | `5.7`、`8.0`、`8.4 LTS`、`9.x` | `3306` | 自動處理各版本驗證外掛差異；Unix Socket 置於 `/tmp` 避免路徑長度限制；`5.7` 支援 Rosetta 2 提示 |
| **MariaDB** | 關聯式 (SQL) | `10.6`、`10.11 LTS`、`11.4 LTS` | `3306` | 自動適配 `10.x`（`mysqld`）與 `11.x`（`mariadbd`）指令差異 |
| **PostgreSQL** | 關聯式 (SQL) | `12` ~ `17` | `5432` | 自動以 UTF-8 `initdb` 初始化並以 `pg_ctl` 優雅啟停，自動產生本地 `pg_hba.conf` |
| **Redis** | 記憶體快取 | `6.2`、`7.0`、`7.2`、`7.4` | `6379` | 透過 `redis.conf` 管理綁定介面、RDB/AOF 持久化與選用密碼保護 |
| **Valkey** | 記憶體快取 | `7.2`、`8.0` | `6379` | 完整支援 `valkey-server` / `valkey-cli`，與 Redis 協定相容 |
| **MongoDB** | 文件型 (NoSQL) | `5.0`、`6.0`、`7.0`、`8.0` | `27017` | 支援一鍵啟用單節點 Replica Set（`rs0`）並自動初始化，滿足 Prisma / Mongoose Transaction 需求 |
| **Memcached** | 記憶體快取 | `1.6.x` | `11211` | 純命令列參數啟動，可自由設定記憶體上限 |

---

## PHP / Node.js 依專案自動切換

第一次開啟 KuraTako 時，會在 `~/.zshrc` 結尾加入一段有標記的設定（只加一次，不更動原有內容），之後**新開的終端機**就會自動生效，不需要在 App 內做任何操作。

版本由目前目錄往上層尋找，同一層依下列順序採用第一個有指定版本的檔案：

| 執行環境 | 版本來源 | 比對方式 |
| :--- | :--- | :--- |
| **Node.js** | `.nvmrc` → `.node-version` → `package.json` 的 `engines.node` | 以主版本比對（Homebrew 提供 `node@20`、`node@22`…） |
| **PHP** | `.php-version` → `composer.json` 的 `config.platform.php` → `require.php` | 以「主.次」版本比對（`php@8.3`、`php@8.4`…） |

- 版本條件（例如 `>=20 <25`、`^8.2`、`8.3.*`）會選用符合條件的**最高已安裝版本**；`.nvmrc` 也支援 `lts/*`（以已安裝的最高偶數主版本代表）、`lts/iron` 等代號與 `node`。
- 指定到修補版本（例如 `20.11.1`）但已安裝的是同系列其他版本時，會提示並使用已安裝的版本。
- 指定的版本尚未安裝時，會顯示提示並使用系統預設版本，**不會自動安裝**。
- `npm`、`npx` 與透過 `#!/usr/bin/env php` 執行的工具（例如 Composer）會跟著切換。
- 停用方式：刪除 `~/.zshrc` 中 `# >>> KuraTako runtime auto-switch >>>` 到 `# <<< … <<<` 的那一段（KuraTako 不會擅自加回，可在版本管理中心按「重新加入」）；或在該段之前加上 `export KURATAKO_AUTO_SWITCH=0` 暫時停用。
- 目前僅支援 zsh；從 Dock 開啟、不載入 `~/.zshrc` 的 IDE 內建工具不會套用。

---

## 整合支援的外部工具

KuraTako 會自動透過 `NSWorkspace` 偵測你本機已安裝的工具：

- **資料庫用戶端**：TablePlus、Sequel Ace、DBeaver、Postico、DataGrip、MongoDB Compass、Another Redis Desktop Manager、Redis Insight
- **終端機**：macOS 內建 Terminal、iTerm2、Ghostty、Warp（開啟時自動呼叫該實例對應版本的 CLI）

---

## 系統需求

- **作業系統**：macOS 14.0（Sonoma）以上
- **處理器架構**：Apple Silicon（`arm64`）原生支援，亦相容 Intel（`x86_64`）與 Rosetta 2
- **從原始碼建置**：Swift 6.0 以上（建議 Xcode 16+ 或對應版本的 Command Line Tools）

---

## 快速開始

### 1. 取得原始碼

```bash
git clone https://github.com/Nero03026/KuraTako.git
cd KuraTako
```

### 2. 直接編譯並執行（開發模式）

```bash
swift run
```

### 3. 打包成 macOS `.app` 應用程式與 `.dmg` 安裝檔

使用內建腳本建置 Release 版本並組裝成可執行的 `.app` 套件或和紙風格 `.dmg` 安裝檔：

```bash
chmod +x scripts/bundle-app.sh scripts/package-dmg.sh
./scripts/bundle-app.sh
open dist/KuraTako.app

# 如需進一步打包成和紙風格 DMG 安裝檔
./scripts/package-dmg.sh
```

### 4. 搭配 Homebrew 立即體驗

如果你本機已透過 Homebrew 安裝任何資料庫（例如 `brew install postgresql@17 redis mysql`），開啟 KuraTako 後就會自動偵測並列出可用版本，馬上就能建立並啟動實例，完全不需額外設定。

---

## 本機資料存放結構

所有資料預設集中存放於 `~/Library/Application Support/DBDock/`（可於偏好設定中自訂路徑）：

```text
~/Library/Application Support/DBDock/
├── bin/                    # 透過版本中心下載的獨立執行檔（同版本多實例共用）
├── cache/
│   └── manifest.json       # 遠端版本清單快取
├── instances/              # 各資料庫實例（資料、設定、日誌完全隔離）
│   └── <UUID>/
│       ├── meta.json       # 實例中繼資料
│       ├── data/           # 資料庫實體檔案（datadir / PGDATA / dbpath）
│       ├── config/         # 引擎設定檔（my.cnf / postgresql.conf / redis.conf 等）
│       ├── logs/           # 服務日誌（service.log）
│       └── run.pid         # 執行中行程 PID
└── settings.json           # 全域偏好設定
```

---

## 專案架構

```text
Sources/DBDock/
├── App/        # SwiftUI 進入點（主視窗、版本中心、MenuBarExtra、設定）
├── Models/     # 引擎定義、語意化版本解析、實例與偏好設定資料模型
├── Engines/    # 統一 DatabaseEngine 協定與 7 種資料庫引擎驅動實作
├── Core/       # 行程管理、Port 掃描、資源監控（libproc）、執行檔管理、外部工具橋接
└── UI/         # SwiftUI 介面（側邊欄、實例詳情與即時日誌、建立精靈、選單列）
```

完整設計細節請參閱 [SPEC.md](SPEC.md)。

---

## 開發藍圖（Roadmap）

- [x] **Phase 1：核心架構與本地管理**
  - [x] macOS SwiftUI 主視窗、MenuBarExtra、偏好設定與版本管理中心
  - [x] 7 種資料庫引擎驅動完整實作
  - [x] 行程啟停、優雅關閉、孤兒 PID 接管、Port 衝突偵測與即時日誌串流
  - [x] Homebrew 本機執行檔自動掃描與遠端 Manifest 下載框架
  - [x] 外部 DB 用戶端與終端機整合
  - [x] 版本管理中心檢查更新與一鍵升級（Homebrew）
- [ ] **Phase 2：品牌整合與版本打包自動化**
  - [ ] 完整對齊品牌名稱、App Icon 與 DMG 打包腳本至 `KuraTako`
  - [ ] GitHub Actions 自動打包各資料庫可攜包並發佈正式 `manifest.json`
  - [ ] 內建維護工具（建立／刪除 Schema、`.sql` 匯入匯出、一鍵重設密碼）
- [ ] **Phase 3：進階開發者體驗**
  - [ ] 基於 APFS Clonefile 的零耗時瞬間快照與還原
  - [ ] 跨主版本安全資料遷移精靈（Dump & Restore）
  - [ ] Sparkle 自動更新與 Apple 公證（Notarized）`.dmg` 正式發行

---

## 參與貢獻

非常歡迎透過 Issue 回報問題、提出功能建議，或直接發送 Pull Request！
請先閱讀 [貢獻指南（CONTRIBUTING.md）](CONTRIBUTING.md)，若發現安全性問題請參閱 [安全性政策（SECURITY.md）](SECURITY.md)。

---

## 授權條款

本專案採用 [MIT License](LICENSE) 授權釋出。
