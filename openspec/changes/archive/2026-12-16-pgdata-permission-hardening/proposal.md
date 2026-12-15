# Proposal

## Why

在實機環境中有兩個 `PGDATA` 權限邊界問題：(1) 系統設定嚴格 `umask`（如 `0027` 或 `0077`）時，`mkdir -p "$PG_DATA_DIR"` 新建的上層目錄會禁止 `postgres` 帳號穿越，導致 `initdb` 報 `Permission denied`；(2) 一般使用者執行 `--dry-run` 時，既有的 `0700 postgres:postgres` 資料目錄無法由 `ls -A` 讀取，會被誤判為空目錄而誤報將執行 `initdb`。

## What Changes

- 修改 `lib/cluster.sh`：`is_pgdata_initialized` 遇到存在但無讀取或穿越權限的目錄時，保守回傳受保護並輸出明確警告；新增 `prepare_pgdata_dir` 函式以 `( umask 022 && mkdir -p "$(dirname "$data_dir")" )` 建立可穿越上層目錄，並確保 `$PGDATA` 本身為 `0700`。
- 擴充 `tests/test_installer.sh`：補上不可讀目錄保護與嚴格 `umask 077` 下建立 `PGDATA` 的純 Bash 單元測試。
- 更新 `todo.md` 勾選對應的 P1 項目。

## Capabilities

### New Capabilities

### Modified Capabilities

- `postgresql-source-installer`: 強化 `Idempotent Cluster Initialization and Secure Authentication`，涵蓋不可讀既有 `PGDATA` 保守保護與嚴格 `umask` 下可穿越上層目錄建立。

## Impact

- **受影響檔案**：`lib/cluster.sh`、`tests/test_installer.sh`、`todo.md`（無外部 CLI 介面或路徑配置之破壞性變更）。
