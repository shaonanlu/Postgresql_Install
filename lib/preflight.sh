#!/usr/bin/env bash
# Pre-flight validation: Debian OS, root privileges, systemd, disk space, and TCP port availability.

if [[ -n "${_PG_PREFLIGHT_SH_LOADED:-}" ]]; then
  return 0
fi
_PG_PREFLIGHT_SH_LOADED=1

DEFAULT_MIN_DISK_MB=2048

check_debian_os() {
  local os_release="${1:-/etc/os-release}"
  [[ -r "$os_release" ]] || die "Cannot read $os_release to verify operating system."

  local os_id=""
  local line
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" =~ ^ID=(\"?)([a-zA-Z0-9_-]+)(\"?)$ ]]; then
      os_id="${BASH_REMATCH[2]}"
      break
    fi
  done <"$os_release"

  if [[ "$os_id" != "debian" ]]; then
    die "Unsupported OS '${os_id:-unknown}'. This installer targets Debian (12/13)."
  fi
  log_info "OS check passed: Debian ($os_release)"
}

check_root_privileges() {
  local euid_val="${1:-$EUID}"
  local dry_run="${2:-${PG_DRY_RUN:-0}}"

  if ((euid_val != 0)); then
    if [[ "$dry_run" == "1" ]]; then
      log_dry_run "Not running as root (EUID=$euid_val); privilege check skipped in --dry-run mode. Real installation requires sudo/root."
      return 0
    fi
    die "This installer must be run as root or with sudo."
  fi
  log_info "Privilege check passed: running as root"
}

check_systemd_available() {
  local dry_run="${1:-${PG_DRY_RUN:-0}}"

  if ! command -v systemctl >/dev/null 2>&1 || [[ ! -d /run/systemd/system ]]; then
    if [[ "$dry_run" == "1" ]]; then
      log_dry_run "systemd is not active in this environment; service registration would require a systemd-booted Debian host."
      return 0
    fi
    die "systemd is not active on this host (/run/systemd/system missing)."
  fi
  log_info "systemd check passed"
}

_nearest_existing_dir() {
  local target="$1"
  local current="$target"
  while [[ ! -d "$current" && "$current" != "/" ]]; do
    current="$(dirname "$current")"
  done
  printf '%s' "$current"
}

check_disk_space() {
  local target_path="$1"
  local min_mb="${2:-$DEFAULT_MIN_DISK_MB}"
  local avail_mb="${3:-}"

  if [[ -z "$avail_mb" ]]; then
    local check_dir
    check_dir="$(_nearest_existing_dir "$target_path")"
    avail_mb="$(df -Pm "$check_dir" | awk 'NR==2 {print $4}')"
  fi

  if [[ ! "$avail_mb" =~ ^[0-9]+$ ]]; then
    die "Unable to determine available disk space for $target_path"
  fi

  if ((avail_mb < min_mb)); then
    die "Insufficient disk space at $target_path: ${avail_mb}MB available, at least ${min_mb}MB required."
  fi
  log_info "Disk space check passed for $target_path: ${avail_mb}MB available"
}

is_port_listening_in_ss_output() {
  local port="$1"
  local ss_output="$2"
  local line local_addr

  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -z "$line" ]] && continue
    local_addr="$(awk '{print $4}' <<<"$line")"
    if [[ "$local_addr" =~ :${port}$ ]]; then
      return 0
    fi
  done <<<"$ss_output"

  return 1
}

_is_port_listening() {
  local port="$1"
  local ss_override="${2:-}"

  if [[ -n "$ss_override" || "${_PG_TEST_SS_OVERRIDE_SET:-0}" == "1" ]]; then
    is_port_listening_in_ss_output "$port" "$ss_override"
    return $?
  fi

  if command -v ss >/dev/null 2>&1; then
    local ss_out
    ss_out="$(ss -H -ltn 2>/dev/null || true)"
    is_port_listening_in_ss_output "$port" "$ss_out"
    return $?
  elif command -v lsof >/dev/null 2>&1; then
    lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1
    return $?
  else
    log_warn "Neither 'ss' nor 'lsof' found; skipping listening port check for $port."
    return 1
  fi
}

check_port_available() {
  local port="$1"
  local service_name="$2"
  local ss_override="${3:-}"
  local active_override="${4:-}"

  if _is_port_listening "$port" "$ss_override"; then
    local is_target_active=1
    if [[ -n "$active_override" ]]; then
      [[ "$active_override" == "active" ]] && is_target_active=0
    elif command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet "$service_name" 2>/dev/null; then
      is_target_active=0
    fi

    if ((is_target_active == 0)); then
      log_info "Port $port is already served by active $service_name (idempotent re-run)."
      return 0
    fi

    die "TCP port $port is already in use by another process. Specify a different port with --port <port>."
  fi

  log_info "Port check passed: TCP port $port is available"
}

run_preflight_checks() {
  log_info "Running pre-flight environment checks..."
  check_debian_os
  check_root_privileges "$EUID" "$PG_DRY_RUN"
  check_systemd_available "$PG_DRY_RUN"
  check_disk_space "$PG_PREFIX" "$DEFAULT_MIN_DISK_MB"
  check_disk_space "$PG_DATA_DIR" "$DEFAULT_MIN_DISK_MB"
  check_port_available "$PG_PORT" "$PG_SERVICE_NAME"
}
