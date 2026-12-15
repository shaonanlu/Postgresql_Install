# Tasks

## 1. PGDATA 權限與嚴格 umask 防護實作

- [x] 1.1 修改 `lib/cluster.sh`：於 `is_pgdata_initialized` 檢查不可讀／不可穿越目錄時輸出警告並回傳受保護（0）；新增 `prepare_pgdata_dir` 於子行程 `umask 022` 下建立可穿越上層目錄（`0755`）並設定目標目錄為 `0700`（root 下 `chown postgres:postgres`）且由 `init_postgres_cluster` 呼叫；執行 `bash -n lib/cluster.sh` 驗證語法正確。
- [x] 1.2 於 `tests/test_installer.sh` 新增不可讀 `PGDATA` 保護測試（驗證 `chmod 000` 目錄回傳受保護並輸警告）與嚴格 `umask 077` 下呼叫 `prepare_pgdata_dir` 測試（驗證新建上層目錄為 `755` 且目標目錄為 `700`），並執行 `./tests/test_installer.sh` 全數通過。

## 2. 待辦更新與回歸驗證

- [x] 2.1 在 `todo.md` 勾選「修補 `PGDATA` 權限與嚴格 `umask` 邊界情境」項目，並執行 `bash -n install-pg.sh lib/*.sh tests/*.sh` 與 `./tests/test_installer.sh` 確認全數通過。
