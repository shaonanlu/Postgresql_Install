# Debian PostgreSQL 原始碼一條龍安裝腳本

純 Bash 撰寫的自動化安裝工具，可在 Debian 12 / 13（含 `systemd`）環境從 PostgreSQL 官方原始碼下載、SHA256 校驗、編譯安裝（含 `contrib` 擴充模組）、建立 `postgres` 系統帳號、初始化資料庫叢集並註冊啟動 `systemd` 服務。

## 適用環境與需求

- **作業系統**：Debian 12 (Bookworm) / Debian 13 (Trixie)，需以 `systemd` 開機。
- **權限**：實際安裝需 `root` 或 `sudo` 權限（`--dry-run` 可於一般使用者權限下預覽）。
- **支援版本**：PostgreSQL `15.x` 以上（預設為 `17.12`）。

## 方案選擇：官方 PGDG APT 庫 vs 原始碼安裝

PostgreSQL 官方有維護 **PGDG APT 套件庫**（`apt.postgresql.org`），在 Debian 12 / 13 上可直接透過 `apt` 安裝、進行小版更新、安裝第三方擴充（如 `postgresql-17-pgvector`、`postgresql-17-postgis-3`），並搭配 `postgresql-common` 工具（`pg_lsclusters`、`pg_ctlcluster`、`pg_upgradecluster`）管理叢集與跨主版升級：

```bash
sudo apt update
sudo apt install -y postgresql-common
sudo /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh
sudo apt install -y postgresql-17
```

兩種方式的實務取捨如下：

| 比較面向 | 官方 PGDG APT 庫 | 本專案原始碼編譯 (`install-pg.sh` / `update-pg.sh`) |
| :--- | :--- | :--- |
| **安裝與更新速度** | 秒級完成，`apt upgrade` 自動追上安全修補 | 需下載並本機編譯（數分鐘） |
| **版本控制彈性** | 預設追蹤各主版本**最新小版**（鎖定特定舊小版較不便） | 可精準指定任意官方釋出小版（如 `17.12`） |
| **編譯客製化** | 固定官方建置參數 | 可自由調整 `./configure` 旗標（如 `--with-llvm`、套用 patch） |
| **擴充生態** | 直接 `apt install postgresql-<ver>-<ext>` | 內含 `contrib`，第三方擴充需另行編譯 |
| **系統整合** | 透過 `postgresql-common` 管理（`/etc/postgresql/`） | 獨立乾淨路徑（`/usr/local/pgsql/<major>`、`postgresql-<major>.service`） |

**實務建議**：
- 一般 Debian 正式／開發伺服器且無特殊編譯參數需求時，**官方 PGDG APT 庫**維護成本最低。
- 有「鎖定特定小版、自訂編譯選項、脫離 `postgresql-common` 封裝、或內網離線建置」需求時，建議使用本專案的原始碼安裝腳本。
- 若兩者需裝在**同一台機器**，本專案已依主版本隔離目錄與服務名稱，不會覆蓋 APT 套件，但請錯開監聽埠號（例如本專案改用 `--port 5433`）。

## 快速使用

```bash
# 1. 先以 --dry-run 預覽檢查結果與預計執行步驟（不修改系統）
./install-pg.sh --dry-run

# 2. 使用預設版本 (17.12) 一條龍安裝並啟動服務
sudo ./install-pg.sh

# 3. 安裝特定版本並指定不同埠號（例如多主版本並存）
sudo ./install-pg.sh --version 18.7 --port 5433
```

安裝完成後可使用本機 `peer` 認證登入：

```bash
sudo -u postgres /usr/local/pgsql/17/bin/psql -p 5432
```

## 目錄與服務佈局（依主版本隔離）

為避免與 Debian APT 套件（`postgresql.service`）衝突並支援多主版本同機並存，所有路徑皆依主版本 `<major>` 隔離：

| 項目 | 預設路徑 / 名稱 |
| :--- | :--- |
| 安裝目錄 (`--prefix`) | `/usr/local/pgsql/<major>` |
| 資料目錄 (`--data-dir`) | `/var/lib/postgresql/<major>/data` |
| `systemd` 服務 | `postgresql-<major>.service`（`/etc/systemd/system/postgresql-<major>.service`） |
| `PATH` 環境設定 | `/etc/profile.d/postgresql-<major>.sh` |
| 動態函式庫設定 | `/etc/ld.so.conf.d/postgresql-<major>.conf` |
| 原始碼快取目錄 (`--cache-dir`) | `/var/cache/postgresql-source-installer` |

## CLI 參數一覽

| 參數 | 說明 |
| :--- | :--- |
| `--version <ver>` | 指定 PostgreSQL 版本（`major.minor`，最低支援 `15.x`，預設 `17.12`） |
| `--prefix <dir>` | 自訂安裝路徑 |
| `--data-dir <dir>` | 自訂 `PGDATA` 資料目錄 |
| `--port <port>` | 指定監聽 TCP 埠號（預設 `5432`） |
| `--env-file <file>` | 載入選配 `.env` 組態檔（優先序：`CLI > .env > 預設值`） |
| `--cache-dir <dir>` | 自訂原始碼壓縮檔快取目錄 |
| `--with-llvm` | 啟用 LLVM JIT 編譯支援（會額外安裝 `llvm-dev` 與 `clang`） |
| `--keep-build-dir` | 結束後保留 `/tmp/pg-build-*` 暫存編譯目錄供除錯 |
| `--dry-run` | 預覽所有檢查與預計動作，不修改系統任何狀態 |
| `--help`, `-h` | 顯示說明訊息 |

## 選配 `.env` 與安全認證

- **預設組態**：`initdb` 預設採用本機 `peer` 認證、TCP `scram-sha-256` 認證，以及 `listen_addresses = 'localhost'`，無須建立 `.env` 即可安全啟用。
- **透過 `.env` 設定超級使用者密碼**：可複製 `.env.example` 為 `.env`（`.gitignore` 已預設排除 `.env`，請勿將含密碼的檔案提交至版控）：

```bash
cp .env.example .env
chmod 600 .env
# 編輯 .env 設定 PG_SUPERUSER_PASSWORD 等參數
sudo ./install-pg.sh --env-file .env
```

腳本採用白名單鍵值對解析（不執行 `source`），並將密碼寫入權限 `0600`、擁有者為 `postgres` 的暫存檔，透過 `initdb --pwfile` 讀取後立即刪除（並由 `trap` 確保中斷時同步清除）。

## 重跑與防覆蓋保護

- **原始碼快取**：若快取目錄已有對應版本 `.tar.bz2` 且通過 `.sha256` 校驗，會直接重用；若校驗失敗則立即中止且不解壓。
- **既有安裝**：若 `$PREFIX/bin/postgres` 已存在且為**完全相同版本**，會自動跳過編譯直接驗證後續步驟；若為**不同版本**，則立即中止絕不覆蓋。
- **既有資料目錄**：若 `$PGDATA` 非空或已包含 `PG_VERSION`，會跳過 `initdb` 以保護既有資料庫。
- **既有設定檔**：若 `systemd` unit 或 `/etc/profile.d/` 檔案已存在，會保留原檔內容不覆蓋。

## 小版本安全更新 (`update-pg.sh`)

針對已透過本專案安裝的同主版本 PostgreSQL（例如 `17.12 -> 17.13`），請使用獨立的 `update-pg.sh`（`install-pg.sh` 會維持絕不覆蓋、絕不停服的保護行為）：

```bash
# 1. 先預覽更新計畫（不修改系統）
./update-pg.sh --version 17.13 --dry-run

# 2. 執行同主版本小版安全更新（預設保留舊版備份 ${PREFIX}.bak-<old>）
sudo ./update-pg.sh --version 17.13

# 3. 驗證通過後自動刪除舊版備份
sudo ./update-pg.sh --version 17.13 --cleanup-backup
```

更新流程會先在同檔案系統暫存目錄以 `DESTDIR` 完成預編譯（**編譯期零停機**），確認成功後才短暫停服執行原子切換、執行 `ldconfig` 並啟動驗證（`systemctl is-active`、`pg_isready` 與 `SELECT version();`）；若啟動或驗證失敗將**自動回滾**至舊版目錄且全程不動 `$PGDATA`。跨主版本或降版請求會直接中止。

## 開發與測試

```bash
# 語法檢查
bash -n install-pg.sh update-pg.sh lib/*.sh tests/*.sh

# 執行純 Bash 單元測試
./tests/test_installer.sh
```
