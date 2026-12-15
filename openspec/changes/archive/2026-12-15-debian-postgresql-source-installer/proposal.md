# Proposal

## Why

在 Debian 伺服器上從原始碼編譯並部署 PostgreSQL，通常需要手動安裝大量相依套件、下載與驗證原始碼壓縮檔、調整編譯參數、建立 `postgres` 系統帳號、初始化資料庫叢集並註冊 `systemd` 服務，流程繁瑣且容易因人為疏漏或重複執行而覆蓋既有資料。本專案提供一支純 Bash 的一條龍安裝腳本，讓使用者執行後即可安全完成編譯、初始化與服務啟動，並在重跑或中斷復原時自動保護既有安裝與資料目錄。

## What Changes

- 新增純 Bash 一條龍安裝主腳本 `install-pg.sh` 與模組化函式庫 `lib/`（支援 Debian 12 / 13 含 `systemd` 環境）。
- 實作依主版本隔離（方案 A）的目錄與服務佈局：`/usr/local/pgsql/<major>`、`/var/lib/postgresql/<major>/data`、`postgresql-<major>.service` 及 `/etc/profile.d/postgresql-<major>.sh`。
- 實作檢查點驅動的冪等與防覆蓋保護：重複使用通過 SHA256 校驗的快取原始碼、同版本已安裝時跳過編譯、不同版本衝突時直接中止、`$PGDATA` 非空或含 `PG_VERSION` 時跳過 `initdb`，以及保留既有 `systemd` unit 與 profile 設定。
- 實作安全預設認證（選項 1）：預設採本機 `peer`、TCP `scram-sha-256` 與僅監聽 `localhost`，並支援選配 `--env-file`（隨附 `.env.example` 與 `.gitignore` 排除 `.env`）以安全暫存檔傳入超級使用者密碼。
- 支援 `--dry-run` 預覽模式、Autotools 完整編譯（含 `contrib` 擴充模組）與選配 `--with-llvm`。
- 新增純 Bash 單元測試套件 `tests/test_installer.sh` 與使用說明 `README.md`。

## Capabilities

### New Capabilities

- `postgresql-source-installer`: 在 Debian 系統上透過純 Bash 腳本一條龍從官方原始碼下載校驗、編譯安裝、初始化資料庫叢集並註冊啟動主版本隔離的 PostgreSQL `systemd` 服務，同時具備冪等重跑與防覆蓋保護。

### Modified Capabilities

## Impact

- **新增檔案**：`install-pg.sh`、`lib/*.sh`、`tests/test_installer.sh`、`.env.example`、`.gitignore`、`README.md`（不影響任何既有程式碼）。
- **執行期系統需求**：目標主機需為具備 `root`/`sudo` 權限與 `systemd` 的 Debian 12 / 13 環境，並於下載與安裝編譯相依套件階段具備網路連線。
