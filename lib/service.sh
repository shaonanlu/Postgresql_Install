#!/usr/bin/env bash
# systemd unit registration (Type=notify) and /etc/profile.d PATH integration with preserve-existing protection.

if [[ -n "${_PG_SERVICE_SH_LOADED:-}" ]]; then
  return 0
fi
_PG_SERVICE_SH_LOADED=1

render_systemd_unit() {
  local major="$1"
  local prefix="$2"
  local data_dir="$3"

  cat <<EOF
[Unit]
Description=PostgreSQL ${major} database server (source build)
Documentation=https://www.postgresql.org/docs/${major}/
After=network-online.target
Wants=network-online.target

[Service]
Type=notify
User=postgres
Group=postgres
Environment=PGDATA=${data_dir}
ExecStart=${prefix}/bin/postgres -D ${data_dir}
ExecReload=/bin/kill -HUP \$MAINPID
KillMode=mixed
KillSignal=SIGINT
TimeoutSec=infinity
OOMScoreAdjust=-1000

[Install]
WantedBy=multi-user.target
EOF
}

render_profile_script() {
  local prefix="$1"
  cat <<EOF
# Added by postgresql-source-installer
case ":\${PATH}:" in
  *:"${prefix}/bin":*) ;;
  *) export PATH="${prefix}/bin:\${PATH}" ;;
esac
EOF
}

write_file_if_absent() {
  local target_path="$1"
  local content="$2"
  local mode="${3:-0644}"

  if [[ -e "$target_path" ]]; then
    log_info "Preserving existing file without overwriting: $target_path"
    return 0
  fi

  if [[ "${PG_DRY_RUN:-0}" == "1" ]]; then
    log_dry_run "Would create file $target_path (mode $mode)"
    return 0
  fi

  mkdir -p "$(dirname "$target_path")"
  printf '%s\n' "$content" >"$target_path"
  chmod "$mode" "$target_path"
  log_info "Created $target_path"
}

setup_systemd_service() {
  local unit_content
  unit_content="$(render_systemd_unit "$PG_MAJOR" "$PG_PREFIX" "$PG_DATA_DIR")"
  write_file_if_absent "$PG_UNIT_PATH" "$unit_content" "0644"

  if [[ "${PG_DRY_RUN:-0}" == "1" ]]; then
    log_dry_run "Would run: systemctl daemon-reload"
    log_dry_run "Would run: systemctl enable ${PG_SERVICE_NAME}"
    log_dry_run "Would ensure ${PG_SERVICE_NAME} is started and active"
    return 0
  fi

  systemctl daemon-reload
  systemctl enable "$PG_SERVICE_NAME"

  if systemctl is-active --quiet "$PG_SERVICE_NAME"; then
    log_info "Service ${PG_SERVICE_NAME} is already active."
  else
    log_info "Starting ${PG_SERVICE_NAME}..."
    systemctl start "$PG_SERVICE_NAME"
  fi

  if ! systemctl is-active --quiet "$PG_SERVICE_NAME"; then
    die "Service ${PG_SERVICE_NAME} failed to reach active state. Check 'journalctl -u ${PG_SERVICE_NAME}'."
  fi
  log_info "Service ${PG_SERVICE_NAME} is active and running."
}

setup_shell_profile() {
  local profile_content
  profile_content="$(render_profile_script "$PG_PREFIX")"
  write_file_if_absent "$PG_PROFILE_PATH" "$profile_content" "0644"
}
