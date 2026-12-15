# postgresql-source-installer Specification

## Purpose

提供 Debian 系統上可重複執行、具備防覆蓋保護與安全預設組態的純 Bash PostgreSQL 原始碼一條龍安裝能力，涵蓋相依套件安裝、原始碼下載校驗、編譯安裝、叢集初始化與 `systemd` 服務啟動。

## Requirements

### Requirement: CLI Configuration and Dry-Run Preview
The installer SHALL accept CLI flags (`--version`, `--prefix`, `--data-dir`, `--port`, `--env-file`, `--cache-dir`, `--with-llvm`, `--keep-build-dir`, `--dry-run`, `--help`) with precedence CLI > `.env` > defaults, reject PostgreSQL major versions below 15, and default to major-version isolated paths (`/usr/local/pgsql/<major>`, `/var/lib/postgresql/<major>/data`, port `5432`).

#### Scenario: Dry-run preview produces no side effects
- **GIVEN** a user invokes the installer with `--dry-run`
- **WHEN** the installer runs through pre-flight checks and planned actions
- **THEN** it SHALL print the resolved version, paths, and planned stages without modifying packages, files, users, or services

#### Scenario: Invalid or unsupported version rejected
- **GIVEN** a user passes `--version 14.10` or a malformed version string
- **WHEN** CLI arguments are validated
- **THEN** the installer SHALL exit non-zero with a clear error message before performing any system changes

### Requirement: Debian Pre-flight Environment Validation
The installer SHALL verify that the target host runs Debian with `systemd` active, has sufficient free disk space, and that the target TCP port is not occupied by another listening process, aborting on unmet prerequisites unless skipped in `--dry-run` privilege checks.

#### Scenario: Non-root execution aborted
- **GIVEN** the installer is executed without root privileges and without `--dry-run`
- **WHEN** pre-flight checks run
- **THEN** the installer SHALL exit non-zero and instruct the user to run with `sudo` or as `root`

#### Scenario: Port conflict detected before installation
- **GIVEN** another service is already listening on the configured `--port`
- **WHEN** pre-flight checks inspect listening sockets
- **THEN** the installer SHALL abort before installing or modifying files and suggest specifying an alternate `--port`

### Requirement: Source Download and SHA256 Integrity Verification
The installer SHALL download the official PostgreSQL source tarball and `.sha256` file from `ftp.postgresql.org/pub/source/v<version>/` into `.part` staging files inside the cache directory, reuse a cached tarball when its SHA256 matches, verify SHA256 on the `.part` files before atomically promoting them to final cache paths, and abort while cleaning `.part` files on any mismatch or interruption.

#### Scenario: Valid cached tarball reused
- **GIVEN** the target version tarball and matching `.sha256` exist in the cache directory and pass verification
- **WHEN** the fetch stage runs
- **THEN** the installer SHALL reuse the cached archive without re-downloading

#### Scenario: Checksum mismatch aborts safely
- **GIVEN** a downloaded `.part` tarball fails `sha256sum` verification
- **WHEN** integrity verification runs
- **THEN** the installer SHALL exit non-zero without promoting `.part` files to the final cache paths, without extracting or compiling, and SHALL remove `.part` staging files on exit

#### Scenario: Verified download commits atomically to cache
- **GIVEN** no valid cached tarball exists for the target version
- **WHEN** the fetch stage downloads `.part` files and SHA256 verification succeeds
- **THEN** the installer SHALL move the `.part` files to the final tarball and `.sha256` paths with no `.part` files left behind

### Requirement: Major-Version Isolated Build and Overwrite Protection
The installer SHALL install required Debian build dependencies via `apt-get`, inspect `$PREFIX/bin/postgres` to skip compilation when the exact version is already installed or abort without overwriting when a different version exists, otherwise build and install PostgreSQL plus `contrib` modules via Autotools and clean temporary build directories on exit unless `--keep-build-dir` is set.

#### Scenario: Exact same version already installed skips build
- **GIVEN** `$PREFIX/bin/postgres` exists and reports the exact target version
- **WHEN** the build stage runs
- **THEN** the installer SHALL skip compilation and proceed to cluster and service verification

#### Scenario: Different version in target prefix aborts
- **GIVEN** `$PREFIX/bin/postgres` exists and reports a different version than requested
- **WHEN** the build stage checks existing binaries
- **THEN** the installer SHALL abort with an error and SHALL NOT overwrite the existing installation

### Requirement: Idempotent Cluster Initialization and Secure Authentication
The installer SHALL ensure the `postgres` user exists, treat non-empty, `PG_VERSION`-bearing, or unreadable/untraversable `$PGDATA` directories as protected (skipping `initdb` with a warning), create fresh `$PGDATA` with traversable parent directories and `0700` mode (`peer` local, `scram-sha-256` host, `localhost`), and pass any `PG_SUPERUSER_PASSWORD` via a `0600` `--pwfile` deleted on exit.

#### Scenario: Existing data directory protected from overwrite
- **GIVEN** `$PGDATA` already exists and is non-empty or contains `PG_VERSION`
- **WHEN** the cluster initialization stage runs
- **THEN** the installer SHALL skip `initdb` and preserve all existing database files

#### Scenario: Superuser password passed securely without exposure
- **GIVEN** `--env-file` provides `PG_SUPERUSER_PASSWORD` for a fresh `$PGDATA`
- **WHEN** `initdb` executes
- **THEN** the installer SHALL write the password to a `0600` temp file owned by `postgres`, pass it via `--pwfile`, delete the temp file via `trap`, and never expose the password in process arguments or logs

#### Scenario: Unreadable existing data directory treated as protected
- **GIVEN** `$PGDATA` already exists on disk but lacks read or execute permission for the current user (e.g., non-root `--dry-run` against a `0700 postgres:postgres` directory)
- **WHEN** cluster state inspection runs
- **THEN** the installer SHALL emit a warning and treat `$PGDATA` as protected so `initdb` is skipped or not planned

#### Scenario: Fresh data directory created with traversable parents under strict umask
- **GIVEN** the current shell has a strict `umask` (such as `0077`) and `$PGDATA` parent directories do not yet exist
- **WHEN** the installer prepares `$PGDATA` for `initdb`
- **THEN** newly created parent directories SHALL allow traversal (`0755`) while `$PGDATA` itself SHALL be `0700` owned by `postgres`

### Requirement: Systemd Service Registration and Shell Environment Integration
The installer SHALL register `/etc/systemd/system/postgresql-<major>.service` (`Type=notify`), preserve any existing unit file without overwriting, reload `systemd`, enable and verify the service is active, and create `/etc/profile.d/postgresql-<major>.sh` to expose `<prefix>/bin` in `PATH` if not already present.

#### Scenario: Fresh systemd unit registered and started
- **GIVEN** `/etc/systemd/system/postgresql-<major>.service` does not exist after cluster initialization
- **WHEN** the service registration stage runs
- **THEN** the installer SHALL write the unit file, run `systemctl daemon-reload`, enable and start the service, and verify it reaches `active` state

#### Scenario: Existing unit and profile files preserved on re-run
- **GIVEN** `/etc/systemd/system/postgresql-<major>.service` and `/etc/profile.d/postgresql-<major>.sh` already exist
- **WHEN** the installer re-runs
- **THEN** the installer SHALL preserve both files unmodified while ensuring the service is enabled and active
