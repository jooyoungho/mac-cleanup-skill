#!/bin/bash
# mac-cleanup shared library: preflight checks, path guards and the target allowlist.
# Written for the bash 3.2 that ships with macOS. Source this file; do not execute it.
# shellcheck disable=SC2034  # variables set here are read by the scripts that source this file

mc_die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

# Refuse to run anywhere a mistake could reach beyond one user's own files.
# Sets HOME_REAL, the physical (symlink-free) home directory every path is checked against.
mc_preflight() {
  [ "$(uname -s)" = "Darwin" ] || mc_die "mac-cleanup only supports macOS"
  [ "$(id -u)" -ne 0 ] || mc_die "refusing to run as root; run as your normal user, without sudo"
  [ -n "${HOME:-}" ] || mc_die "HOME is not set"
  case "$HOME" in
    /*) ;;
    *) mc_die "HOME must be an absolute path" ;;
  esac
  [ -d "$HOME" ] || mc_die "HOME does not exist: $HOME"
  HOME_REAL="$(cd "$HOME" && pwd -P)" || mc_die "cannot resolve HOME"
  case "$HOME_REAL" in
    / | /Users | /var | /tmp | /private | /private/var | /private/tmp | /System* | /Library* | /Applications*)
      mc_die "HOME points at a system location: $HOME_REAL"
      ;;
  esac
  [ -O "$HOME_REAL" ] || mc_die "HOME is not owned by the current user: $HOME_REAL"
}

# mc_human <kilobytes> -> 1.2G / 340M / 12K
mc_human() {
  awk -v k="${1:-0}" 'BEGIN {
    if (k >= 1048576) printf "%.1fG", k / 1048576
    else if (k >= 1024) printf "%.0fM", k / 1024
    else printf "%dK", k
  }'
}

# mc_du_kb <path> -> allocated size in KB (0 if missing or unreadable)
mc_du_kb() {
  if [ ! -e "$1" ]; then
    echo 0
    return 0
  fi
  du -sk "$1" 2>/dev/null | awk 'NR == 1 { print $1 + 0; found = 1 } END { if (!found) print 0 }'
}

# mc_tilde <abs path> -> same path with the home directory shown as ~
mc_tilde() {
  # shellcheck disable=SC2088  # a literal ~ is printed on purpose, for display
  case "$1" in
    "$HOME_REAL"/*) printf '~/%s' "${1#"$HOME_REAL"/}" ;;
    *) printf '%s' "$1" ;;
  esac
}

# mc_abs <path from the target table> -> absolute path (relative paths are under home)
mc_abs() {
  case "$1" in
    /*) printf '%s' "$1" ;;
    *) printf '%s/%s' "$HOME_REAL" "$1" ;;
  esac
}

# mc_fn <target id> -> shell-safe suffix (xcode-derived-data -> xcode_derived_data)
mc_fn() {
  printf '%s' "$1" | tr '-' '_'
}

# mc_guard_dir <abs path>
# Returns 0 only when it is safe to delete the *contents* of the directory.
# On refusal, MC_GUARD_REASON says why. This is defence in depth: paths only ever
# come from the allowlist below, and are still re-checked right before deletion.
mc_guard_dir() {
  local p="$1" real rel
  MC_GUARD_REASON=""
  case "$p" in
    "$HOME_REAL"/*) ;;
    *)
      MC_GUARD_REASON="is outside the home directory"
      return 1
      ;;
  esac
  case "$p/" in
    */../* | */./*)
      MC_GUARD_REASON="contains . or .. path components"
      return 1
      ;;
  esac
  if [ -L "$p" ]; then
    MC_GUARD_REASON="is a symlink (symlinks are never followed)"
    return 1
  fi
  if [ ! -d "$p" ]; then
    MC_GUARD_REASON="is not a directory"
    return 1
  fi
  real="$(cd "$p" 2>/dev/null && pwd -P)" || {
    MC_GUARD_REASON="cannot be opened"
    return 1
  }
  if [ "$real" != "$p" ]; then
    MC_GUARD_REASON="resolves through a symlink to $real (symlinks are never followed)"
    return 1
  fi
  if [ ! -O "$p" ]; then
    MC_GUARD_REASON="is not owned by the current user"
    return 1
  fi
  rel="${p#"$HOME_REAL"/}"
  case "$rel" in
    .Trash) ;;
    */*) ;;
    *)
      MC_GUARD_REASON="is a top-level folder of the home directory"
      return 1
      ;;
  esac
  return 0
}

# mc_empty_dir <abs dir that already passed mc_guard_dir>
# Removes what is inside the directory and keeps the directory itself.
# rm -rf does not follow symlinks, so links inside a cache only lose the link.
mc_empty_dir() {
  find "$1" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + 2>/dev/null
  return 0
}

# mc_busy <spec> -> 0 when the owning app is running.
# spec: "-" (never busy), a process name for pgrep -x, or f:<pattern> for pgrep -f.
mc_busy() {
  case "${1:--}" in
    -) return 1 ;;
    f:*) pgrep -f "${1#f:}" >/dev/null 2>&1 ;;
    *) pgrep -x "$1" >/dev/null 2>&1 ;;
  esac
}

# mc_app_running <bundle id> -> 0 when a GUI app with that bundle id is running
mc_app_running() {
  lsappinfo list 2>/dev/null | grep -qF "bundleID=\"$1\""
}

# mc_have_simctl -> 0 when full Xcode (not just the Command Line Tools) is available.
# Checked without ever triggering the "install developer tools" dialog.
mc_have_simctl() {
  xcode-select -p >/dev/null 2>&1 && xcrun -f simctl >/dev/null 2>&1
}

# ---------------------------------------------------------------------------
# Target allowlist. clean.sh can delete nothing that is not listed here
# (plus cache:<name>, see mc_valid_cache_name).
#
#   id | tier | type | paths | busy | description
#
#   tier   safe    regenerates automatically; only costs a slower next run
#          review  reclaimable, but something is lost; confirm each one
#          manual  reported only; never deleted by these scripts
#   type   dir     delete the contents of each ;-separated path (relative to ~)
#          cmd     handled by mc_clean_<id> in clean.sh
#          info    report only
#   busy   skip while this process is running (see mc_busy)
# ---------------------------------------------------------------------------
mc_targets() {
  cat <<'EOF'
xcode-derived-data|safe|dir|Library/Developer/Xcode/DerivedData|Xcode|Xcode build products and indexes; rebuilt on the next build
xcode-previews|safe|dir|Library/Developer/Xcode/UserData/Previews|Xcode|SwiftUI preview data; rebuilt when previews run
xcode-device-support|safe|dir|Library/Developer/Xcode/iOS DeviceSupport;Library/Developer/Xcode/watchOS DeviceSupport;Library/Developer/Xcode/tvOS DeviceSupport;Library/Developer/Xcode/visionOS DeviceSupport|-|Symbols copied from connected devices; copied again on next connect
sim-caches|safe|dir|Library/Developer/CoreSimulator/Caches|-|Simulator shared caches; rebuilt on next simulator boot
sim-unavailable|safe|cmd|-|-|Simulators whose runtime is no longer installed
npm-cache|safe|dir|.npm/_cacache;.npm/_npx;.npm/_logs|-|npm download cache; packages are fetched again when needed
yarn-cache|safe|dir|Library/Caches/Yarn|-|Yarn download cache
pnpm-store|safe|cmd|Library/pnpm/store|-|pnpm store; prunes only packages no project references
bun-cache|safe|dir|.bun/install/cache|-|Bun download cache
pip-cache|safe|dir|Library/Caches/pip|-|pip download and wheel cache
uv-cache|safe|dir|.cache/uv|-|uv download and build cache
homebrew-cache|safe|dir|Library/Caches/Homebrew|-|Homebrew downloaded bottles and installers
cocoapods-cache|safe|dir|Library/Caches/CocoaPods|-|CocoaPods spec and pod download cache
go-build-cache|safe|dir|Library/Caches/go-build|-|Go build cache
gradle-cache|safe|dir|.gradle/caches|f:GradleDaemon|Gradle dependency and build cache; next build downloads again
cargo-cache|safe|dir|.cargo/registry/cache;.cargo/registry/src|-|Cargo crate downloads; fetched again on next build
chrome-cache|safe|dir|Library/Caches/Google/Chrome|Google Chrome|Chrome web cache (not history, logins or bookmarks)
firefox-cache|safe|dir|Library/Caches/Firefox|firefox|Firefox web cache (not history, logins or bookmarks)
old-logs|safe|cmd|Library/Logs|-|Log files in ~/Library/Logs older than 7 days
trash|review|dir|.Trash|-|Everything in the Trash; permanent
xcode-archives|review|dir|Library/Developer/Xcode/Archives|-|Xcode archives; holds dSYMs needed to symbolicate crashes of shipped builds
sim-data|review|cmd|Library/Developer/CoreSimulator/Devices|-|Apps and data inside every simulator (erase all content and settings)
sim-runtimes|manual|info|-|-|Installed simulator runtimes; several GB each
docker|manual|info|-|-|Docker images, containers and volumes
android-avd|manual|info|.android/avd|-|Android emulator devices
android-system-images|manual|info|Library/Android/sdk/system-images|-|Android emulator system images
ios-backups|manual|info|Library/Application Support/MobileSync/Backup|-|Local iPhone and iPad backups
tm-snapshots|manual|info|-|-|Time Machine local snapshots
EOF
}

# mc_target_line <id> -> the table line for that id (empty if unknown)
mc_target_line() {
  mc_targets | awk -F'|' -v id="$1" '$1 == id { print; exit }'
}

# Folders in ~/Library/Caches that already have a named target above.
mc_cache_is_covered() {
  case "$1" in
    Yarn | pip | Homebrew | CocoaPods | go-build | Google | Firefox) return 0 ;;
  esac
  return 1
}

# mc_valid_cache_name <name> -> 0 when cache:<name> may be cleaned.
# One folder name directly inside ~/Library/Caches, never Apple's own caches.
mc_valid_cache_name() {
  case "$1" in
    "" | . | .. | */* | .* | com.apple.* | *[[:cntrl:]]*) return 1 ;;
  esac
  return 0
}

# ---- sizes and notes for targets that are not a plain directory ------------

mc_size_old_logs() {
  local d="$HOME_REAL/Library/Logs"
  [ -d "$d" ] || {
    echo 0
    return 0
  }
  find "$d" -type f -mtime +7 -exec du -k {} + 2>/dev/null | awk '{ s += $1 } END { print s + 0 }'
}

mc_note_sim_unavailable() {
  local n
  mc_have_simctl || return 0
  n="$(xcrun simctl list devices unavailable 2>/dev/null | grep -c -E '\([0-9A-Fa-f-]{36}\)')"
  [ "${n:-0}" -gt 0 ] && printf '%s unavailable simulator(s)' "$n"
  return 0
}

mc_size_sim_runtimes() {
  mc_have_simctl || {
    echo 0
    return 0
  }
  xcrun simctl runtime list -j 2>/dev/null |
    awk -F: '/"sizeBytes"/ { gsub(/[^0-9]/, "", $2); s += $2 } END { printf "%d\n", s / 1024 }'
}

mc_note_docker() {
  command -v docker >/dev/null 2>&1 && printf "Docker found; measure with 'docker system df'"
  return 0
}

mc_note_tm_snapshots() {
  local n
  n="$(tmutil listlocalsnapshots / 2>/dev/null | grep -c 'com\.apple')"
  [ "${n:-0}" -gt 0 ] && printf '%s local snapshot(s); macOS frees these on its own when space runs low' "$n"
  return 0
}
