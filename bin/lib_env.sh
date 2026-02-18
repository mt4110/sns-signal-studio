#!/usr/bin/env bash

# Best-effort bootstrap for Nix on macOS/Linux.
# If `nix` is not in PATH, try known profile paths, then scan common directories.
bootstrap_nix_env() {
  if [ "${OPENCRAW_SKIP_NIX_BOOTSTRAP:-0}" = "1" ]; then
    return 0
  fi

  if command -v nix >/dev/null 2>&1; then
    return 0
  fi

  add_path_if_dir() {
    _dir="$1"
    if [ -d "${_dir}" ]; then
      case ":${PATH:-}:" in
        *:"${_dir}":*) ;;
        *) PATH="${_dir}:${PATH:-}" ;;
      esac
    fi
  }

  add_path_if_dir "/nix/var/nix/profiles/default/bin"
  add_path_if_dir "${HOME}/.nix-profile/bin"
  add_path_if_dir "/etc/profiles/per-user/${USER:-}/bin"
  export PATH

  if command -v nix >/dev/null 2>&1; then
    return 0
  fi

  for _profile_script in \
    "/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh" \
    "/nix/var/nix/profiles/default/etc/profile.d/nix.sh" \
    "${HOME}/.nix-profile/etc/profile.d/nix.sh" \
    "/etc/profile.d/nix.sh" \
    "/usr/local/etc/profile.d/nix.sh" \
    "/opt/homebrew/etc/profile.d/nix.sh"; do
    if [ -r "${_profile_script}" ]; then
      # shellcheck disable=SC1090
      . "${_profile_script}" >/dev/null 2>&1 || true
      if command -v nix >/dev/null 2>&1; then
        return 0
      fi
    fi
  done

  _scan_found="$(
    find \
      /nix \
      "${HOME}/.nix-profile" \
      /etc \
      /usr/local/etc \
      /opt/homebrew/etc \
      -maxdepth 6 \
      -type f \
      \( -name "nix.sh" -o -name "nix-daemon.sh" \) \
      2>/dev/null | head -n 1
  )"

  if [ -n "${_scan_found}" ] && [ -r "${_scan_found}" ]; then
    # shellcheck disable=SC1090
    . "${_scan_found}" >/dev/null 2>&1 || true
  fi

  if [ "${OPENCRAW_VERBOSE_ENV:-0}" = "1" ] && ! command -v nix >/dev/null 2>&1; then
    echo "[env] nix not found after bootstrap scan" >&2
  fi

  return 0
}
