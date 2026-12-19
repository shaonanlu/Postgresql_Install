#!/usr/bin/env bash
# Pure-Bash unit tests for debian-postgresql-source-installer.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# shellcheck source=lib/common.sh
source "$REPO_ROOT/lib/common.sh"
# shellcheck source=lib/cli.sh
source "$REPO_ROOT/lib/cli.sh"
# shellcheck source=lib/preflight.sh
source "$REPO_ROOT/lib/preflight.sh"
# shellcheck source=lib/build.sh
source "$REPO_ROOT/lib/build.sh"
# shellcheck source=lib/cluster.sh
source "$REPO_ROOT/lib/cluster.sh"
# shellcheck source=lib/service.sh
source "$REPO_ROOT/lib/service.sh"
# shellcheck source=lib/upgrade.sh
source "$REPO_ROOT/lib/upgrade.sh"

TESTS_RUN=0
TESTS_FAILED=0

TEST_TMPDIR="$(mktemp -d)"
trap 'rm -rf "$TEST_TMPDIR"' EXIT

pass_test() {
  TESTS_RUN=$((TESTS_RUN + 1))
  printf '[PASS] %s\n' "$1"
}

fail_test() {
  TESTS_RUN=$((TESTS_RUN + 1))
  TESTS_FAILED=$((TESTS_FAILED + 1))
  printf '[FAIL] %s: %s\n' "$1" "$2" >&2
}

assert_eq() {
  local expected="$1"
  local actual="$2"
  local name="$3"
  if [[ "$expected" == "$actual" ]]; then
    pass_test "$name"
  else
    fail_test "$name" "expected '$expected', got '$actual'"
  fi
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local name="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    pass_test "$name"
  else
    fail_test "$name" "expected output to contain '$needle'"
  fi
}

assert_fails() {
  local name="$1"
  shift
  if ("$@" >/dev/null 2>&1); then
    fail_test "$name" "expected command to fail, but it succeeded"
  else
    pass_test "$name"
  fi
}

# --- Task 2.1: CLI, .env & Version Tests ---

test_defaults_and_scheme_a() {
  parse_cli_args
  resolve_config
  assert_eq "17.12" "$PG_VERSION" "default version is 17.12"
  assert_eq "17" "$PG_MAJOR" "default major is 17"
  assert_eq "/usr/local/pgsql/17" "$PG_PREFIX" "Scheme A default prefix"
  assert_eq "/var/lib/postgresql/17/data" "$PG_DATA_DIR" "Scheme A default data dir"
  assert_eq "5432" "$PG_PORT" "default port is 5432"
  assert_eq "postgresql-17.service" "$PG_SERVICE_NAME" "Scheme A service name"
  assert_eq "/etc/systemd/system/postgresql-17.service" "$PG_UNIT_PATH" "Scheme A unit path"
  assert_eq "/etc/profile.d/postgresql-17.sh" "$PG_PROFILE_PATH" "Scheme A profile path"
  assert_eq "0" "$PG_WITH_LLVM" "default PG_WITH_LLVM is 0"
}

test_cli_precedence_over_env_and_safe_env_parsing() {
  local marker="$TEST_TMPDIR/pwned_marker"
  local env_file="$TEST_TMPDIR/test.env"
  cat >"$env_file" <<EOF
# comment line
PG_VERSION="16.4"
PG_PORT=5433
PG_WITH_LLVM=1
PG_SUPERUSER_PASSWORD='$(printf '%s' "\$(touch $marker)")'
EOF

  parse_cli_args --env-file "$env_file" --version 18.7 --port 5435 --dry-run
  resolve_config

  assert_eq "18.7" "$PG_VERSION" "CLI --version overrides .env"
  assert_eq "18" "$PG_MAJOR" "CLI major resolved to 18"
  assert_eq "5435" "$PG_PORT" "CLI --port overrides .env"
  assert_eq "/usr/local/pgsql/18" "$PG_PREFIX" "prefix derives from resolved major"
  assert_eq "1" "$PG_WITH_LLVM" ".env PG_WITH_LLVM=1 applies when CLI omits flag"
  assert_eq "1" "$PG_DRY_RUN" "--dry-run sets PG_DRY_RUN=1"
  assert_eq "\$(touch $marker)" "$PG_SUPERUSER_PASSWORD" "single-quoted command substitution not executed"
  if [[ -e "$marker" ]]; then
    fail_test "safe .env parser prevents command execution" "marker file was created!"
  else
    pass_test "safe .env parser prevents command execution"
  fi
}

test_env_rejects_unknown_key() {
  local bad_env="$TEST_TMPDIR/bad.env"
  printf 'UNSUPPORTED_KEY=foo\n' >"$bad_env"
  assert_fails "reject unsupported key in .env" load_env_file "$bad_env"
}

test_version_and_port_validation() {
  assert_eq "15" "$(parse_pg_version "15.10")" "accept PG 15.10"
  assert_eq "18" "$(parse_pg_version "18.7")" "accept PG 18.7"
  assert_fails "reject PG 14.10 (< 15)" parse_pg_version "14.10"
  assert_fails "reject malformed version" parse_pg_version "17"
  assert_fails "reject non-numeric port" validate_port "abc"
  assert_fails "reject out-of-range port" validate_port "70000"
  assert_fails "reject unknown CLI flag" parse_cli_args --bogus
}

# --- Task 3.1: Pre-flight Tests ---

test_preflight_os_and_privileges() {
  local deb_release="$TEST_TMPDIR/debian-release"
  local ubuntu_release="$TEST_TMPDIR/ubuntu-release"
  printf 'ID=debian\nVERSION_ID="12"\n' >"$deb_release"
  printf 'ID=ubuntu\nVERSION_ID="24.04"\n' >"$ubuntu_release"

  if check_debian_os "$deb_release" >/dev/null 2>&1; then
    pass_test "accept Debian os-release"
  else
    fail_test "accept Debian os-release" "expected success"
  fi
  assert_fails "reject non-Debian os-release" check_debian_os "$ubuntu_release"

  assert_fails "reject non-root in real mode" check_root_privileges 1000 0
  if check_root_privileges 1000 1 >/dev/null 2>&1; then
    pass_test "allow non-root in dry-run mode"
  else
    fail_test "allow non-root in dry-run mode" "expected success"
  fi
  if check_root_privileges 0 0 >/dev/null 2>&1; then
    pass_test "allow root in real mode"
  else
    fail_test "allow root in real mode" "expected success"
  fi
}

test_preflight_disk_and_port() {
  if check_disk_space "$TEST_TMPDIR" 2048 4096 >/dev/null 2>&1; then
    pass_test "accept sufficient disk space"
  else
    fail_test "accept sufficient disk space" "expected success"
  fi
  assert_fails "reject insufficient disk space" check_disk_space "$TEST_TMPDIR" 2048 512

  local ss_sample
  ss_sample=$'LISTEN 0 128 127.0.0.1:54320 0.0.0.0:*\nLISTEN 0 128 [::1]:5433 [::]:*'

  if is_port_listening_in_ss_output 5432 "$ss_sample"; then
    fail_test "do not confuse :54320 with :5432" "matched :54320 as :5432"
  else
    pass_test "do not confuse :54320 with :5432"
  fi

  if is_port_listening_in_ss_output 5433 "$ss_sample"; then
    pass_test "detect listening IPv6 :5433"
  else
    fail_test "detect listening IPv6 :5433" "expected match"
  fi

  _PG_TEST_SS_OVERRIDE_SET=1
  assert_fails "abort when port occupied by another process" \
    check_port_available 5433 "postgresql-17.service" "$ss_sample" "inactive"

  if check_port_available 5433 "postgresql-17.service" "$ss_sample" "active" >/dev/null 2>&1; then
    pass_test "allow occupied port when served by active target service"
  else
    fail_test "allow occupied port when served by active target service" "expected idempotent pass"
  fi
  _PG_TEST_SS_OVERRIDE_SET=0
}

# --- Task 4.1: Build, Cache & Overwrite Protection Tests ---

test_build_deps_and_configure_args() {
  local deps_no_llvm deps_llvm cfg_no_llvm cfg_llvm
  deps_no_llvm="$(get_build_dependencies 0)"
  deps_llvm="$(get_build_dependencies 1)"
  cfg_no_llvm="$(build_configure_args "/usr/local/pgsql/17" 0)"
  cfg_llvm="$(build_configure_args "/usr/local/pgsql/17" 1)"

  assert_contains "$deps_no_llvm" "libsystemd-dev" "deps include libsystemd-dev"
  assert_contains "$deps_llvm" "llvm-dev" "LLVM deps include llvm-dev"
  assert_contains "$cfg_no_llvm" "--with-systemd" "configure includes --with-systemd"
  assert_contains "$cfg_llvm" "--with-llvm" "LLVM configure includes --with-llvm"
}

test_sha256_verification() {
  local archive="$TEST_TMPDIR/postgresql-17.12.tar.bz2"
  local sha_file="${archive}.sha256"
  printf 'dummy tarball bytes\n' >"$archive"
  sha256sum "$archive" >"$sha_file"

  if verify_tarball_sha256 "$archive" "$sha_file"; then
    pass_test "verify matching SHA256 passes"
  else
    fail_test "verify matching SHA256 passes" "expected checksum match"
  fi

  printf '0000000000000000000000000000000000000000000000000000000000000000  postgresql-17.12.tar.bz2\n' >"$sha_file"
  assert_fails "reject mismatched SHA256" verify_tarball_sha256 "$archive" "$sha_file"
}

test_existing_installation_detection() {
  local mock_prefix="$TEST_TMPDIR/mock_pgsql"
  assert_eq "absent" "$(detect_existing_installation "$mock_prefix" "17.12")" "absent when postgres binary missing"

  mkdir -p "$mock_prefix/bin"
  cat >"$mock_prefix/bin/postgres" <<'EOF'
#!/usr/bin/env bash
echo "postgres (PostgreSQL) 17.12"
EOF
  chmod +x "$mock_prefix/bin/postgres"

  assert_eq "same" "$(detect_existing_installation "$mock_prefix" "17.12")" "same when installed version matches"
  assert_eq "conflict:17.12" "$(detect_existing_installation "$mock_prefix" "17.11")" "conflict when installed version differs"
}

# --- Task 5.1: Cluster Initialization & Secure Password Tests ---

test_pgdata_initialization_detection() {
  local missing_dir="$TEST_TMPDIR/pgdata_missing"
  local empty_dir="$TEST_TMPDIR/pgdata_empty"
  local nonempty_dir="$TEST_TMPDIR/pgdata_nonempty"
  local pgver_dir="$TEST_TMPDIR/pgdata_pgver"

  mkdir -p "$empty_dir" "$nonempty_dir" "$pgver_dir"
  touch "$nonempty_dir/some_file"
  printf '17\n' >"$pgver_dir/PG_VERSION"

  if is_pgdata_initialized "$missing_dir"; then
    fail_test "missing PGDATA is not initialized" "returned 0"
  else
    pass_test "missing PGDATA is not initialized"
  fi

  if is_pgdata_initialized "$empty_dir"; then
    fail_test "empty PGDATA is not initialized" "returned 0"
  else
    pass_test "empty PGDATA is not initialized"
  fi

  if is_pgdata_initialized "$nonempty_dir"; then
    pass_test "non-empty PGDATA is protected"
  else
    fail_test "non-empty PGDATA is protected" "returned 1"
  fi

  if is_pgdata_initialized "$pgver_dir"; then
    pass_test "PGDATA with PG_VERSION is protected"
  else
    fail_test "PGDATA with PG_VERSION is protected" "returned 1"
  fi
}

test_secure_pwfile_and_cleanup() {
  local saved_keep="$PG_KEEP_BUILD_DIR"
  PG_KEEP_BUILD_DIR=1
  create_secure_pwfile "s3cr3t-pass!"
  local pwfile="$_CREATED_PWFILE"

  local mode
  mode="$(stat -c '%a' "$pwfile")"
  assert_eq "600" "$mode" "pwfile has 0600 permissions"
  assert_eq "s3cr3t-pass!" "$(cat "$pwfile")" "pwfile contains exact password"

  cleanup_on_exit
  if [[ -e "$pwfile" ]]; then
    fail_test "sensitive pwfile deleted even when KEEP_BUILD_DIR=1" "file still exists"
  else
    pass_test "sensitive pwfile deleted even when KEEP_BUILD_DIR=1"
  fi
  PG_KEEP_BUILD_DIR="$saved_keep"
}

test_postgresql_conf_update() {
  local conf="$TEST_TMPDIR/postgresql.conf"
  cat >"$conf" <<'EOF'
#listen_addresses = 'localhost'
#port = 5432
max_connections = 100
EOF

  configure_postgresql_conf "$conf" "5433" "localhost"
  local content
  content="$(cat "$conf")"
  assert_contains "$content" "listen_addresses = 'localhost'" "postgresql.conf sets listen_addresses"
  assert_contains "$content" "port = 5433" "postgresql.conf sets port"
}

# --- Task 5.2: systemd & profile.d Tests ---

test_systemd_unit_and_profile_rendering() {
  local unit profile
  unit="$(render_systemd_unit "17" "/usr/local/pgsql/17" "/var/lib/postgresql/17/data")"
  profile="$(render_profile_script "/usr/local/pgsql/17")"

  assert_contains "$unit" "Type=notify" "unit uses Type=notify"
  assert_contains "$unit" "Environment=PGDATA=/var/lib/postgresql/17/data" "unit sets PGDATA"
  assert_contains "$unit" "ExecStart=/usr/local/pgsql/17/bin/postgres -D /var/lib/postgresql/17/data" "unit sets ExecStart"
  assert_contains "$profile" 'export PATH="/usr/local/pgsql/17/bin:${PATH}"' "profile exports bin PATH"
}

test_write_file_if_absent_preserves_existing() {
  local saved_dry="$PG_DRY_RUN"
  PG_DRY_RUN=0

  local target="$TEST_TMPDIR/sample.service"
  write_file_if_absent "$target" "initial-content" "0644" >/dev/null
  assert_eq "initial-content" "$(cat "$target")" "creates file when absent"

  printf 'custom-user-edit\n' >"$target"
  write_file_if_absent "$target" "new-content-should-not-overwrite" "0644" >/dev/null
  assert_eq "custom-user-edit" "$(cat "$target")" "preserves existing file untouched"

  PG_DRY_RUN="$saved_dry"
}

test_fetch_and_verify_source_atomic() {
  local remote_dir="$TEST_TMPDIR/remote_good"
  local bad_remote_dir="$TEST_TMPDIR/remote_bad"
  local cache_dir="$TEST_TMPDIR/fetch_cache"
  mkdir -p "${remote_dir}/v17.12" "${bad_remote_dir}/v17.99" "$cache_dir"

  printf 'valid-pg-source-archive\n' >"${remote_dir}/v17.12/postgresql-17.12.tar.bz2"
  (
    cd "${remote_dir}/v17.12"
    sha256sum "postgresql-17.12.tar.bz2" >"postgresql-17.12.tar.bz2.sha256"
  )

  local saved_dry="$PG_DRY_RUN"
  local saved_url="$PG_SOURCE_BASE_URL"
  PG_DRY_RUN=0
  PG_SOURCE_BASE_URL="file://${remote_dir}"

  fetch_and_verify_source "17.12" "$cache_dir" >/dev/null
  if [[ -f "${cache_dir}/postgresql-17.12.tar.bz2" && -f "${cache_dir}/postgresql-17.12.tar.bz2.sha256" ]]; then
    pass_test "atomic download promotes verified tarball and sha256 to cache"
  else
    fail_test "atomic download promotes verified tarball and sha256 to cache" "missing final cache files"
  fi
  if [[ ! -e "${cache_dir}/postgresql-17.12.tar.bz2.part" && ! -e "${cache_dir}/postgresql-17.12.tar.bz2.sha256.part" ]]; then
    pass_test "no .part staging files remain after successful commit"
  else
    fail_test "no .part staging files remain after successful commit" "leftover .part files found"
  fi

  # Delete remote source to prove second call reuses cache without downloading
  rm -rf "${remote_dir}/v17.12"
  if fetch_and_verify_source "17.12" "$cache_dir" >/dev/null 2>&1; then
    pass_test "subsequent fetch reuses verified cache without network"
  else
    fail_test "subsequent fetch reuses verified cache without network" "cache reuse failed"
  fi

  # Bad checksum scenario in a subshell with cleanup_on_exit trap & KEEP_BUILD_DIR=1
  printf 'corrupt-archive-bytes\n' >"${bad_remote_dir}/v17.99/postgresql-17.99.tar.bz2"
  printf '0000000000000000000000000000000000000000000000000000000000000000  postgresql-17.99.tar.bz2\n' >"${bad_remote_dir}/v17.99/postgresql-17.99.tar.bz2.sha256"

  if (
    trap cleanup_on_exit EXIT
    PG_KEEP_BUILD_DIR=1
    PG_SOURCE_BASE_URL="file://${bad_remote_dir}"
    fetch_and_verify_source "17.99" "$cache_dir"
  ) >/dev/null 2>&1; then
    fail_test "checksum mismatch aborts fetch_and_verify_source" "expected non-zero exit"
  else
    pass_test "checksum mismatch aborts fetch_and_verify_source"
  fi

  if [[ ! -e "${cache_dir}/postgresql-17.99.tar.bz2" && ! -e "${cache_dir}/postgresql-17.99.tar.bz2.sha256" ]]; then
    pass_test "checksum mismatch does not write final cache files"
  else
    fail_test "checksum mismatch does not write final cache files" "corrupt cache file created"
  fi

  if [[ ! -e "${cache_dir}/postgresql-17.99.tar.bz2.part" && ! -e "${cache_dir}/postgresql-17.99.tar.bz2.sha256.part" ]]; then
    pass_test "cleanup_on_exit removes .part files on checksum failure"
  else
    fail_test "cleanup_on_exit removes .part files on checksum failure" ".part files were not cleaned up"
  fi

  PG_DRY_RUN="$saved_dry"
  PG_SOURCE_BASE_URL="$saved_url"
}

test_pgdata_unreadable_and_strict_umask() {
  local unreadable_dir="$TEST_TMPDIR/pgdata_unreadable"
  mkdir -p "$unreadable_dir"
  chmod 000 "$unreadable_dir"

  local warn_out=""
  if warn_out="$(is_pgdata_initialized "$unreadable_dir" 2>&1)"; then
    pass_test "unreadable PGDATA directory is treated as protected"
  else
    fail_test "unreadable PGDATA directory is treated as protected" "returned non-zero"
  fi
  chmod 700 "$unreadable_dir"
  assert_contains "$warn_out" "treating as protected" "unreadable PGDATA emits clear warning"

  local strict_data="$TEST_TMPDIR/strict_root/17/data"
  (
    umask 077
    prepare_pgdata_dir "$strict_data"
  )

  assert_eq "755" "$(stat -c '%a' "$TEST_TMPDIR/strict_root")" "newly created parent dir allows traversal (755) under umask 077"
  assert_eq "755" "$(stat -c '%a' "$TEST_TMPDIR/strict_root/17")" "newly created major dir allows traversal (755) under umask 077"
  assert_eq "700" "$(stat -c '%a' "$strict_data")" "PGDATA dir itself has strict 700 permissions"
}

test_compare_minor_upgrade_and_backup_path() {
  assert_eq "upgrade" "$(compare_minor_upgrade "17.12" "17.13")" "17.12 -> 17.13 is upgrade"
  assert_eq "upgrade" "$(compare_minor_upgrade "17.9" "17.10")" "17.9 -> 17.10 is numeric upgrade"
  assert_eq "same" "$(compare_minor_upgrade "17.12" "17.12")" "17.12 -> 17.12 is same"
  assert_eq "downgrade" "$(compare_minor_upgrade "17.12" "17.11")" "17.12 -> 17.11 is downgrade"
  assert_eq "major_mismatch" "$(compare_minor_upgrade "17.12" "18.0")" "17.12 -> 18.0 is major_mismatch"
  assert_eq "invalid" "$(compare_minor_upgrade "bad" "17.13")" "invalid installed version rejected"

  local base_prefix="$TEST_TMPDIR/upg_pgsql/17"
  mkdir -p "$base_prefix"
  assert_eq "${base_prefix}.bak-17.12" "$(compute_backup_prefix "$base_prefix" "17.12" "20261219233000")" "unused backup path has no timestamp suffix"

  mkdir -p "${base_prefix}.bak-17.12"
  assert_eq "${base_prefix}.bak-17.12-20261219233000" "$(compute_backup_prefix "$base_prefix" "17.12" "20261219233000")" "existing backup path appends timestamp suffix"
}

test_atomic_swap_and_rollback() {
  local prefix="$TEST_TMPDIR/swap_pgsql/17"
  local staged="$TEST_TMPDIR/swap_pgsql/.staging/17"
  local backup="${prefix}.bak-17.12"
  local pgdata="$TEST_TMPDIR/swap_pgdata/17/data"

  mkdir -p "$prefix" "$staged" "$pgdata"
  printf '17.12\n' >"${prefix}/VERSION"
  printf '17.13\n' >"${staged}/VERSION"
  printf '17\n' >"${pgdata}/PG_VERSION"
  printf 'untouched\n' >"${pgdata}/marker"

  atomic_swap_prefix "$prefix" "$staged" "$backup"
  assert_eq "17.13" "$(cat "${prefix}/VERSION")" "atomic swap installs new version in prefix"
  assert_eq "17.12" "$(cat "${backup}/VERSION")" "atomic swap preserves old version in backup"
  assert_eq "untouched" "$(cat "${pgdata}/marker")" "atomic swap leaves PGDATA untouched"

  rollback_prefix "$prefix" "$backup"
  assert_eq "17.12" "$(cat "${prefix}/VERSION")" "rollback restores old version in prefix"
  if [[ -e "$backup" ]]; then
    fail_test "rollback moves backup directory back" "backup path still exists"
  else
    pass_test "rollback moves backup directory back"
  fi
  assert_eq "untouched" "$(cat "${pgdata}/marker")" "rollback leaves PGDATA untouched"
}

test_update_cli_cleanup_backup_flag() {
  parse_update_cli_args --version 17.13
  resolve_update_config
  assert_eq "0" "$PG_CLEANUP_BACKUP" "PG_CLEANUP_BACKUP defaults to 0"

  parse_update_cli_args --version 17.13 --cleanup-backup
  resolve_update_config
  assert_eq "1" "$PG_CLEANUP_BACKUP" "--cleanup-backup sets PG_CLEANUP_BACKUP to 1"
}

test_defaults_and_scheme_a
test_cli_precedence_over_env_and_safe_env_parsing
test_env_rejects_unknown_key
test_version_and_port_validation
test_preflight_os_and_privileges
test_preflight_disk_and_port
test_build_deps_and_configure_args
test_sha256_verification
test_existing_installation_detection
test_pgdata_initialization_detection
test_secure_pwfile_and_cleanup
test_postgresql_conf_update
test_systemd_unit_and_profile_rendering
test_write_file_if_absent_preserves_existing
test_fetch_and_verify_source_atomic
test_pgdata_unreadable_and_strict_umask
test_compare_minor_upgrade_and_backup_path
test_atomic_swap_and_rollback
test_update_cli_cleanup_backup_flag

printf '\nSummary: %d run, %d failed\n' "$TESTS_RUN" "$TESTS_FAILED"
((TESTS_FAILED == 0))
