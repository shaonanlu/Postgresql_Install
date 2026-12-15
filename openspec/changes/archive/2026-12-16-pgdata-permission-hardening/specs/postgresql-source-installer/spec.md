# Spec Delta

## MODIFIED Requirements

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
