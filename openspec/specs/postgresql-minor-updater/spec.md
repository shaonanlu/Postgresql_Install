# postgresql-minor-updater Specification

## Purpose

提供獨立的 `update-pg.sh` 工具，讓 Debian 上既由原始碼安裝的 PostgreSQL 能安全執行同主版本小版更新（含 `DESTDIR` 離線預編譯、原子切換、連線驗證與失敗自動回滾），同時維持 `install-pg.sh` 絕不覆蓋、絕不停服的邊界。

## Requirements

### Requirement: Minor-Version Update Eligibility and Guardrails
The updater SHALL require an existing PostgreSQL binary at `$PREFIX/bin/postgres`, allow updates only when the target shares the same major version and has a strictly higher minor version, exit 0 idempotently when already at the target version, and abort without stopping the service on missing installs, cross-major versions, or downgrades.

#### Scenario: Already on target version exits idempotently
- **GIVEN** `$PREFIX/bin/postgres` reports the exact requested version
- **WHEN** `update-pg.sh` evaluates upgrade eligibility
- **THEN** it SHALL exit 0 without building, stopping the service, or modifying files

#### Scenario: Downgrade or cross-major request aborted safely
- **GIVEN** `$PREFIX/bin/postgres` reports `17.12` and the user requests `17.11` or `18.7`
- **WHEN** `update-pg.sh` evaluates upgrade eligibility
- **THEN** it SHALL exit non-zero with a clear error message without stopping the running service

### Requirement: Zero-Downtime Staging Build with DESTDIR
The updater SHALL fetch and verify the target source archive using SHA256 verification, configure with `--prefix=$PREFIX`, compile `world-bin`, install into a temporary staging directory on the same filesystem via `make install-world-bin DESTDIR=$STAGING` without touching running binaries or `$PGDATA`, clean staging/build dirs via `trap`, and support `--dry-run`.

#### Scenario: Dry-run previews update without side effects
- **GIVEN** a user invokes `update-pg.sh --version 17.13 --dry-run`
- **WHEN** the updater runs pre-flight checks and planned actions
- **THEN** it SHALL print the resolved upgrade plan without downloading, compiling, stopping services, or modifying files

#### Scenario: Build failure causes zero downtime
- **GIVEN** source download, SHA256 verification, configure, or `make` fails
- **WHEN** the staging build aborts
- **THEN** the running PostgreSQL service and `$PREFIX` SHALL remain untouched

### Requirement: Atomic Prefix Swap, Health Verification, and Automatic Rollback
After the staging build succeeds, the updater SHALL stop `postgresql-<major>.service`, move `$PREFIX` to `${PREFIX}.bak-<old>`, move the staged prefix into `$PREFIX`, run `ldconfig`, start the service, and verify `systemctl is-active`, `pg_isready`, and `psql` reporting the target version; on any failure it SHALL restore `${PREFIX}.bak-<old>`, run `ldconfig`, restart the service, and exit non-zero without altering `$PGDATA`.

#### Scenario: Successful swap activates new minor version
- **GIVEN** the staging build produced a valid new prefix and the service stops cleanly
- **WHEN** the updater performs the atomic swap and post-start verification
- **THEN** `$PREFIX` SHALL hold the new version, `${PREFIX}.bak-<old>` SHALL hold the previous version, and the service SHALL pass health verification

#### Scenario: Failed start or verification rolls back automatically
- **GIVEN** moving the staged prefix, starting the service, or verifying the running version fails
- **WHEN** rollback executes
- **THEN** the updater SHALL restore `${PREFIX}.bak-<old>` to `$PREFIX`, run `ldconfig`, restart the service, and exit non-zero while leaving `$PGDATA` untouched

### Requirement: Backup Retention Policy and CLI Controls
The updater SHALL accept `--version`, `--prefix`, `--port`, `--env-file`, `--cache-dir`, `--with-llvm`, `--keep-build-dir`, `--cleanup-backup`, `--dry-run`, and `--help`, retain `${PREFIX}.bak-<old>` by default after verified success with a manual removal hint, and remove the backup automatically only when `--cleanup-backup` is supplied.

#### Scenario: Default mode retains backup directory
- **GIVEN** an update succeeds without `--cleanup-backup`
- **WHEN** `update-pg.sh` completes
- **THEN** `${PREFIX}.bak-<old>` SHALL remain on disk and a manual removal hint SHALL be logged

#### Scenario: Cleanup flag removes backup after verified success
- **GIVEN** an update succeeds and `--cleanup-backup` was supplied
- **WHEN** post-start health verification passes
- **THEN** `${PREFIX}.bak-<old>` SHALL be deleted cleanly
