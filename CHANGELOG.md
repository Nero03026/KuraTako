# 變更紀錄（Changelog）

本檔案記錄 **KuraTako** 的所有重要變更。
格式參考 [Keep a Changelog](https://keepachangelog.com/zh-TW/1.1.0/)，版本編號遵循 [語意化版本（Semantic Versioning）](https://semver.org/lang/zh-TW/)。

---

## [Unreleased]

---

## [0.3.0] - 2026-12-30

### 新增
- **PHP / Node.js 依專案自動切換**（#3、#4）：在終端機（zsh）`cd` 進專案時自動改用專案指定的版本，離開後恢復系統預設；只影響當下的終端機，不更動 `brew link`，KuraTako 未開啟時也能運作
  - Node.js 版本來源：`.nvmrc` → `.node-version` → `package.json` 的 `engines.node`；PHP：`.php-version` → `composer.json` 的 `config.platform.php` → `require.php`
  - 支援 npm / Composer 版本條件（例如 `>=20 <25`、`^8.2`、`8.3.*`），選用符合條件的最高已安裝版本；指定版本尚未安裝時提示並使用系統預設版本，不自動安裝
  - 首次啟動時於 `~/.zshrc` 結尾加入一段有標記的設定（僅一次、不更動原有內容；刪除後不會擅自加回），版本管理中心的 PHP / Node.js 頁面會顯示目前狀態

---

## [0.2.1] - 2026-12-23

### 變更
- 「Homebrew 一鍵安裝」中未指定版本的套件統一標示為**「版本號 (最新版)」**（例如 `26.x (最新版)`），版本號於掃描時讀取 Homebrew 目前提供的版本，不再寫死

---

## [0.2.0] - 2026-12-18

### 新增
- 版本管理中心新增**「檢查更新」**（先執行 `brew update` 取得最新套件清單）與每個版本的**「更新」按鈕**，側邊欄標示有更新的引擎與開發環境
- 更新資料庫時會先停止使用該版本的實例，`brew upgrade` 完成後自動將實例指向新版本並重新啟動
- 更新防呆：同系列修補版本（例如 PostgreSQL 16.4 → 16.6）可直接更新；MySQL、MariaDB、PostgreSQL、MongoDB 若跨主版本且仍有實例使用，則禁止更新；已 `brew pin` 的套件不提供更新；PHP / Node.js 跨主版本升級前會先確認

---

## [0.1.1] - 2026-12-17

### 修正
- 修正子行程輸出超過 64 KB 時可能造成管線（pipe）卡死的問題
- 修正日誌串流在多位元組 UTF-8 字元（例如中文）被切斷時出現亂碼
- 修正資料庫行程啟動後立即結束時，可能殘留孤兒行程或 PID 檔
- 孤兒行程接管改為嚴格比對實例的伺服器執行檔路徑，避免誤接管 PID 被重複使用的其他程式

### 安全性
- 版本識別碼加入路徑穿越（path traversal）檢查，防止惡意 Manifest 將檔案寫到 `bin/` 目錄之外
- 帳號密碼寫入設定檔、連線字串與終端機指令時一律跳脫處理（shell / AppleScript / 設定檔雙引號 / URL 百分比編碼），避免指令注入
- 所有引擎設定檔維持僅綁定 `127.0.0.1`，並以自動化測試驗證

### 效能
- 大幅降低 Port 監控、日誌寫入、版本掃描與資料目錄大小計算的 CPU 負擔
- 遠端 Manifest 為範例佔位網址時立即回報，不再等待連線逾時（約 8 秒）

### 內部變更
- 重構程式架構：7 種引擎驅動整合為資料驅動的 `EngineDriver`，模型集中於 `Models.swift`，新增共用的 `ProcessRunner`、`SystemProbe`、`PackageInstaller` 與 `SharedComponents`；程式碼由約 5,500 行精簡至約 2,700 行
- 新增 `DBDockTests` 測試目標（屬性測試與效能基準測試），可透過 `swift test` 執行
- 既有實例的 `meta.json` 與 `settings.json` 格式不變，可直接從 0.1.0 升級

---

## [0.1.0] - 2026-12-17

### 新增
- **核心介面**：macOS 原生 SwiftUI 主視窗（`NavigationSplitView`）、選單列快速控制（`MenuBarExtra`）、實例建立精靈、版本管理中心與偏好設定面板
- **7 種資料庫引擎驅動**：支援 MySQL、MariaDB、PostgreSQL、Redis、Valkey、MongoDB 與 Memcached
- **行程與資源管理**：實作啟動／優雅關閉、Port 衝突偵測與自動跳號、孤兒行程 PID 自動接管、`libproc` 資源監控與即時日誌串流
- **雙軌執行檔管理**：自動掃描本機 Homebrew 資料庫套件，並提供遠端 `manifest.json` 範例與 SHA-256 下載校驗解壓框架
- **外部工具整合**：自動偵測本機常用資料庫 GUI 用戶端與終端機，支援一鍵連線與開啟對應版本 CLI
- **品牌與視覺資產**：加入 KuraTako App Icon（`.icns` / `Assets.xcassets`）與和紙風格 DMG 安裝預覽資產
- **打包腳本**：新增 `scripts/bundle-app.sh` 快速組裝 Release `.app` 套件
- 版本管理中心新增**開發執行環境（PHP & Node.js）**管理：支援自動偵測本機 Homebrew 多版本、顯示系統預設版本、一鍵安裝／移除與快速切換系統預設版本（`brew link`）
- 實例詳情新增**即時外部連線偵測**（自動顯示已連線用戶端數量與程式名稱，如 DBeaver）與**「測試連線」按鈕**（執行引擎專屬 Ping／健康檢查並回報延遲毫秒數）
- 版本管理中心整合 **Homebrew 一鍵安裝／移除**（支援 7 種資料庫引擎與多版本公式、MongoDB Tap 自動加入、即時安裝日誌串流、未安裝 Homebrew 引導提示）
- 改善遠端 Manifest 佔位網址的中文錯誤提示，並於版本管理中心同步顯示狀態通知橫幅
- 補齊 GitHub 專案文件（`README.md`、`LICENSE`、`CONTRIBUTING.md`、`SECURITY.md`、`CHANGELOG.md`）
- 新增 `.gitignore`、Issue 範本、Pull Request 範本與 `scripts/package-dmg.sh` 和紙風格 DMG 打包腳本
