# Tasks

## 1. 專案骨架與安全性設定

- [x] 1.1 建立專案目錄結構（`lib/`、`tests/`）、`.gitignore`（排除 `.env` 與暫存下載快取）及 `.env.example`（列出支援的選配組態鍵與安全註解），並驗證 `.gitignore` 與 `.env.example` 存在且不含真實密碼。
- [x] 1.2 建立 `lib/common.sh`（日誌輸出、錯誤中止、`trap` 清理註冊器與安全執行包裝函式），並以 `bash -n lib/common.sh` 驗證語法正確。

## 2. CLI 與安全 `.env` 組態解析

- [x] 2.1 建立 `lib/cli.sh` 實作 CLI 旗標解析（`--version`、`--prefix`、`--data-dir`、`--port`、`--env-file`、`--cache-dir`、`--with-llvm`、`--keep-build-dir`、`--dry-run`、`--help`）、白名單 `.env` 解析器（不直接 `source`）、`CLI > .env > 預設值` 優先序合併、PG >= 15 版本檢核與方案 A 主版本隔離路徑推導，並於 `tests/test_installer.sh` 加入對應單元測試執行通過。

## 3. Pre-flight 環境與埠號檢查

- [x] 3.1 建立 `lib/preflight.sh` 實作 Debian 作業系統識別、root 權限檢查（`--dry-run` 下改為提示）、`systemd` 可用性檢查、可用磁碟空間檢查與 TCP 埠號衝突偵測（含辨識同版服務已啟動情況），並於 `tests/test_installer.sh` 加入可模擬輸出之單元測試執行通過。

## 4. 原始碼下載校驗與編譯安裝

- [x] 4.1 建立 `lib/build.sh` 實作 `apt-get` 編譯相依套件安裝（含選配 LLVM）、官方 tarball 與 `.sha256` 下載與快取重用、SHA256 校驗中止保護、`$PREFIX/bin/postgres` 同版跳過／異版中止保護，以及 Autotools `./configure` + `make world-bin` / `make install-world-bin`（含 `contrib`）與暫存編譯目錄 `trap` 清理，並於 `tests/test_installer.sh` 加入快取驗證與既有二進位版本比對單元測試執行通過。

## 5. 資料庫叢集初始化與 `systemd` / `PATH` 整合

- [x] 5.1 建立 `lib/cluster.sh` 實作 `postgres` 系統帳號／群組建立、`$PGDATA` 非空或含 `PG_VERSION` 跳過 `initdb` 保護、預設 `peer` + `scram-sha-256` 與 `listen_addresses = 'localhost'` 設定，以及 `--env-file` 密碼透過 `0600` 暫存檔 + `--pwfile` + `trap` 刪除傳遞，並於 `tests/test_installer.sh` 加入叢集狀態偵測與密碼暫存檔權限／清理單元測試執行通過。
- [x] 5.2 建立 `lib/service.sh` 實作 `/etc/systemd/system/postgresql-<major>.service`（`Type=notify`）與 `/etc/profile.d/postgresql-<major>.sh` 產生、既有檔案保留不覆蓋保護、`daemon-reload` 與服務啟動／健康狀態確認，並於 `tests/test_installer.sh` 加入 unit/profile 保留與內容產生單元測試執行通過。

## 6. 主進入點腳本與整合驗證

- [x] 6.1 建立可執行主腳本 `install-pg.sh`，串接 `lib/` 各模組與全域 `trap` 清理、支援 `--dry-run` 完整預覽輸出，並驗證 `./install-pg.sh --help` 與 `./install-pg.sh --dry-run` 在非 root 環境可正常輸出且無任何檔案副作用。
- [x] 6.2 撰寫 `README.md`（說明適用環境、快速安裝、方案 A 目錄與服務佈局、`.env` 選配安全用法、重跑保護機制與 `--dry-run` 範例），並確認文件中所有指令與旗標與實作一致。
- [x] 6.3 執行完整驗證：`bash -n install-pg.sh lib/*.sh tests/*.sh`、執行 `./tests/test_installer.sh` 全數通過，以及若系統有安裝 `shellcheck` 則執行 `shellcheck -x install-pg.sh lib/*.sh tests/*.sh` 確認零警告。
