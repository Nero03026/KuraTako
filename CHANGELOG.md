# 變更紀錄（Changelog）

本檔案記錄 **KuraTako** 的所有重要變更。
格式參考 [Keep a Changelog](https://keepachangelog.com/zh-TW/1.1.0/)，版本編號遵循 [語意化版本（Semantic Versioning）](https://semver.org/lang/zh-TW/)。

---

## [Unreleased]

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
