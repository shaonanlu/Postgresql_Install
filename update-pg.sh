#!/usr/bin/env bash
# Safe same-major minor-version updater for PostgreSQL source builds on Debian (12/13).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"
# shellcheck source=lib/cli.sh
source "${SCRIPT_DIR}/lib/cli.sh"
# shellcheck source=lib/preflight.sh
source "${SCRIPT_DIR}/lib/preflight.sh"
# shellcheck source=lib/build.sh
source "${SCRIPT_DIR}/lib/build.sh"
# shellcheck source=lib/service.sh
source "${SCRIPT_DIR}/lib/service.sh"
# shellcheck source=lib/upgrade.sh
source "${SCRIPT_DIR}/lib/upgrade.sh"

trap cleanup_on_exit EXIT INT TERM

print_update_summary() {
  log_info "=== Resolved Update Configuration ==="
  log_info "  Target Version   : ${PG_VERSION} (major: ${PG_MAJOR})"
  log_info "  Install Prefix   : ${PG_PREFIX}"
  log_info "  TCP Port         : ${PG_PORT}"
  log_info "  Cache Directory  : ${PG_CACHE_DIR}"
  log_info "  systemd Service  : ${PG_SERVICE_NAME}"
  log_info "  LLVM JIT         : ${PG_WITH_LLVM}"
  log_info "  Keep Build Dir   : ${PG_KEEP_BUILD_DIR}"
  log_info "  Cleanup Backup   : ${PG_CLEANUP_BACKUP}"
  log_info "  Dry Run          : ${PG_DRY_RUN}"
}

main() {
  parse_update_cli_args "$@"
  if ((PG_SHOW_HELP == 1)); then
    print_update_usage
    exit 0
  fi

  resolve_update_config
  print_update_summary

  run_minor_update

  if [[ "${PG_DRY_RUN:-0}" == "1" ]]; then
    log_dry_run "Dry-run complete. No changes were made to the system."
  else
    log_info "=== Minor Update Complete ==="
    log_info "Service status : systemctl status ${PG_SERVICE_NAME}"
  fi
}

main "$@"
