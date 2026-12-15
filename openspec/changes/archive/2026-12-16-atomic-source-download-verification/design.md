# Design

## Context

`lib/build.sh` 中的 `fetch_and_verify_source` 目前在下載 `${tarball_path}.part` 與 `${sha_path}.part` 後，先執行 `mv` 至正式路徑再呼叫 `verify_tarball_sha256`（背景與動機見 [proposal.md](proposal.md)，行為合約見 [spec.md](specs/postgresql-source-installer/spec.md)）。

## Goals / Non-Goals

**Goals:**
- 確保未通過 SHA256 校驗的檔案絕不進入正式快取檔名。
- 確保下載中斷（`SIGINT`/`SIGTERM`）或校驗失敗時，`.part` 暫存檔一定被清除。
- 讓 `fetch_and_verify_source` 可於無網路、無 `root` 的單元測試環境直接驗證完整下載與清理流程。

**Non-Goals:**
- 不變更快取目錄預設路徑或 CLI 旗標。
- 不實作斷點續傳（`curl -C -`），以免續傳拼接產生不一致狀態。

## Decisions

1. **`.part` 暫存檔註冊於 `register_sensitive_cleanup_path`**：
   - 在 `curl` 寫入前即註冊 `${tarball_path}.part` 與 `${sha_path}.part` 至 `SENSITIVE_CLEANUP_PATHS`。
   - 理由：`register_sensitive_cleanup_path` 不受 `--keep-build-dir` 影響，無論成功、失敗或訊號中斷皆會清除剩餘 `.part`；若驗證成功並已 `mv` 至正式檔名，原 `.part` 路徑已不存在，`cleanup_on_exit` 會安全略過。
2. **先驗證 `.part` 再原子性 `mv`**：
   - 呼叫 `verify_tarball_sha256 "${tarball_path}.part" "${sha_path}.part"`，通過後才 `mv` 至 `"$tarball_path"` 與 `"$sha_path"`。
3. **允許覆寫 `PG_SOURCE_BASE_URL`**：
   - 改寫為 `PG_SOURCE_BASE_URL="${PG_SOURCE_BASE_URL:-https://ftp.postgresql.org/pub/source}"`，使 `tests/test_installer.sh` 可透過 `file://` 本地目錄驗證真實 `curl` 下載、快取重用與校驗失敗清理。

## Risks / Trade-offs

- **跨檔案系統移動風險** → `.part` 檔與目標快取檔位於同一 `$cache_dir` 目錄，因此 `mv` 為同一檔案系統內的原子性 `rename`，無額外風險。
