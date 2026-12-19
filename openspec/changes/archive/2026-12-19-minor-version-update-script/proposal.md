# Proposal

## Why

目前 `install-pg.sh` 為防誤覆蓋而刻意拒絕任何版本差異，使用者在同主版本釋出安全修補小版（如 `17.12 -> 17.13`）時缺乏自動化更新與回滾機制。將更新職責獨立於 `update-pg.sh` 並共用 `lib/*.sh`，可維持 `install-pg.sh` 絕不停服、絕不覆蓋的安全定位，同時提供低停機時間、可驗證、可自動回滾的小版更新能力。

## What Changes

- 新增獨立主腳本 `update-pg.sh` 與升級模組 `lib/upgrade.sh`，共用現有 `lib/{common,cli,preflight,build,service}.sh`。
- 實作同主版本遞增檢查：拒絕不存在既有安裝、跨主版本或降版；同版本時冪等結束且不停服。
- 實作 `DESTDIR` 離線預編譯、停服原子切換（備份舊目錄為 `${PREFIX}.bak-<old>`）、`ldconfig`、重啟後健康驗證（`systemctl is-active` + `pg_isready` + `SELECT version()`）及失敗自動回滾。
- 預設保留舊版備份目錄並提示手動清理指令，另提供 `--cleanup-backup` 選用旗標；支援 `--dry-run` 預覽。
- 擴充 `tests/test_installer.sh` 單元測試，並更新 `README.md` 與 `todo.md`（將跨主版本 `pg_upgrade` 納入後期 P3 待辦）。

## Capabilities

### New Capabilities

- `postgresql-minor-updater`: 提供 Debian 系統上針對既由原始碼安裝之 PostgreSQL 執行同主版本小版安全更新（預編譯、原子切換、連線驗證與失敗自動回滾）的能力。

### Modified Capabilities

## Impact

- **新增檔案**：`update-pg.sh`、`lib/upgrade.sh`。
- **更新檔案**：`tests/test_installer.sh`、`README.md`、`todo.md`（不改變 `install-pg.sh` 既有防覆蓋行為與 CLI 介面）。
