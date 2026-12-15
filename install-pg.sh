#!/usr/bin/env bash
# End-to-end PostgreSQL source installer for Debian (12/13) with systemd.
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
# shellcheck source=lib/cluster.sh
source "${SCRIPT_DIR}/lib/cluster.sh"
# shellcheck source=lib/service.sh
source "${SCRIPT_DIR}/lib/service.sh"

trap cleanup_on_exit EXIT INT TERM

print_resolved_summary() {
  local pw_status="(unset)"
  [[ -n "${PG_SUPERUSER_PASSWORD:-}" ]] && pw_status="(set)"

  log_info "=== Resolved Configuration ==="
  log_info "  PostgreSQL Version : ${PG_VERSION} (major: ${PG_MAJOR})"
  log_info "  Install Prefix     : ${PG_PREFIX}"
  log_info "  Data Directory     : ${PG_DATA_DIR}"
  log_info "  TCP Port           : ${PG_PORT}"
  log_info "  Cache Directory    : ${PG_CACHE_DIR}"
  log_info "  systemd Service    : ${PG_SERVICE_NAME}"
  log_info "  Profile Script     : ${PG_PROFILE_PATH}"
  log_info "  LLVM JIT           : ${PG_WITH_LLVM}"
  log_info "  Superuser Password : ${pw_status}"
  log_info "  Keep Build Dir     : ${PG_KEEP_BUILD_DIR}"
  log_info "  Dry Run            : ${PG_DRY_RUN}"
}

main() {
  parse_cli_args "$@"
  if ((PG_SHOW_HELP == 1)); then
    print_usage
    exit 0
  fi

  resolve_config
  print_resolved_summary

  run_preflight_checks
  build_and_install_postgres
  init_postgres_cluster
  setup_systemd_service
  setup_shell_profile

  if [[ "${PG_DRY_RUN:-0}" == "1" ]]; then
    log_dry_run "Dry-run complete. No changes were made to the system."
  else
    log_info "=== Installation Complete ==="
    log_info "Connect locally: sudo -u postgres ${PG_PREFIX}/bin/psql -p ${PG_PORT}"
    log_info "Service status : systemctl status ${PG_SERVICE_NAME}"
    log_info "Reload PATH    : source ${PG_PROFILE_PATH}"
  fi
}

main "$@"
