# Tasks

## 1. 原子性下載與 SHA256 校驗修正

- [x] 1.1 修改 `lib/build.sh`：將 `PG_SOURCE_BASE_URL` 改為支援預設覆寫，並於 `fetch_and_verify_source` 下載前註冊 `.part` 暫存檔至 `register_sensitive_cleanup_path`、先對 `.part` 檔案執行 `verify_tarball_sha256`、通過後再原子性 `mv` 至正式快取檔名；執行 `bash -n lib/build.sh` 驗證語法正確。
- [x] 1.2 於 `tests/test_installer.sh` 新增 `fetch_and_verify_source` 單元測試（利用 `file://` 本地端點驗證正常下載原子提交、既有快取重用、SHA256 校驗失敗不寫入正式快取且 `cleanup_on_exit` 清除 `.part` 暫存檔），並執行 `./tests/test_installer.sh` 確認全數通過。

## 2. 待辦更新與回歸驗證

- [x] 2.1 在 `todo.md` 勾選「調整原始碼下載原子性流程」項目，並執行 `bash -n install-pg.sh lib/*.sh tests/*.sh` 與 `./tests/test_installer.sh` 確認全數通過。
