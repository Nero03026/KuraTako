# 參與貢獻（Contributing Guide）

感謝你對 **KuraTako** 的興趣！無論是回報錯誤、提出功能建議、改善文件，或是直接提交程式碼，我們都非常歡迎。

---

## 如何開始

### 1. 回報問題與提出建議

在建立新的 Issue 前，建議先搜尋既有的 [Issues](https://github.com/Nero03026/KuraTako/issues)，確認是否已有類似討論：

- **錯誤回報（Bug Report）**：請使用「錯誤回報」範本，提供 macOS 版本、晶片架構（Apple Silicon / Intel）、受影響的資料庫引擎與版本、重現步驟及相關日誌。
- **功能建議（Feature Request）**：請使用「功能建議」範本，說明你想解決的使用情境與預期行為。

### 2. 提交程式碼（Pull Request）

1. Fork 本儲存庫並 clone 到本機：
   ```bash
   git clone https://github.com/<你的帳號>/KuraTako.git
   cd KuraTako
   ```
2. 從 `main` 建立新的功能分支：
   ```bash
   git checkout -b feat/your-feature-name
   ```
3. 開發並確認專案可正常編譯：
   ```bash
   swift build
   ```
4. 撰寫清楚的 Commit 訊息並推送到你的 Fork：
   ```bash
   git push origin feat/your-feature-name
   ```
5. 回到 GitHub 開啟 Pull Request，並依照 PR 範本填寫變更說明與測試方式。

---

## 開發環境需求

- macOS 14.0（Sonoma）以上
- Swift 6.0 以上（Xcode 16+ 或 Command Line Tools）
- 選用：透過 Homebrew 安裝一至多個資料庫引擎（如 `postgresql@17`、`redis`、`mysql`），方便實機測試實例啟停流程

---

## 開發與程式碼規範

- **語言與架構**：遵循 Swift 6 嚴格並發檢查（Strict Concurrency），狀態管理使用 `@Observable` / `@MainActor`，背景 I/O 與行程控制使用 `actor` 與 `async/await`。
- **系統權限原則**：維持零 Root 權限設計，不修改系統層級設定檔（如 `/etc/hosts`），且資料庫設定檔預設僅綁定 `127.0.0.1`。
- **介面文案**：UI 文字、說明與文件優先使用繁體中文（台灣常用技術用語）。
- **Commit 訊息**：建議採用 [Conventional Commits](https://www.conventionalcommits.org/) 風格，例如：
  - `feat: 新增 PostgreSQL 17 預設設定範本`
  - `fix: 修正 MySQL 8.4 啟動時驗證外掛參數錯誤`
  - `docs: 更新 README 建置步驟說明`
  - `refactor: 重構 PortScanner 錯誤處理邏輯`

---

## 行為準則

請保持友善、尊重與建設性的溝通態度，共同維護良好的開源社群環境。
