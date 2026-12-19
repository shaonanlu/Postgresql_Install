# Tasks

## 1. 升級核心模組與單元測試

- [x] 1.1 建立 `lib/upgrade.sh`：實作 `update-pg.sh` 專用 CLI 參數解析（含 `--cleanup-backup`）、`compare_minor_upgrade` 版本資格比對、`compute_backup_prefix` 備份路徑防碰撞、同檔案系統 staging 目錄 `DESTDIR` 預編譯函式、`atomic_swap_prefix` 與 `rollback_prefix` 原子切換／回滾函式，以及啟動後 `systemctl is-active`、`pg_isready`、`psql` 版本驗證流程；執行 `bash -n lib/upgrade.sh` 驗證語法正確。
- [x] 1.2 於 `tests/test_installer.sh` 新增 `lib/upgrade.sh` 單元測試（涵蓋 `compare_minor_upgrade` 同版／升級／降版／跨主版、`compute_backup_prefix` 防碰撞、`atomic_swap_prefix` 切換與備份保留、`rollback_prefix` 還原與 `PGDATA` 零更動），執行 `./tests/test_installer.sh` 全數通過。

## 2. 主進入點腳本、文件與回歸驗證

- [x] 2.1 建立可執行主腳本 `update-pg.sh`（串接 `lib/` 模組、全域 `trap cleanup_on_exit`、`--dry-run` 預覽、成功後備份保留或 `--cleanup-backup` 清理），並驗證 `./update-pg.sh --help` 與 `./update-pg.sh --dry-run` 行為正確且無副作用。
- [x] 2.2 更新 `README.md`（補充 `update-pg.sh` 小版本更新、自動回滾與 `--cleanup-backup` 說明）與 `todo.md`（勾選小版更新項目並新增「跨主版本升級 `pg_upgrade`」為後期 P3 待辦）。
- [x] 2.3 執行完整回歸驗證：`bash -n install-pg.sh update-pg.sh lib/*.sh tests/*.sh`、`./tests/test_installer.sh` 全數通過，以及 `./update-pg.sh --help` 確認無誤。
