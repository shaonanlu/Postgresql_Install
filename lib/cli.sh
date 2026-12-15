#!/usr/bin/env bash
# CLI argument parsing, safe allowlisted .env loader, version validation, and Scheme A path resolution.

if [[ -n "${_PG_CLI_SH_LOADED:-}" ]]; then
  return 0
fi
_PG_CLI_SH_LOADED=1

DEFAULT_PG_VERSION="17.12"
DEFAULT_PG_PORT="5432"
DEFAULT_PG_CACHE_DIR="/var/cache/postgresql-source-installer"

print_usage() {
  cat <<'EOF'
Usage: install-pg.sh [OPTIONS]

Build and install PostgreSQL from official source on Debian (12/13) with systemd.

Options:
  --version <ver>       PostgreSQL version (major.minor, >= 15; default: 17.12)
  --prefix <dir>        Install prefix (default: /usr/local/pgsql/<major>)
  --data-dir <dir>      PGDATA directory (default: /var/lib/postgresql/<major>/data)
  --port <port>         TCP port to listen on (default: 5432)
  --env-file <file>     Optional .env file for config/superuser password overrides
  --cache-dir <dir>     Source tarball cache directory (default: /var/cache/postgresql-source-installer)
  --with-llvm           Enable LLVM JIT compilation support (--with-llvm)
  --keep-build-dir      Keep temporary build directory on exit
  --dry-run             Preview checks and planned steps without modifying the system
  --help, -h            Show this help message and exit
EOF
}

_trim_ws() {
  local val="$1"
  val="${val#"${val%%[![:space:]]*}"}"
  val="${val%"${val##*[![:space:]]}"}"
  printf '%s' "$val"
}

_strip_matching_quotes() {
  local val="$1"
  local len=${#val}
  if ((len >= 2)); then
    local first="${val:0:1}"
    local last="${val: -1}"
    if [[ "$first" == '"' && "$last" == '"' ]] || [[ "$first" == "'" && "$last" == "'" ]]; then
      printf '%s' "${val:1:len-2}"
      return 0
    fi
  fi
  printf '%s' "$val"
}

init_cli_state() {
  CLI_PG_VERSION=""
  CLI_PG_PREFIX=""
  CLI_PG_DATA_DIR=""
  CLI_PG_PORT=""
  CLI_PG_CACHE_DIR=""
  CLI_PG_WITH_LLVM=""
  PG_ENV_FILE=""
  PG_KEEP_BUILD_DIR=0
  PG_DRY_RUN=0
  PG_SHOW_HELP=0

  ENV_PG_VERSION=""
  ENV_PG_PREFIX=""
  ENV_PG_DATA_DIR=""
  ENV_PG_PORT=""
  ENV_PG_CACHE_DIR=""
  ENV_PG_SUPERUSER_PASSWORD=""
  ENV_PG_WITH_LLVM=""
}

load_env_file() {
  local env_file="$1"
  [[ -f "$env_file" ]] || die "Env file not found: $env_file"
  [[ -r "$env_file" ]] || die "Env file is not readable: $env_file"

  local line_no=0
  local raw_line line key val
  while IFS= read -r raw_line || [[ -n "$raw_line" ]]; do
    line_no=$((line_no + 1))
    # Strip trailing CR if CRLF
    raw_line="${raw_line%$'\r'}"
    line="$(_trim_ws "$raw_line")"

    [[ -z "$line" ]] && continue
    [[ "$line" == \#* ]] && continue

    # Allow optional leading 'export '
    if [[ "$line" == export[[:space:]]* ]]; then
      line="$(_trim_ws "${line#export}")"
    fi

    if [[ "$line" != *=* ]]; then
      die "Invalid syntax in $env_file at line $line_no"
    fi

    key="$(_trim_ws "${line%%=*}")"
    val="$(_trim_ws "${line#*=}")"
    val="$(_strip_matching_quotes "$val")"

    case "$key" in
      PG_VERSION) ENV_PG_VERSION="$val" ;;
      PG_PREFIX) ENV_PG_PREFIX="$val" ;;
      PG_DATA_DIR) ENV_PG_DATA_DIR="$val" ;;
      PG_PORT) ENV_PG_PORT="$val" ;;
      PG_CACHE_DIR) ENV_PG_CACHE_DIR="$val" ;;
      PG_SUPERUSER_PASSWORD) ENV_PG_SUPERUSER_PASSWORD="$val" ;;
      PG_WITH_LLVM) ENV_PG_WITH_LLVM="$val" ;;
      *)
        die "Unsupported key '$key' in $env_file at line $line_no"
        ;;
    esac
  done <"$env_file"
}

parse_cli_args() {
  init_cli_state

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
      --data-dir)
        (($# >= 2)) || die "Option --data-dir requires an argument"
        CLI_PG_DATA_DIR="$2"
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

parse_pg_version() {
  local version="$1"
  if [[ ! "$version" =~ ^([0-9]+)\.([0-9]+)$ ]]; then
    die "Invalid PostgreSQL version '$version'. Expected format: <major>.<minor> (e.g. 17.12)"
  fi
  local major="${BASH_REMATCH[1]}"
  if ((10#$major < 15)); then
    die "Unsupported PostgreSQL major version '$major'. Minimum supported major version is 15."
  fi
  printf '%s' "$((10#$major))"
}

validate_port() {
  local port="$1"
  if [[ ! "$port" =~ ^[0-9]+$ ]] || ((10#$port < 1 || 10#$port > 65535)); then
    die "Invalid port '$port'. Must be an integer between 1 and 65535."
  fi
}

resolve_config() {
  if [[ -n "${PG_ENV_FILE:-}" ]]; then
    load_env_file "$PG_ENV_FILE"
  fi

  PG_VERSION="${CLI_PG_VERSION:-${ENV_PG_VERSION:-$DEFAULT_PG_VERSION}}"
  PG_MAJOR="$(parse_pg_version "$PG_VERSION")"

  PG_PORT="${CLI_PG_PORT:-${ENV_PG_PORT:-$DEFAULT_PG_PORT}}"
  validate_port "$PG_PORT"

  PG_CACHE_DIR="${CLI_PG_CACHE_DIR:-${ENV_PG_CACHE_DIR:-$DEFAULT_PG_CACHE_DIR}}"
  PG_PREFIX="${CLI_PG_PREFIX:-${ENV_PG_PREFIX:-/usr/local/pgsql/${PG_MAJOR}}}"
  PG_DATA_DIR="${CLI_PG_DATA_DIR:-${ENV_PG_DATA_DIR:-/var/lib/postgresql/${PG_MAJOR}/data}}"

  local raw_llvm="${CLI_PG_WITH_LLVM:-${ENV_PG_WITH_LLVM:-0}}"
  case "$raw_llvm" in
    0|false|no|OFF|off|"") PG_WITH_LLVM=0 ;;
    1|true|yes|ON|on) PG_WITH_LLVM=1 ;;
    *) die "Invalid PG_WITH_LLVM value '$raw_llvm' (expected 0 or 1)" ;;
  esac

  PG_SUPERUSER_PASSWORD="${ENV_PG_SUPERUSER_PASSWORD:-}"
  PG_SERVICE_NAME="postgresql-${PG_MAJOR}.service"
  PG_UNIT_PATH="/etc/systemd/system/${PG_SERVICE_NAME}"
  PG_PROFILE_PATH="/etc/profile.d/postgresql-${PG_MAJOR}.sh"
  PG_LD_CONF_PATH="/etc/ld.so.conf.d/postgresql-${PG_MAJOR}.conf"
}
