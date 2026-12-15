# Design

## Context

本專案為全新的純 Bash 工具，目標是在 Debian 12 / 13（含 `systemd`）環境提供一條龍從原始碼編譯與部署 PostgreSQL 的能力（動機詳見 [proposal.md](proposal.md)）。行為合約已定義於 [spec.md](specs/postgresql-source-installer/spec.md)。

本機測試環境具備 GNU Bash 5.2、`curl` 與 `sha256sum`，未預裝 `shellcheck`、`bats` 或 `docker`，因此腳本架構須能將純函式邏輯與系統副作用分離，以便在無 `root` 權限的開發機上以純 Bash 單元測試驗證核心邏輯。

## Goals / Non-Goals

**Goals:**
- 以零額外執行環境依賴的純 Bash（`set -euo pipefail`）實作完整安裝流程。
- 透過模組化設計讓純函式（版本解析、路徑推導、`.env` 解析、狀態檢查）可獨立測試。
- 支援依主版本隔離的多版本並存（方案 A）、安全預設組態（選項 1）與完整冪等保護。

**Non-Goals:**
- 不支援非 Debian 發行版或無 `systemd` 的容器環境自動啟動服務。
- 不實作既有資料庫叢集的自動 `pg_upgrade` 遷移或移除反安裝功能。
- 不預設啟用 `--with-llvm`（JIT），僅保留選用旗標以維持輕量相依。

## Decisions

### 1. 模組化純 Bash 架構
- **選擇**：將進入點 `install-pg.sh` 與六個職責單一的函式庫拆分於 `lib/`（`common.sh`、`cli.sh`、`preflight.sh`、`build.sh`、`cluster.sh`、`service.sh`）。
- **理由**：相較單一巨大腳本，模組化可讓單元測試直接 `source` 各模組並測試純函式，同時維持單純以 `bash` 執行的零依賴優勢（無需 Python 或 Go）。

### 2. 依主版本隔離的佈局（方案 A）
- **選擇**：預設採用 `/usr/local/pgsql/<major>`、`/var/lib/postgresql/<major>/data`、`postgresql-<major>.service` 與 `/etc/profile.d/postgresql-<major>.sh`，預設版本 `17.12`（支援 15+），預設埠號 `5432`。
- **理由**：避免與 Debian APT 套件的 `/etc/postgresql/` 或 `postgresql.service` 衝突，並允許同機透過不同 `--port` 並存多套主版本；相較固定路徑（方案 B），升級或測試新版本更安全。

### 3. 採用 Autotools 編譯工具鏈
- **選擇**：使用 `./configure` 搭配 `make -j"$(nproc)" world-bin` 與 `make install-world-bin`（含 `contrib` 擴充模組），預設旗標為 `--with-openssl --with-icu --with-readline --with-zlib --with-lz4 --with-zstd --with-systemd`，並提供 `--with-llvm` 選配。
- **理由**：Autotools 在 PostgreSQL 15–18 皆穩定支援且不需額外安裝 `meson`/`ninja`；`world-bin` 可一併安裝常用擴充模組並略過耗時的 SGML 文件編譯。

### 4. 檢查點驅動的冪等狀態機與 `trap` 清理
- **選擇**：每階段執行前先驗證實際系統狀態，絕不覆蓋既有產物：
  ```text
  [Tarball Cache] --(SHA256 OK)--> Reuse
         | (Miss)
         v
  Download + Verify --> [$PREFIX/bin/postgres] --(Same ver)--> Skip build
                               | (Diff ver) --> Abort
                               | (Missing)  --> Configure + Make + Install
                                                      |
                                                      v
                       [$PGDATA non-empty / PG_VERSION] --(Yes)--> Skip initdb
                               | (No)
                               v
                       initdb (peer + scram-sha-256) --> [systemd unit & profile.d]
                                                          (Preserve if exists; ensure active)
  ```
- **清理機制**：使用 `trap` 於結束或中斷時自動刪除暫存編譯目錄（除非指定 `--keep-build-dir`）以及密碼暫存檔。

### 5. 安全 `.env` 解析與密碼傳遞（選項 1）
- **選擇**：預設不強制 `.env`，採本機 `peer` 認證與僅監聽 `localhost`；若傳入 `--env-file`，以白名單鍵值對解析器讀取（僅允許 `PG_VERSION`、`PG_PREFIX`、`PG_DATA_DIR`、`PG_PORT`、`PG_CACHE_DIR`、`PG_SUPERUSER_PASSWORD`、`PG_WITH_LLVM`），**不使用 `source` 直接執行**，避免任意 shell 指令注入。
- **密碼傳遞**：當設定 `PG_SUPERUSER_PASSWORD` 時，寫入權限 `0600` 且擁有者為 `postgres` 的暫存檔，以 `initdb --pwfile` 讀取後立即透過 `trap` 刪除。隨專案附上 `.env.example`，並於 `.gitignore` 排除 `.env`。

### 6. 測試與驗證策略
- **選擇**：撰寫純 Bash 測試腳本 `tests/test_installer.sh`，驗證參數優先序、版本校驗、`.env` 安全解析、檢查點偵測函式與 `--dry-run` 輸出，並搭配 `bash -n` 進行全檔案語法檢查；若執行環境有安裝 `shellcheck` 則一併執行靜態分析。

## Risks / Trade-offs

- **[Debian 12/13 相依套件名稱差異]** → 於 `lib/build.sh` 集中定義相依套件清單（`build-essential`、`pkg-config`、`libssl-dev`、`libicu-dev`、`libreadline-dev`、`zlib1g-dev`、`liblz4-dev`、`libzstd-dev`、`libsystemd-dev`），並在 `--with-llvm` 時額外檢查 `llvm-dev` 與 `clang`。
- **[`postgres` 使用者無法讀取 `root` 建立的 `--pwfile`]** → 建立密碼暫存檔後明確設定 `chmod 0600` 與 `chown postgres:postgres`，再以 `runuser -u postgres` 執行 `initdb`。
- **[精簡環境缺少 `ss` 指令導致埠號偵測失敗]** → `lib/preflight.sh` 優先使用 `ss -H -ltn`，若不存在則退回 `lsof` 或提示無法檢查，並於目標埠號已被本機同版同資料目錄之執行中 `postgresql-<major>.service` 佔用時正確辨識為已啟動狀態而非衝突。
- **[`Type=notify` 依賴 `libsystemd-dev`]** → 將 `libsystemd-dev` 與 `--with-systemd` 列為預設必要設定，避免 `systemd` 無法偵測服務就緒。
