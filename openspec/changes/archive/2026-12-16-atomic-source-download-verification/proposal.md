# Proposal

## Why

目前 `lib/build.sh` 中的 `fetch_and_verify_source` 會先將 `.part` 暫存檔移動至正式快取檔名後才進行 SHA256 校驗；若下載檔案損毀或在傳輸途中遭到中斷，會於快取目錄留下損毀的正式檔案或孤立 `.part` 殘留檔，影響後續重跑的可靠性。

## What Changes

- 調整 `lib/build.sh` 的 `fetch_and_verify_source`：先將 `.part` 暫存檔註冊至必定清理清單，於移動前直接對 `.part` 執行 SHA256 校驗，通過後才原子性移動至正式快取路徑；並讓 `PG_SOURCE_BASE_URL` 支援預設覆寫以便離線測試。
- 擴充 `tests/test_installer.sh` 單元測試（利用 `file://` 本地端點驗證正常下載原子提交、快取重用、校驗失敗不寫入正式快取與 `.part` 自動清理）。
- 更新 `todo.md` 勾選對應的 P1 改善項目。

## Capabilities

### New Capabilities

### Modified Capabilities

- `postgresql-source-installer`: 強化 `Source Download and SHA256 Integrity Verification`，要求下載暫存檔先通過 SHA256 校驗再原子性移入快取，且失敗或中斷時自動清除暫存檔不殘留損毀快取。

## Impact

- **受影響檔案**：`lib/build.sh`、`tests/test_installer.sh`、`todo.md`（無外部 CLI 介面或路徑配置之破壞性變更）。
