#!/usr/bin/env bash
# Debian build dependencies, official source fetch/SHA256 verification, and Autotools build/install.

if [[ -n "${_PG_BUILD_SH_LOADED:-}" ]]; then
  return 0
fi
_PG_BUILD_SH_LOADED=1

PG_SOURCE_BASE_URL="${PG_SOURCE_BASE_URL:-https://ftp.postgresql.org/pub/source}"

get_build_dependencies() {
  local with_llvm="${1:-0}"
  local -a pkgs=(
    build-essential
    pkg-config
    bzip2
    curl
    ca-certificates
    libssl-dev
    libicu-dev
    libreadline-dev
    zlib1g-dev
    liblz4-dev
    libzstd-dev
    libsystemd-dev
  )
  if [[ "$with_llvm" == "1" ]]; then
    pkgs+=(llvm-dev clang)
  fi
  printf '%s\n' "${pkgs[@]}"
}

build_configure_args() {
  local prefix="$1"
  local with_llvm="${2:-0}"
  local -a args=(
    "--prefix=${prefix}"
    "--with-openssl"
    "--with-icu"
    "--with-readline"
    "--with-zlib"
    "--with-lz4"
    "--with-zstd"
    "--with-systemd"
  )
  if [[ "$with_llvm" == "1" ]]; then
    args+=("--with-llvm")
  fi
  printf '%s\n' "${args[@]}"
}

parse_postgres_binary_version() {
  local output="$1"
  if [[ "$output" =~ ([0-9]+\.[0-9]+) ]]; then
    printf '%s' "${BASH_REMATCH[1]}"
    return 0
  fi
  return 1
}

detect_existing_installation() {
  local prefix="$1"
  local target_version="$2"
  local pg_bin="${prefix}/bin/postgres"

  if [[ ! -e "$pg_bin" ]]; then
    printf 'absent'
    return 0
  fi

  if [[ ! -x "$pg_bin" ]]; then
    printf 'conflict:unexecutable'
    return 0
  fi

  local ver_output installed_ver
  ver_output="$("$pg_bin" --version 2>/dev/null || true)"
  installed_ver="$(parse_postgres_binary_version "$ver_output" || true)"

  if [[ -z "$installed_ver" ]]; then
    printf 'conflict:unknown'
  elif [[ "$installed_ver" == "$target_version" ]]; then
    printf 'same'
  else
    printf 'conflict:%s' "$installed_ver"
  fi
}

verify_tarball_sha256() {
  local tarball_path="$1"
  local sha256_path="$2"

  [[ -f "$tarball_path" ]] || return 1
  [[ -f "$sha256_path" ]] || return 1

  local expected actual
  expected="$(awk 'NR==1 {print tolower($1)}' "$sha256_path")"
  [[ "$expected" =~ ^[0-9a-f]{64}$ ]] || return 1

  actual="$(sha256sum "$tarball_path" | awk '{print tolower($1)}')"
  [[ "$expected" == "$actual" ]]
}

install_build_dependencies() {
  local with_llvm="${1:-0}"
  local -a pkgs=()
  mapfile -t pkgs < <(get_build_dependencies "$with_llvm")

  log_info "Installing Debian build dependencies via apt-get..."
  run_cmd apt-get update
  run_cmd env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${pkgs[@]}"
}

fetch_and_verify_source() {
  local version="$1"
  local cache_dir="$2"
  local archive_name="postgresql-${version}.tar.bz2"
  local sha_name="${archive_name}.sha256"
  local tarball_path="${cache_dir}/${archive_name}"
  local sha_path="${cache_dir}/${sha_name}"
  local base_url="${PG_SOURCE_BASE_URL}/v${version}"

  if [[ "${PG_DRY_RUN:-0}" == "1" ]]; then
    if [[ -f "$tarball_path" && -f "$sha_path" ]] && verify_tarball_sha256 "$tarball_path" "$sha_path"; then
      log_dry_run "Cached tarball verified and would be reused: $tarball_path"
    else
      log_dry_run "Would download ${base_url}/${archive_name} and ${sha_name} into $cache_dir and verify SHA256"
    fi
    return 0
  fi

  mkdir -p "$cache_dir"

  if [[ -f "$tarball_path" && -f "$sha_path" ]] && verify_tarball_sha256 "$tarball_path" "$sha_path"; then
    log_info "Reusing verified cached source archive: $tarball_path"
    return 0
  fi

  local tarball_part="${tarball_path}.part"
  local sha_part="${sha_path}.part"
  register_sensitive_cleanup_path "$tarball_part"
  register_sensitive_cleanup_path "$sha_part"

  log_info "Downloading PostgreSQL ${version} source tarball and SHA256..."
  curl -fsSL --retry 3 --output "$tarball_part" "${base_url}/${archive_name}"
  curl -fsSL --retry 3 --output "$sha_part" "${base_url}/${sha_name}"

  if ! verify_tarball_sha256 "$tarball_part" "$sha_part"; then
    die "SHA256 verification failed for $tarball_part. Aborting without writing to cache or extracting."
  fi

  mv "$tarball_part" "$tarball_path"
  mv "$sha_part" "$sha_path"
  log_info "SHA256 verification passed for $archive_name"
}

build_and_install_postgres() {
  local status
  status="$(detect_existing_installation "$PG_PREFIX" "$PG_VERSION")"

  case "$status" in
    same)
      log_info "PostgreSQL ${PG_VERSION} is already installed at ${PG_PREFIX}; skipping compilation."
      return 0
      ;;
    conflict:*)
      local existing_ver="${status#conflict:}"
      die "Existing PostgreSQL binary at ${PG_PREFIX}/bin/postgres has version '${existing_ver}' (requested '${PG_VERSION}'). Aborting without overwriting."
      ;;
    absent)
      log_info "No existing PostgreSQL binary at ${PG_PREFIX}; proceeding with source build."
      ;;
  esac

  install_build_dependencies "$PG_WITH_LLVM"
  fetch_and_verify_source "$PG_VERSION" "$PG_CACHE_DIR"

  local -a cfg_args=()
  mapfile -t cfg_args < <(build_configure_args "$PG_PREFIX" "$PG_WITH_LLVM")

  if [[ "${PG_DRY_RUN:-0}" == "1" ]]; then
    log_dry_run "Would extract postgresql-${PG_VERSION}.tar.bz2 into temp build dir and run:"
    log_dry_run "  ./configure ${cfg_args[*]}"
    log_dry_run "  make -j\"$(nproc)\" world-bin"
    log_dry_run "  make install-world-bin"
    log_dry_run "  configure ${PG_LD_CONF_PATH} and run ldconfig"
    return 0
  fi

  local build_root
  build_root="$(mktemp -d "/tmp/pg-build-${PG_VERSION}.XXXXXX")"
  register_cleanup_path "$build_root"

  local tarball_path="${PG_CACHE_DIR}/postgresql-${PG_VERSION}.tar.bz2"
  local src_dir="${build_root}/postgresql-${PG_VERSION}"

  log_info "Extracting source archive into $build_root..."
  tar -xjf "$tarball_path" -C "$build_root"

  [[ -d "$src_dir" ]] || die "Expected source directory not found after extraction: $src_dir"

  log_info "Configuring PostgreSQL ${PG_VERSION}..."
  (
    cd "$src_dir"
    ./configure "${cfg_args[@]}"
    log_info "Building PostgreSQL and contrib modules (world-bin)..."
    make -j"$(nproc)" world-bin
    log_info "Installing PostgreSQL to ${PG_PREFIX}..."
    make install-world-bin
  )

  if [[ ! -f "$PG_LD_CONF_PATH" ]]; then
    printf '%s/lib\n' "$PG_PREFIX" >"$PG_LD_CONF_PATH"
    chmod 0644 "$PG_LD_CONF_PATH"
  fi
  ldconfig

  log_info "PostgreSQL ${PG_VERSION} installed at ${PG_PREFIX}"
}
