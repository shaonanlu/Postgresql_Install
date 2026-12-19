# Design

## Context

`install-pg.sh` 的核心設計保證為「冪等且絕不覆蓋既有版本、絕不主動停服」。為了在不破壞此承諾的前提下支援同主版本小版安全更新（例如 `17.12 -> 17.13`），採方案 B 獨立建立 `update-pg.sh` 與 `lib/upgrade.sh`，並共用既有 `lib/{common,cli,preflight,build,service}.sh`（動機見 [proposal.md](proposal.md)，合約見 [spec.md](specs/postgresql-minor-updater/spec.md)）。

## Goals / Non-Goals

**Goals:**
- 透過 `DESTDIR` 預編譯實現「編譯期零停機」，將停機窗口縮短至目錄原子切換與服務重啟的數秒。
- 避免覆寫執行中二進位檔造成 `Text file busy`，並在啟動或連線驗證失敗時自動回滾至舊版目錄。
- 抽離純函式（版本比對、目錄原子切換、回滾）以利無 `root` 環境下的單元測試。

**Non-Goals:**
- 不處理跨主版本升級（`pg_upgrade` 另列 `todo.md` P3 後期規劃）。
- 不修改 `$PGDATA` 內的資料或組態檔。
- 不支援降版操作。

## Decisions

1. **獨立入口與重用策略**：
   - 新增 `update-pg.sh` 與 `lib/upgrade.sh`，共用 `lib/common.sh`、`lib/cli.sh`（`load_env_file`、`parse_pg_version`、`validate_port`）、`lib/preflight.sh`、`lib/build.sh`（`install_build_dependencies`、`fetch_and_verify_source`、`build_configure_args`、`parse_postgres_binary_version`）。
   - `update-pg.sh` 在 `lib/upgrade.sh` 實作獨立參數解析函式（支援 `--cleanup-backup`），避免改動 `install-pg.sh` 的既有參數介面。

2. **純函式版本資格比對 (`compare_minor_upgrade`)**：
   - 輸入 `<installed_ver> <target_ver>`，以十進位整數比對 `major` 與 `minor`，輸出：`upgrade`、`same`、`downgrade`、`major_mismatch` 或 `invalid`。

3. **同檔案系統 `DESTDIR` 暫存安裝**：
   - 使用 `./configure --prefix="$PG_PREFIX"` 確保執行檔內嵌正確的 `rpath` 與 `sharedir`。
   - `staging_root` 建立於 `$(dirname "$PG_PREFIX")` 底下（同一個檔案系統），執行 `make install-world-bin DESTDIR="$staging_root"` 後，`${staging_root}${PG_PREFIX}` 與 `$PG_PREFIX` 必處於同一檔案系統，使 `mv` 成為原子性 `rename`。

4. **原子切換與自動回滾**：
   - `atomic_swap_prefix <prefix> <staged_prefix> <backup_prefix>`：依序 `mv "$prefix" "$backup_prefix"` -> `mv "$staged_prefix" "$prefix"`；若第二步失敗立即還原 `$backup_prefix`。
   - `rollback_prefix <prefix> <backup_prefix>`：移除失敗的新 `$prefix`（若存在）並 `mv "$backup_prefix" "$prefix"` 還原舊版。
   - 啟動後依序驗證 `systemctl is-active --quiet "$PG_SERVICE_NAME"`、`pg_isready -p "$PG_PORT"`、`runuser -u postgres -- "${PG_PREFIX}/bin/psql" -p "$PG_PORT" -tAc "SELECT version();"` 是否包含目標版本號。

5. **備份保留預設與清理**：
   - 成功後預設保留 `${PREFIX}.bak-<old>` 並輸出手動刪除提示；僅在指定 `--cleanup-backup` 時於驗證通過後自動刪除。

## Risks / Trade-offs

- **[`${PREFIX}.bak-<old>` 已存在導致碰撞]** → 在停服前檢查備份路徑；若已存在則附加時間戳後綴（如 `${PREFIX}.bak-<old>-YYYYMMDDHHMMSS`），絕不覆蓋既有備份。
- **[`$PG_PREFIX` 父目錄可能尚未有寫入空間]** → Pre-flight 一併對 `$(dirname "$PG_PREFIX")` 與 `/tmp`（編譯目錄）檢查可用磁碟空間。
