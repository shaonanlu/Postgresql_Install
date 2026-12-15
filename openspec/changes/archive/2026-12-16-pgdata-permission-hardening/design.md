# Design

## Context

`lib/cluster.sh` 中的 `is_pgdata_initialized` 與 `init_postgres_cluster` 在一般開發測試下運作正常，但在嚴格 `umask` 環境與非 root `--dry-run` 檢視既有 `0700 postgres:postgres` 資料目錄時存在權限邊界盲點（動機見 [proposal.md](proposal.md)，合約見 [spec.md](specs/postgresql-source-installer/spec.md)）。

## Goals / Non-Goals

**Goals:**
- 確保不可讀或不可穿越的既有 `$PGDATA` 目錄一律被保守判為受保護狀態。
- 確保新建 `$PGDATA` 時，所有新建立的中繼上層目錄權限為 `0755`（可被 `postgres` 穿越），且不影響已存在的系統目錄權限或全域 `umask`。

**Non-Goals:**
- 不主動修改系統上既有的自訂父目錄權限（例如管理員刻意設為 `0700` 的既有 `/srv`）。

## Decisions

1. **`is_pgdata_initialized` 前置不可讀檢查**：
   - 在確認 `[[ -d "$data_dir" ]]` 後、執行 `ls -A` 之前，先檢查 `[[ ! -r "$data_dir" || ! -x "$data_dir" ]]`。
   - 若不可讀或不可穿越，透過 `log_warn` 輸出提示（提示可能為既有受保護目錄，建議以 `sudo` 檢視）並直接回傳 `0`（視為受保護）。
2. **`prepare_pgdata_dir <data_dir> [owner]` 子行程 `umask 022` 建立父目錄**：
   - 使用 `( umask 022 && mkdir -p "$(dirname "$data_dir")" )`，讓新建中繼目錄具 `0755` 穿越權限且不改變呼叫端 shell 的 `umask`。
   - 隨後建立 `"$data_dir"`、設定 `chmod 0700 "$data_dir"`，並於 `EUID == 0` 且指定 `owner` 時執行 `chown "${owner}:${owner}" "$data_dir"`。

## Risks / Trade-offs

- **既有父目錄權限不足** → 若使用者指定一個「已存在且權限為 `0700 root:root`」的父目錄，`umask 022` 不會更動既有目錄；此為刻意保留的安全邊界，避免意外放寬既有系統目錄權限。
