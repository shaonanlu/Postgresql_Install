#!/usr/bin/env bash
# postgres system user setup, idempotent initdb protection, secure --pwfile handling, and postgresql.conf defaults.

if [[ -n "${_PG_CLUSTER_SH_LOADED:-}" ]]; then
  return 0
fi
_PG_CLUSTER_SH_LOADED=1

is_pgdata_initialized() {
  local data_dir="$1"
  [[ -d "$data_dir" ]] || return 1

  if [[ ! -r "$data_dir" || ! -x "$data_dir" ]]; then
    log_warn "PGDATA directory exists at ${data_dir} but is not readable/traversable by current user; treating as protected (run with sudo to inspect)."
    return 0
  fi

  [[ -f "${data_dir}/PG_VERSION" ]] && return 0

  # Check if directory contains any entry (including hidden files)
  local first_entry
  first_entry="$(ls -A "$data_dir" 2>/dev/null || true)"
  [[ -n "$first_entry" ]]
}

ensure_postgres_user() {
  if ! getent group postgres >/dev/null 2>&1; then
    log_info "Creating system group 'postgres'..."
    run_cmd groupadd --system postgres
  else
    log_info "System group 'postgres' already exists."
  fi

  if ! id -u postgres >/dev/null 2>&1; then
    log_info "Creating system user 'postgres'..."
    run_cmd useradd --system --gid postgres --home-dir /var/lib/postgresql --shell /bin/bash --comment "PostgreSQL administrator" postgres
  else
    log_info "System user 'postgres' already exists."
  fi
}

create_secure_pwfile() {
  local password="$1"
  local owner="${2:-}"
  local pwfile

  pwfile="$(
    umask 077
    mktemp "/tmp/pg-pwfile.XXXXXX"
  )"
  chmod 0600 "$pwfile"
  register_sensitive_cleanup_path "$pwfile"

  printf '%s\n' "$password" >"$pwfile"
  if [[ -n "$owner" ]] && ((EUID == 0)); then
    chown "${owner}:${owner}" "$pwfile"
  fi

  _CREATED_PWFILE="$pwfile"
}

configure_postgresql_conf() {
  local conf_file="$1"
  local port="$2"
  local listen_addresses="${3:-localhost}"

  [[ -f "$conf_file" ]] || die "postgresql.conf not found at $conf_file"

  if grep -qE '^[[:space:]]*#?[[:space:]]*listen_addresses[[:space:]]*=' "$conf_file"; then
    sed -i -E "s|^[[:space:]]*#?[[:space:]]*listen_addresses[[:space:]]*=.*|listen_addresses = '${listen_addresses}'|" "$conf_file"
  else
    printf "\nlisten_addresses = '%s'\n" "$listen_addresses" >>"$conf_file"
  fi

  if grep -qE '^[[:space:]]*#?[[:space:]]*port[[:space:]]*=' "$conf_file"; then
    sed -i -E "s|^[[:space:]]*#?[[:space:]]*port[[:space:]]*=.*|port = ${port}|" "$conf_file"
  else
    printf "port = %s\n" "$port" >>"$conf_file"
  fi
}

prepare_pgdata_dir() {
  local data_dir="$1"
  local owner="${2:-}"
  local parent_dir
  parent_dir="$(dirname "$data_dir")"

  (
    umask 022
    mkdir -p "$parent_dir"
  )
  mkdir -p "$data_dir"
  chmod 0700 "$data_dir"
  if [[ -n "$owner" ]] && ((EUID == 0)); then
    chown "${owner}:${owner}" "$data_dir"
  fi
}

init_postgres_cluster() {
  ensure_postgres_user

  if is_pgdata_initialized "$PG_DATA_DIR"; then
    log_info "Existing PGDATA detected at ${PG_DATA_DIR}; skipping initdb to protect data."
    return 0
  fi

  local initdb_bin="${PG_PREFIX}/bin/initdb"

  if [[ "${PG_DRY_RUN:-0}" == "1" ]]; then
    log_dry_run "Would create PGDATA directory ${PG_DATA_DIR} (mode 0700, owner postgres:postgres)"
    if [[ -n "${PG_SUPERUSER_PASSWORD:-}" ]]; then
      log_dry_run "Would run initdb with --encoding=UTF8 --auth-local=peer --auth-host=scram-sha-256 and secure 0600 --pwfile (deleted immediately after)"
    else
      log_dry_run "Would run initdb with --encoding=UTF8 --auth-local=peer --auth-host=scram-sha-256 (no superuser password)"
    fi
    log_dry_run "Would configure postgresql.conf: listen_addresses='localhost', port=${PG_PORT}"
    return 0
  fi

  [[ -x "$initdb_bin" ]] || die "initdb binary not found at $initdb_bin"

  prepare_pgdata_dir "$PG_DATA_DIR" "postgres"

  local -a init_args=(
    -D "$PG_DATA_DIR"
    --encoding=UTF8
    --auth-local=peer
    --auth-host=scram-sha-256
  )

  local pwfile=""
  if [[ -n "${PG_SUPERUSER_PASSWORD:-}" ]]; then
    create_secure_pwfile "$PG_SUPERUSER_PASSWORD" "postgres"
    pwfile="$_CREATED_PWFILE"
    init_args+=(--pwfile="$pwfile")
  fi

  log_info "Initializing PostgreSQL cluster at ${PG_DATA_DIR}..."
  runuser -u postgres -- "$initdb_bin" "${init_args[@]}"

  if [[ -n "$pwfile" && -e "$pwfile" ]]; then
    rm -f "$pwfile"
  fi

  configure_postgresql_conf "${PG_DATA_DIR}/postgresql.conf" "$PG_PORT" "localhost"
  chown postgres:postgres "${PG_DATA_DIR}/postgresql.conf"
  log_info "Cluster initialized successfully (listen_addresses='localhost', port=${PG_PORT})."
}
