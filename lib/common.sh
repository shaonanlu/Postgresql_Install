#!/usr/bin/env bash
# Common logging, error handling, cleanup trap registry, and command execution helpers.

if [[ -n "${_PG_COMMON_SH_LOADED:-}" ]]; then
  return 0
fi
_PG_COMMON_SH_LOADED=1

PG_DRY_RUN="${PG_DRY_RUN:-0}"
PG_KEEP_BUILD_DIR="${PG_KEEP_BUILD_DIR:-0}"

declare -a CLEANUP_PATHS=()
declare -a SENSITIVE_CLEANUP_PATHS=()

_log_ts() {
  date '+%Y-%m-%d %H:%M:%S'
}

log_info() {
  printf '[%s] [INFO] %s\n' "$(_log_ts)" "$*"
}

log_warn() {
  printf '[%s] [WARN] %s\n' "$(_log_ts)" "$*" >&2
}

log_error() {
  printf '[%s] [ERROR] %s\n' "$(_log_ts)" "$*" >&2
}

log_dry_run() {
  printf '[%s] [DRY-RUN] %s\n' "$(_log_ts)" "$*"
}

die() {
  log_error "$*"
  exit 1
}

register_cleanup_path() {
  local path="$1"
  [[ -n "$path" ]] || return 0
  CLEANUP_PATHS+=("$path")
}

register_sensitive_cleanup_path() {
  local path="$1"
  [[ -n "$path" ]] || return 0
  SENSITIVE_CLEANUP_PATHS+=("$path")
}

cleanup_on_exit() {
  local exit_code=$?
  local path

  # Sensitive files (e.g. --pwfile) are ALWAYS removed regardless of --keep-build-dir
  if ((${#SENSITIVE_CLEANUP_PATHS[@]} > 0)); then
    for path in "${SENSITIVE_CLEANUP_PATHS[@]}"; do
      if [[ -n "$path" && -e "$path" ]]; then
        rm -f "$path" 2>/dev/null || true
      fi
    done
  fi

  if [[ "${PG_KEEP_BUILD_DIR:-0}" != "1" ]] && ((${#CLEANUP_PATHS[@]} > 0)); then
    for path in "${CLEANUP_PATHS[@]}"; do
      if [[ -n "$path" && "$path" != "/" && -e "$path" ]]; then
        rm -rf "$path" 2>/dev/null || true
      fi
    done
  elif [[ "${PG_KEEP_BUILD_DIR:-0}" == "1" ]] && ((${#CLEANUP_PATHS[@]} > 0)); then
    log_info "Keeping temporary build path(s) due to --keep-build-dir"
  fi

  return "$exit_code"
}

run_cmd() {
  if [[ "${PG_DRY_RUN:-0}" == "1" ]]; then
    log_dry_run "Would run: $*"
    return 0
  fi
  "$@"
}
