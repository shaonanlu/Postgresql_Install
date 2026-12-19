#!/usr/bin/env bash
# Safe same-major minor-version upgrade logic for PostgreSQL source builds.

if [[ -n "${_PG_UPGRADE_SH_LOADED:-}" ]]; then
  return 0
fi
_PG_UPGRADE_SH_LOADED=1

print_update_usage() {
  cat <<'EOF'
Usage: update-pg.sh [OPTIONS]

Safely perform a same-major minor-version update for an existing PostgreSQL
source build on Debian (12/13) with systemd using DESTDIR staging, atomic swap,
health verification, and automatic rollback.

Options:
  --version <ver>       Target PostgreSQL version (same major, strictly higher minor; default: 17.12)
  --prefix <dir>        Existing install prefix (default: /usr/local/pgsql/<major>)
  --port <port>         TCP port used for health verification (default: 5432)
  --env-file <file>     Optional .env file for config overrides
  --cache-dir <dir>     Source tarball cache directory (default: /var/cache/postgresql-source-installer)
  --with-llvm           Enable LLVM JIT compilation support (--with-llvm)
  --keep-build-dir      Keep temporary build directory on exit
  --cleanup-backup      Automatically remove ${PREFIX}.bak-<old> after verified success
  --dry-run             Preview checks and planned steps without modifying the system
  --help, -h            Show this help message and exit
EOF
}

parse_update_cli_args() {
  init_cli_state
  PG_CLEANUP_BACKUP=0

  while (($# > 0)); do
    case "$1" in
      --version)
        (($# >= 2)) || die "Option --version requires an argument"
        CLI_PG_VERSION="$2"
        shift 2
        ;;
      --prefix)
        (($# >= 2)) || die "Option --prefix requires an argument"
        CLI_PG_PREFIX="$2"
        shift 2
        ;;
      --port)
        (($# >= 2)) || die "Option --port requires an argument"
        CLI_PG_PORT="$2"
        shift 2
        ;;
      --env-file)
        (($# >= 2)) || die "Option --env-file requires an argument"
        PG_ENV_FILE="$2"
        shift 2
        ;;
      --cache-dir)
        (($# >= 2)) || die "Option --cache-dir requires an argument"
        CLI_PG_CACHE_DIR="$2"
        shift 2
        ;;
      --with-llvm)
        CLI_PG_WITH_LLVM=1
        shift
        ;;
      --keep-build-dir)
        PG_KEEP_BUILD_DIR=1
        shift
        ;;
      --cleanup-backup)
        PG_CLEANUP_BACKUP=1
        shift
        ;;
      --dry-run)
        PG_DRY_RUN=1
        shift
        ;;
      --help|-h)
        PG_SHOW_HELP=1
        shift
        ;;
      *)
        die "Unknown option: $1 (use --help for usage)"
        ;;
    esac
  done
}

resolve_update_config() {
  if [[ -n "${PG_ENV_FILE:-}" ]]; then
    load_env_file "$PG_ENV_FILE"
  fi

  PG_VERSION="${CLI_PG_VERSION:-${ENV_PG_VERSION:-$DEFAULT_PG_VERSION}}"
  PG_MAJOR="$(parse_pg_version "$PG_VERSION")"

  PG_PORT="${CLI_PG_PORT:-${ENV_PG_PORT:-$DEFAULT_PG_PORT}}"
  validate_port "$PG_PORT"

  PG_CACHE_DIR="${CLI_PG_CACHE_DIR:-${ENV_PG_CACHE_DIR:-$DEFAULT_PG_CACHE_DIR}}"
  PG_PREFIX="${CLI_PG_PREFIX:-${ENV_PG_PREFIX:-/usr/local/pgsql/${PG_MAJOR}}}"

  local raw_llvm="${CLI_PG_WITH_LLVM:-${ENV_PG_WITH_LLVM:-0}}"
  case "$raw_llvm" in
    0|false|no|OFF|off|"") PG_WITH_LLVM=0 ;;
    1|true|yes|ON|on) PG_WITH_LLVM=1 ;;
    *) die "Invalid PG_WITH_LLVM value '$raw_llvm' (expected 0 or 1)" ;;
  esac

  PG_SERVICE_NAME="postgresql-${PG_MAJOR}.service"
  PG_LD_CONF_PATH="/etc/ld.so.conf.d/postgresql-${PG_MAJOR}.conf"
}

compare_minor_upgrade() {
  local installed_ver="$1"
  local target_ver="$2"

  if [[ ! "$installed_ver" =~ ^([0-9]+)\.([0-9]+)$ ]]; then
    printf 'invalid'
    return 0
  fi
  local inst_major=$((10#${BASH_REMATCH[1]}))
  local inst_minor=$((10#${BASH_REMATCH[2]}))

  if [[ ! "$target_ver" =~ ^([0-9]+)\.([0-9]+)$ ]]; then
    printf 'invalid'
    return 0
  fi
  local tgt_major=$((10#${BASH_REMATCH[1]}))
  local tgt_minor=$((10#${BASH_REMATCH[2]}))

  if ((inst_major != tgt_major)); then
    printf 'major_mismatch'
  elif ((tgt_minor == inst_minor)); then
    printf 'same'
  elif ((tgt_minor < inst_minor)); then
    printf 'downgrade'
  else
    printf 'upgrade'
  fi
}

compute_backup_prefix() {
  local prefix="$1"
  local old_ver="$2"
  local timestamp="${3:-$(date '+%Y%m%d%H%M%S')}"
  local candidate="${prefix}.bak-${old_ver}"

  if [[ -e "$candidate" ]]; then
    candidate="${candidate}-${timestamp}"
  fi
  printf '%s' "$candidate"
}

atomic_swap_prefix() {
  local prefix="$1"
  local staged_prefix="$2"
  local backup_prefix="$3"

  [[ -d "$prefix" ]] || { log_error "Existing prefix directory not found: $prefix"; return 1; }
  [[ -d "$staged_prefix" ]] || { log_error "Staged prefix directory not found: $staged_prefix"; return 1; }
  [[ ! -e "$backup_prefix" ]] || { log_error "Backup path already exists: $backup_prefix"; return 1; }

  mv "$prefix" "$backup_prefix" || return 1
  if ! mv "$staged_prefix" "$prefix"; then
    log_error "Failed to move staged prefix into $prefix; restoring backup..."
    mv "$backup_prefix" "$prefix" || true
    return 1
  fi
}

rollback_prefix() {
  local prefix="$1"
  local backup_prefix="$2"

  [[ -d "$backup_prefix" ]] || { log_error "Backup prefix not found for rollback: $backup_prefix"; return 1; }
  if [[ -n "$prefix" && "$prefix" != "/" && -e "$prefix" ]]; then
    rm -rf "$prefix" || return 1
  fi
  mv "$backup_prefix" "$prefix"
}

verify_updated_service() {
  local prefix="$1"
  local port="$2"
  local service_name="$3"
  local target_ver="$4"

  systemctl is-active --quiet "$service_name" || {
    log_error "Service $service_name is not active after restart."
    return 1
  }

  "${prefix}/bin/pg_isready" -p "$port" -q || {
    log_error "pg_isready failed on port $port."
    return 1
  }

  local server_ver_raw server_ver
  server_ver_raw="$(runuser -u postgres -- "${prefix}/bin/psql" -p "$port" -tAc "SELECT version();" 2>/dev/null || true)"
  server_ver="$(parse_postgres_binary_version "$server_ver_raw" || true)"

  if [[ "$server_ver" != "$target_ver" ]]; then
    log_error "Running server reported version '${server_ver:-unknown}', expected '${target_ver}'."
    return 1
  fi
  log_info "Health verification passed: $service_name is active and serving PostgreSQL ${server_ver} on port ${port}."
}

build_staged_postgres() {
  local version="$1"
  local prefix="$2"
  local cache_dir="$3"
  local with_llvm="$4"

  local -a cfg_args=()
  mapfile -t cfg_args < <(build_configure_args "$prefix" "$with_llvm")

  local parent_dir
  parent_dir="$(dirname "$prefix")"

  local build_root staging_root
  build_root="$(mktemp -d "/tmp/pg-update-build-${version}.XXXXXX")"
  register_cleanup_path "$build_root"

  staging_root="$(mktemp -d "${parent_dir}/.pg-staging-${version}.XXXXXX")"
  register_sensitive_cleanup_path "$staging_root"

  local tarball_path="${cache_dir}/postgresql-${version}.tar.bz2"
  local src_dir="${build_root}/postgresql-${version}"

  log_info "Extracting source archive into $build_root..."
  tar -xjf "$tarball_path" -C "$build_root"
  [[ -d "$src_dir" ]] || die "Expected source directory not found after extraction: $src_dir"

  log_info "Configuring and building PostgreSQL ${version} (zero-downtime staging)..."
  (
    cd "$src_dir"
    ./configure "${cfg_args[@]}"
    make -j"$(nproc)" world-bin
    make install-world-bin DESTDIR="$staging_root"
  )

  local staged_prefix="${staging_root}${prefix}"
  [[ -x "${staged_prefix}/bin/postgres" ]] || die "Staged postgres binary missing at ${staged_prefix}/bin/postgres"

  _STAGED_PREFIX="$staged_prefix"
}

run_minor_update() {
  local pg_bin="${PG_PREFIX}/bin/postgres"
  [[ -x "$pg_bin" ]] || die "Existing PostgreSQL binary not found at $pg_bin. Use install-pg.sh for fresh installations."

  local ver_output installed_ver decision
  ver_output="$("$pg_bin" --version 2>/dev/null || true)"
  installed_ver="$(parse_postgres_binary_version "$ver_output" || true)"
  decision="$(compare_minor_upgrade "$installed_ver" "$PG_VERSION")"

  case "$decision" in
    same)
      log_info "PostgreSQL at ${PG_PREFIX} is already version ${PG_VERSION}; nothing to update."
      return 0
      ;;
    downgrade)
      die "Refusing downgrade from ${installed_ver} to ${PG_VERSION} at ${PG_PREFIX}."
      ;;
    major_mismatch)
      die "Refusing cross-major update from ${installed_ver} to ${PG_VERSION}. Use a major upgrade workflow (pg_upgrade) instead."
      ;;
    invalid)
      die "Unable to compare installed version '${installed_ver:-unknown}' with target '${PG_VERSION}'."
      ;;
    upgrade)
      log_info "Eligible minor update detected: ${installed_ver} -> ${PG_VERSION} at ${PG_PREFIX}"
      ;;
  esac

  log_info "Running pre-flight environment checks..."
  check_debian_os
  check_root_privileges "$EUID" "$PG_DRY_RUN"
  check_systemd_available "$PG_DRY_RUN"
  check_disk_space "$(dirname "$PG_PREFIX")" "$DEFAULT_MIN_DISK_MB"
  check_disk_space "/tmp" "$DEFAULT_MIN_DISK_MB"

  local backup_prefix
  backup_prefix="$(compute_backup_prefix "$PG_PREFIX" "$installed_ver")"

  install_build_dependencies "$PG_WITH_LLVM"
  fetch_and_verify_source "$PG_VERSION" "$PG_CACHE_DIR"

  if [[ "${PG_DRY_RUN:-0}" == "1" ]]; then
    local -a cfg_args=()
    mapfile -t cfg_args < <(build_configure_args "$PG_PREFIX" "$PG_WITH_LLVM")
    log_dry_run "Would build PostgreSQL ${PG_VERSION} with: ./configure ${cfg_args[*]}"
    log_dry_run "Would stage install via: make install-world-bin DESTDIR=<same-fs-staging>"
    log_dry_run "Would stop ${PG_SERVICE_NAME}, swap ${PG_PREFIX} -> ${backup_prefix}, move staged prefix -> ${PG_PREFIX}"
    log_dry_run "Would run ldconfig, start ${PG_SERVICE_NAME}, and verify active + pg_isready + SELECT version() == ${PG_VERSION}"
    if [[ "${PG_CLEANUP_BACKUP:-0}" == "1" ]]; then
      log_dry_run "Would remove backup ${backup_prefix} after verified success (--cleanup-backup)"
    else
      log_dry_run "Would retain backup ${backup_prefix} after success"
    fi
    return 0
  fi

  build_staged_postgres "$PG_VERSION" "$PG_PREFIX" "$PG_CACHE_DIR" "$PG_WITH_LLVM"
  local staged_prefix="$_STAGED_PREFIX"

  log_info "Stopping ${PG_SERVICE_NAME} for atomic binary swap..."
  systemctl stop "$PG_SERVICE_NAME"

  if ! atomic_swap_prefix "$PG_PREFIX" "$staged_prefix" "$backup_prefix"; then
    log_error "Atomic swap failed; attempting to restart ${PG_SERVICE_NAME}..."
    systemctl start "$PG_SERVICE_NAME" || true
    die "Minor update aborted; original installation preserved."
  fi

  ldconfig

  if ! systemctl start "$PG_SERVICE_NAME" || ! verify_updated_service "$PG_PREFIX" "$PG_PORT" "$PG_SERVICE_NAME" "$PG_VERSION"; then
    log_error "Post-swap startup or health verification failed; rolling back to ${installed_ver}..."
    systemctl stop "$PG_SERVICE_NAME" || true
    rollback_prefix "$PG_PREFIX" "$backup_prefix" || die "CRITICAL: rollback failed! Backup is at ${backup_prefix}."
    ldconfig
    systemctl start "$PG_SERVICE_NAME" || log_warn "Service restart after rollback returned non-zero; check journalctl -u ${PG_SERVICE_NAME}."
    die "Minor update failed and was rolled back to ${installed_ver}."
  fi

  if [[ "${PG_CLEANUP_BACKUP:-0}" == "1" ]]; then
    log_info "Removing backup directory ${backup_prefix} (--cleanup-backup)..."
    rm -rf "$backup_prefix"
  else
    log_info "Previous version retained at ${backup_prefix}"
    log_info "After confirming stability, remove it with: sudo rm -rf ${backup_prefix}"
  fi
}
