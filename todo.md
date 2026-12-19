# 待辦改善清單 (TODO)

以下彙整自架構與實作檢視中整理出的可行改善項目，依實務風險與優先度分級，後續可隨時挑選項目透過 `/opsx-propose` 展開實作。

## P1：可靠性與邊界條件修補

- [ ] 改用 `/var/tmp`（或新增 `--build-dir`）作為編譯暫存目錄，並將編譯目錄納入 `lib/preflight.sh` 磁碟空間檢查，避免 `/tmp` 為 `tmpfs` 時空間不足中斷編譯（相關：`lib/build.sh`、`lib/preflight.sh`）。
- [ ] 強化埠號衝突偵測：透過 `ss -H -ltnp` 與 `systemctl show -p MainPID --value` 比對監聽埠是否確實由目標 `postgresql-<major>.service` 佔用，避免同主版本在別的埠執行時誤判放行（相關：`lib/preflight.sh`）。
- [x] 調整原始碼下載原子性流程：先驗證 `.part` 檔案的 SHA256，通過後再移動至正式快取檔名，並將 `.part` 註冊至 `cleanup_on_exit` 避免殘留損毀快取（相關：`lib/build.sh`）。
- [x] 修補 `PGDATA` 權限與嚴格 `umask` 邊界情境：確保新建 `PGDATA` 的上層目錄可被 `postgres` 使用者穿越；並於 `is_pgdata_initialized` 遇到「目錄存在但無讀取權限（如非 root `--dry-run`）」時保守視為受保護並明確提示（相關：`lib/cluster.sh`）。

## P2：維運體驗與安全性強化

- [ ] 新增安裝後煙霧測試（Smoke Test）：在 `systemctl is-active` 通過後，進一步以 `pg_isready -p "$PG_PORT"` 與 `psql -c "SELECT version();"` 驗證資料庫確實可連線回應（相關：`lib/service.sh`）。
- [ ] 支援常見編譯擴充相依：`--with-uuid=e2fs`（`uuid-dev`）、`--with-libxml`（`libxml2-dev`）、`--with-libxslt`（`libxslt1-dev`），或提供選用旗標控制（相關：`lib/build.sh`、`lib/cli.sh`）。
- [ ] 強化 CLI 與 `.env` 使用體驗：支援 `--flag=value` 等號參數格式（如 `--version=17.12`、`--port=5433`），並在 `.env` 含 `PG_SUPERUSER_PASSWORD` 且權限過寬（非 `600`/`400`）時輸出安全警告（相關：`lib/cli.sh`）。
- [ ] 新增編譯日誌與離線彈性選項：支援 `--log-file <path>` 記錄編譯輸出方便排錯，並提供 `--skip-apt` 供已預裝相依套件的離線／內網環境使用（相關：`install-pg.sh`、`lib/cli.sh`、`lib/build.sh`）。

## P3：生命週期管理與自動化驗證

- [x] 實作獨立 `update-pg.sh` 執行同主版本小版安全更新（`DESTDIR` 預編譯、原子切換、連線驗證與失敗自動回滾，全程不動 `PGDATA`；相關：`update-pg.sh`、`lib/upgrade.sh`）。
- [ ] 評估並實作跨主版本升級（`pg_upgrade`）輔助流程（含 `--check` 相容性乾跑、備份提醒與組態合併指引）。
- [ ] 新增 GitHub Actions CI 工作流程：於每次 push / PR 自動執行 `shellcheck`、`bash -n`、`./tests/test_installer.sh`，並可選配 Debian 12 / 13 容器實測編譯與 `initdb`（相關：`.github/workflows/`）。
