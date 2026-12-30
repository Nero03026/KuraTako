# DBDock — macOS 原生本地資料庫管理工具規格書

> **專案代號**：`DBDock`（暫定工作名稱，日後可隨時替換品牌與 Bundle ID）  
> **目標平台**：macOS 14.0 (Sonoma) 以上（Apple Silicon `arm64` 優先，相容 Intel `x86_64` 與 Rosetta 2）  
> **技術棧**：Swift 6 / SwiftUI / Observation / Swift Concurrency / Darwin `libproc` / CryptoKit

---

## 1. 產品定位與核心設計原則

**DBDock** 是一款專為 macOS 開發者打造的**輕量級、原生本地資料庫管理工具**（類似 DBngin / Postgres.app，但涵蓋全主流資料庫引擎與完整多版本管理）。

### 核心原則
1. **極致輕量與零容器依賴**：直接以原生二進位檔管理資料庫行程，無需啟動 Docker Desktop，常駐記憶體目標 < 60 MB。
2. **完全免 Root / 免管理員權限**：所有資料庫監聽皆在 User-space Port（> 1024），不修改 `/etc/hosts`、不安裝系統憑證，開箱即用。
3. **實例隔離與多版本共存**：同一引擎可同時運行多個不同版本實例（如 `MySQL 5.7 :3306`、`MySQL 8.4 :3307`、`PostgreSQL 17 :5432`、`MongoDB 8.0 :27017`），資料、設定與日誌完全獨立。
4. **雙軌執行檔來源**：開箱即自動偵測本機 Homebrew 執行檔立即使用，同時內建「遠端版本下載中心（`manifest.json`）」提供獨立可攜包（Relocatable Bundles），脫離對 Homebrew 的依賴。

---

## 2. 完整支援資料庫引擎與版本矩陣

採用「**宣告式遠端清單 (`manifest.json`) + 版本適配驅動 (`DatabaseEngine`)**」架構。未來新增資料庫版本只需更新遠端清單，無需重新發版主程式。

| 引擎 | 識別碼 | 目標版本系列 | 預設 Port | 版本差異與專屬適配規格 |
| :--- | :--- | :--- | :---: | :--- |
| **MySQL** | `mysql` | `5.7`, `8.0`, `8.4 LTS`, `9.x` | `3306` | `5.7`/`8.0` 使用 `default-authentication-plugin`；`8.4` 改用 `mysql_native_password=ON`；`9.0+` 移除該外掛。Unix Socket 置於 `/tmp/dbdock-<shortId>.sock` 避免 macOS 104 bytes 路徑上限。`5.7` 標註 `requiresRosetta: true`。 |
| **MariaDB** | `mariadb` | `10.6`, `10.11 LTS`, `11.4 LTS` | `3306` | 10.x 使用 `mysqld` / `mysql_install_db`；11.x 優先使用 `mariadbd` / `mariadb-install-db`，並相容舊指令回退。 |
| **PostgreSQL** | `postgresql` | `12`, `13`, `14`, `15`, `16`, `17` | `5432` | 使用 `initdb --encoding=UTF8 -U postgres` 初始化與 `pg_ctl` 啟停；自動生成 `postgresql.conf` 與本地 `trust` / `scram-sha-256` `pg_hba.conf`；禁止跨主版本直接掛載同一 `PGDATA`。 |
| **Redis** | `redis` | `6.2`, `7.0`, `7.2`, `7.4` | `6379` | 無需初始化資料目錄；透過 `redis.conf` 控制綁定介面、RDB/AOF 持久化與可選 `requirepass`。 |
| **Valkey** | `valkey` | `7.2`, `8.0` | `6379` | 使用 `valkey-server` / `valkey-cli`，與 Redis 協定完全相容。 |
| **MongoDB** | `mongodb` | `5.0`, `6.0`, `7.0`, `8.0` | `27017` | 生成 YAML 格式 `mongod.conf`；支援「**單節點 Replica Set (`rs0`)**」開關，建立後自動執行 `rs.initiate()` 以支援 Transaction（Prisma / Mongoose 必備）。 |
| **Memcached** | `memcached` | `1.6.x` | `11211` | 純命令列參數啟動（`-l 127.0.0.1 -p <port> -m <memMB>`），無磁碟持久化目錄。 |

---

## 3. 系統架構與核心模組

### 3.1 模組分層

```text
Sources/DBDock/
├── App/
│   └── DBDockApp.swift            # SwiftUI 入口：WindowGroup + MenuBarExtra + Settings
├── Models/
│   ├── DatabaseEngineType.swift   # 7 種引擎列舉、預設 Port、圖示與生態元資料
│   ├── SemanticVersion.swift      # 語意化版本解析與比較（供版本適配器使用）
│   ├── BinaryPackage.swift        # 本機/遠端 Binary 模型與 RemoteManifest JSON Schema
│   ├── DatabaseInstance.swift     # 實例中繼資料、狀態、即時資源指標
│   └── AppSettings.swift          # 使用者全域偏好設定
├── Engines/
│   ├── DatabaseEngine.swift       # 統一引擎協定（初始化/設定/啟動/健康檢查/優雅關閉）
│   ├── EngineRegistry.swift       # 引擎驅動註冊表
│   ├── MySQLEngine.swift
│   ├── MariaDBEngine.swift
│   ├── PostgreSQLEngine.swift
│   ├── RedisEngine.swift          # 共用邏輯同時支援 Redis 與 Valkey
│   ├── MongoDBEngine.swift
│   └── MemcachedEngine.swift
├── Core/
│   ├── StoragePaths.swift         # Application Support 目錄與檔案路徑管理
│   ├── PortScanner.swift          # POSIX Socket 檢測、自動跳號與 lsof 衝突查詢
│   ├── ResourceMonitor.swift      # Darwin libproc (proc_pidinfo / proc_pidpath) 監控
│   ├── ProcessManager.swift       # Actor：子行程啟停、日誌串流、PID 接管、優雅關閉
│   ├── BinaryManager.swift        # 雙軌來源：Homebrew 本機掃描 + 遠端 Manifest 管理
│   ├── DownloadManager.swift      # Actor：URLSession 下載、SHA256 校驗、解壓、清除隔離屬性
│   ├── ExternalAppBridge.swift    # NSWorkspace 偵測本機 DB Client 與 Terminal CLI
│   └── InstanceStore.swift        # @MainActor @Observable 狀態中樞與持久化
└── UI/
    ├── MainWindowView.swift       # NavigationSplitView 主介面
    ├── InstanceDetailView.swift   # 實例詳情、快捷操作、即時日誌檢視
    ├── CreateInstanceSheet.swift  # 建立新實例精靈
    ├── VersionManagerView.swift   # 引擎版本中心（下載/清理/引用計數保護）
    ├── MenuBarView.swift          # macOS 選單列 Popover 快速控制
    └── SettingsView.swift         # 原生偏好設定面板
```

### 3.2 核心機制設計

#### A. 行程生命週期與防呆 (`ProcessManager`)
- **啟動流程**：
  1. 檢查目標 Port 是否可用（`PortScanner.isPortAvailable`），若衝突回傳佔用程式名稱與 PID。
  2. 檢查實例資料目錄是否已初始化；若為首次啟動，呼叫 `engine.initialize(...)`。
  3. 產出或更新設定檔（若使用者尚未手動鎖定自訂設定）。
  4. 啟動 `Foundation.Process`，將 `stdout` / `stderr` 同時串流寫入實例 `logs/service.log` 與記憶體環形緩衝區（供 UI 即時顯示）。
  5. 寫入 `run.pid`，並輪詢 `engine.healthCheck(...)` 直到資料庫可接受連線，狀態轉為 `.running`。
- **優雅關閉 (Graceful Shutdown)**：
  - 先執行引擎專屬關閉指令（如 `pg_ctl stop -m fast`）或發送 `SIGTERM`，等待最多 10 秒確保記憶體資料安全寫盤，防止 InnoDB / WAL 損毀；逾時才提示使用者是否強制終止 (`SIGKILL`)。
- **孤兒行程接管 (Orphan Recovery)**：
  - App 啟動時掃描所有實例的 `run.pid`。
  - 透過 `kill(pid, 0)` 與 Darwin `proc_pidpath` 確認該行程仍存活且屬於對應引擎執行檔，若是則直接恢復為 `.running` 狀態並接管控制權。

#### B. 雙軌執行檔管理 (`BinaryManager` + `DownloadManager`)
1. **本機 Homebrew / 自訂路徑探測（立即可用）**：
   - 自動掃描 `/opt/homebrew/opt/`（Apple Silicon）與 `/usr/local/opt/`（Intel），辨識標準與版本化套件（例如 `mysql`、`mysql@8.0`、`mysql@8.4`、`postgresql@14`、`postgresql@16`、`mariadb@10.11`、`redis`、`valkey`、`mongodb-community`、`memcached`）。
   - 解析實際執行檔版本（執行 `--version` / `-V`）並快取結果。
2. **遠端版本中心 (`manifest.json`)**：
   - **架構**：由 CI（GitHub Actions macOS runners）預先將各資料庫依 `arm64` / `x86_64` 打包為 Relocatable `.tar.zst` / `.tar.gz`（透過 `otool` + `install_name_tool` 將所有動態函式庫收攏至 `@loader_path/../lib/` 並簽章）。
   - **安全安裝**：`URLSession` 串流下載 → `CryptoKit.SHA256` 完整性驗證 → 解壓至 `bin/<engine>/<version>/` → 執行 `xattr -dr com.apple.quarantine` 移除隔離屬性。
   - **Rosetta 2 處理**：若版本標註 `requiresRosetta: true`，於 Apple Silicon 機器偵測 `/Library/Apple/usr/share/rosetta/rosetta`，未安裝時提示引導安裝。

#### C. 外部工具整合 (`ExternalAppBridge`)
- 透過 `NSWorkspace.shared.urlForApplication(withBundleIdentifier:)` 自動偵測並提供一鍵開啟：
  - **關聯式工具**：TablePlus、Sequel Ace、DBeaver、Postico、DataGrip
  - **NoSQL 工具**：MongoDB Compass、Another Redis Desktop Manager、Redis Insight
  - **終端機**：Terminal.app、iTerm2、Ghostty、Warp（自動開啟並執行該實例對應版本的 CLI，確保 Client 與 Server 版本一致）

#### D. 開發執行環境依專案自動切換 (`RuntimeAutoSwitch`)
- **機制**：App 啟動時將 zsh hook 寫入 `~/Library/Application Support/DBDock/shell/auto-switch.zsh`（每次覆寫為最新版），並在 `~/.zshrc` 結尾加入一段以 `# >>> KuraTako runtime auto-switch >>>` 標記的載入設定。hook 掛在 `chpwd`，切換目錄時調整該 session 的 `PATH`，不呼叫 `brew link`，App 未開啟時同樣運作。
- **寫入 `~/.zshrc` 的原則**：只以附加方式寫入一次；已存在標記即不再寫入；`~/.zshrc` 為符號連結時寫入其目標而不取代連結；使用者刪除該段後不會自動加回（以 `shell/zshrc-installed` 記錄曾經安裝），僅能由版本管理中心「重新加入」。hook 路徑固定在家目錄下，不隨「自訂資料目錄」改變。
- **版本來源**（由目前目錄往上層尋找，同層依序）：Node.js 為 `.nvmrc` → `.node-version` → `package.json` 的 `engines.node`；PHP 為 `.php-version` → `composer.json` 的 `config.platform.php` → `require.php`。
- **版本比對**：掃描 `opt/node`、`opt/node@*`、`opt/php`、`opt/php@*`，以符號連結指向的 Cellar 版本作為實際版本。版本檔指定的版本，Node.js 放寬為主版本、PHP 放寬為「主.次」版本；npm / Composer 版本條件（`^`、`~`、比較運算子、`x`/`*` 萬用字元、`||`、連字號範圍）則以完整版本比對，取符合條件的最高已安裝版本。`PATH` 使用 `opt/<formula>/bin` 而非 Cellar 路徑，`brew upgrade` 後不會失效。
- **未安裝或無法解析**：顯示提示並使用系統預設版本，不自動安裝。
- **安全**：專案檔案視為不可信輸入。版本字串先通過字元白名單與長度檢查，僅用於樣式比對與整數比較，不經 `eval`、不進入算術運算式，也不原樣輸出無法解析的內容。

---

## 4. 本機檔案與目錄規劃

預設存放於 `~/Library/Application Support/DBDock/`（可於設定中變更根目錄）：

```text
~/Library/Application Support/DBDock/
├── bin/                            # 遠端下載的獨立執行檔（同版本多實例共用）
│   ├── mysql/8.4.3/
│   ├── postgresql/17.2/
│   └── redis/7.4.1/
├── cache/
│   └── manifest.json               # 遠端版本清單快取
├── instances/                      # 每個實例完全獨立，刪除即乾淨移除
│   └── <UUID>/
│       ├── meta.json               # 實例設定與狀態中繼資料
│       ├── data/                   # 資料庫實體檔案（datadir / PGDATA / dbpath）
│       ├── config/                 # my.cnf / postgresql.conf / redis.conf / mongod.conf
│       ├── logs/                   # service.log / error.log
│       └── run.pid                 # 運行中行程 PID
├── shell/
│   └── auto-switch.zsh             # PHP / Node.js 依專案自動切換的 zsh hook（固定位於預設目錄）
└── settings.json                   # 全域偏好設定
```

---

## 5. 介面設計 (UI/UX)

1. **Menu Bar Popover (`MenuBarExtra`)**
   - 頂部：執行中實例數摘要 + `Start All` / `Stop All` 按鈕
   - 中間：實例列表（狀態指示燈、引擎圖示、實例名稱、版本、Port、啟停開關、一鍵複製 Connection URL）
   - 底部：開啟主視窗、版本管理中心、結束 App
2. **主視窗 (`NavigationSplitView`)**
   - **側邊欄**：所有實例清單（顯示引擎色標、版本、Port、運行狀態燈），底部提供 `+ 新增實例` 與 `版本中心` 入口。
   - **詳情區**：
     - 標頭：實例名稱、引擎/版本/來源徽章、Port、PID、記憶體用量、主操作按鈕（Start / Stop / Restart）
     - 快捷列：`Copy URL`、`Open CLI`、`Open in DB Client`、`Edit Config`、`Reveal in Finder`、`Delete`
     - 分頁檢視：**總覽與連線資訊** / **即時日誌 (Live Logs)**（支援關鍵字篩選與清空）
3. **新增實例 Sheet (`CreateInstanceSheet`)**
   - 步驟流暢呈現於單一表單：選引擎 → 選版本（優先列出本機已偵測與已下載版本，亦可直跳版本中心下載）→ 實例名稱 → Port（自動填入下一個未衝突 Port）→ 引擎專屬選項（如 MongoDB 單節點 Replica Set、自訂帳密）。
4. **版本管理中心 (`VersionManagerView`)**
   - 依引擎分類顯示 `已安裝 (本機 Homebrew)`、`已下載 (DBDock 管理)`、`可下載 (遠端清單)`。
   - 顯示每個版本佔用磁碟空間與**實例引用數**，防止誤刪仍被實例綁定的版本。

---

## 6. 安全、效能與可靠性規範

- **網路預設安全**：所有產生的資料庫設定檔預設僅監聽 `127.0.0.1`（不對區網開放）。
- **不可信的專案檔案**：依專案自動切換讀取的 `.nvmrc`、`package.json`、`composer.json` 等內容不得被當成指令執行（見 3.2 D）。
- **版本升級防呆**：
  - 同主版本小更新（如 PostgreSQL `16.2` → `16.4`）允許原地切換 Binary。
  - 跨主版本（如 MySQL `5.7` → `8.4`、PostgreSQL `15` → `17`）禁止直接掛載舊資料夾，未來 Phase 3 提供「Dump → 新實例 → Restore」安全遷移精靈。
- **分發與簽章**：發佈時使用 Developer ID Application 簽章 + Hardened Runtime + `notarytool` 公證，打包為 `.dmg`。

---

## 7. 開發里程碑 (Roadmap)

- **Phase 1（目前實作骨架）**：
  - macOS SwiftUI App 完整專案架構（MenuBarExtra + 主視窗 + Settings + Version Center）
  - 7 種引擎驅動完整實作（MySQL / MariaDB / PostgreSQL / Redis / Valkey / MongoDB / Memcached）
  - `ProcessManager`（啟動、優雅關閉、孤兒 PID 接管、日誌串流）、`PortScanner`、`ResourceMonitor`
  - 雙軌 `BinaryManager`（本機 Homebrew 自動探測 + 遠端 `manifest.json` 載入與 `DownloadManager` 下載校驗解壓框架）
  - `ExternalAppBridge`（偵測本機 DB Client 與 Terminal CLI）
- **Phase 2（版本打包自動化）**：
  - 建立 GitHub Actions macOS CI 腳本，定期打包各資料庫 Relocatable Tarballs 與發佈正式 `manifest.json`
  - 補上資料庫內建維護操作：建立/刪除 Schema、一鍵匯入/匯出 `.sql`、一鍵重設 root 密碼
- **Phase 3（進階開發者體驗）**：
  - 資料快照 (Snapshot) 與還原（APFS Clonefile 零耗時瞬間快照！）
  - 跨主版本安全遷移精靈（Dump & Restore）
  - Sparkle 自動更新與正式 Notarized `.dmg` 發行流程
