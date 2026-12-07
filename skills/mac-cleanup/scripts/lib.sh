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
# spec: "-" (never busy), a process name for pgrep -x, or f:<regex> for pgrep -f.
# Either form may end in =<Label>, the name shown to the user.
mc_busy() {
  local spec="${1:--}"
  spec="${spec%%=*}"
  case "$spec" in
    -) return 1 ;;
    f:*) pgrep -f "${spec#f:}" >/dev/null 2>&1 ;;
    *) pgrep -x "$spec" >/dev/null 2>&1 ;;
  esac
}

# mc_busy_name <spec> -> the app name to show for a busy spec
mc_busy_name() {
  case "$1" in
    *=*) printf '%s' "${1##*=}" ;;
    f:*) printf '%s' "${1#f:}" ;;
    *) printf '%s' "$1" ;;
  esac
}

# Cache folders that Chromium and Electron create inside an app's data folder.
# Everything else in that folder (settings, logins, local databases) is left alone.
mc_chromium_cache_names() {
  cat <<'NAMES'
Cache
Code Cache
GPUCache
DawnCache
DawnGraphiteCache
DawnWebGPUCache
GrShaderCache
GraphiteDawnCache
ShaderCache
CachedData
CachedExtensionVSIXs
CachedProfilesData
logs
NAMES
}

# mc_expand_paths <;-separated paths from the target table> -> one absolute path per line.
# A plain entry is one folder. An entry starting with @ is a Chromium/Electron data
# folder: it expands to the cache folders above, found at the top level, inside a
# profile folder (one level down) or inside Partitions/<name>.
mc_expand_paths() {
  local list entry root name d
  [ "$1" != "-" ] || return 0
  IFS=';' read -r -a list <<<"$1"
  for entry in "${list[@]}"; do
    case "$entry" in
      @*)
        root="$(mc_abs "${entry#@}")"
        [ -d "$root" ] || continue
        while IFS= read -r name; do
          for d in "$root/$name" "$root"/*/"$name" "$root"/Partitions/*/"$name"; do
            [ -d "$d" ] && printf '%s\n' "$d"
          done
        done < <(mc_chromium_cache_names)
        ;;
      *) printf '%s\n' "$(mc_abs "$entry")" ;;
    esac
  done
  return 0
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
#   type   dir     delete the contents of each ;-separated path (relative to ~);
#                  @path means "the cache folders inside this Chromium/Electron
#                  data folder", see mc_expand_paths
#          cmd     handled by mc_clean_<id> in clean.sh
#          info    report only
#   busy   skip while this process is running (see mc_busy). A regex here cannot
#          contain |, the column separator: the Adobe entry spells out
#          Premiere, After Effects, Audition and Media Encoder with character classes.
#
# A target belongs in "safe" only if the tool that owns it rebuilds or downloads
# it again without the user doing anything.
# ---------------------------------------------------------------------------
mc_targets() {
  cat <<'TARGETS'
xcode-derived-data|safe|dir|Library/Developer/Xcode/DerivedData|Xcode|Xcode build products and indexes; rebuilt on the next build
xcode-previews|safe|dir|Library/Developer/Xcode/UserData/Previews|Xcode|SwiftUI preview data; rebuilt when previews run
xcode-device-support|safe|dir|Library/Developer/Xcode/iOS DeviceSupport;Library/Developer/Xcode/watchOS DeviceSupport;Library/Developer/Xcode/tvOS DeviceSupport;Library/Developer/Xcode/visionOS DeviceSupport|-|Symbols copied from connected devices; copied again on next connect
sim-caches|safe|dir|Library/Developer/CoreSimulator/Caches|-|Simulator shared caches; rebuilt on next simulator boot
sim-unavailable|safe|cmd|-|-|Simulators whose runtime is no longer installed
swiftpm-cache|safe|dir|Library/Caches/org.swift.swiftpm|-|Swift Package Manager download cache
carthage-cache|safe|dir|Library/Caches/org.carthage.CarthageKit|-|Carthage download cache
npm-cache|safe|dir|.npm/_cacache;.npm/_npx;.npm/_logs|-|npm download cache; packages are fetched again when needed
yarn-cache|safe|dir|Library/Caches/Yarn|-|Yarn download cache
pnpm-store|safe|cmd|Library/pnpm/store|-|pnpm store; prunes only packages no project references
pnpm-cache|safe|dir|Library/Caches/pnpm|-|pnpm registry metadata cache
bun-cache|safe|dir|.bun/install/cache|-|Bun download cache
deno-cache|safe|dir|Library/Caches/deno|-|Deno module and compile cache
node-tool-caches|safe|dir|Library/Caches/node-gyp;Library/Caches/electron;Library/Caches/electron-builder;Library/Caches/typescript|-|Node headers, Electron downloads and TypeScript typings fetched by build tools
pip-cache|safe|dir|Library/Caches/pip|-|pip download and wheel cache
uv-cache|safe|dir|.cache/uv|-|uv download and build cache
poetry-cache|safe|dir|Library/Caches/pypoetry/artifacts;Library/Caches/pypoetry/cache|-|Poetry download cache (its virtualenvs are kept)
precommit-cache|safe|dir|.cache/pre-commit|-|pre-commit hook environments; rebuilt on the next commit
homebrew-cache|safe|dir|Library/Caches/Homebrew|-|Homebrew downloaded bottles and installers
cocoapods-cache|safe|dir|Library/Caches/CocoaPods|-|CocoaPods spec and pod download cache
go-build-cache|safe|dir|Library/Caches/go-build|-|Go build cache
go-mod-cache|safe|cmd|go/pkg/mod|-|Go module downloads; fetched again on next build
gradle-cache|safe|dir|.gradle/caches|f:GradleDaemon=Gradle|Gradle dependency and build cache; next build downloads again
gradle-wrapper|safe|dir|.gradle/wrapper/dists|f:GradleDaemon=Gradle|Gradle versions downloaded by gradlew; fetched again when a project needs one
android-cache|safe|dir|.android/cache;.android/build-cache|-|Android SDK tool and build caches
cargo-cache|safe|dir|.cargo/registry/cache;.cargo/registry/src;.cargo/git/checkouts;.cargo/git/db|-|Cargo crate downloads; fetched again on next build
chrome-cache|safe|dir|Library/Caches/Google/Chrome;@Library/Application Support/Google/Chrome|Google Chrome|Chrome web and code cache (not history, logins or bookmarks)
edge-cache|safe|dir|Library/Caches/Microsoft Edge;@Library/Application Support/Microsoft Edge|Microsoft Edge|Edge web and code cache (not history, logins or bookmarks)
brave-cache|safe|dir|Library/Caches/BraveSoftware/Brave-Browser;@Library/Application Support/BraveSoftware/Brave-Browser|Brave Browser|Brave web and code cache (not history, logins or bookmarks)
arc-cache|safe|dir|Library/Caches/Arc;@Library/Application Support/Arc/User Data|Arc|Arc web and code cache (not history, logins or bookmarks)
firefox-cache|safe|dir|Library/Caches/Firefox|firefox=Firefox|Firefox web cache (not history, logins or bookmarks)
vscode-cache|safe|dir|@Library/Application Support/Code|f:Visual Studio Code.app/Contents/MacOS=Visual Studio Code|VS Code caches and logs (not settings, extensions or workspaces)
cursor-cache|safe|dir|@Library/Application Support/Cursor|f:Cursor.app/Contents/MacOS=Cursor|Cursor caches and logs (not settings, extensions or workspaces)
slack-cache|safe|dir|@Library/Application Support/Slack|f:Slack.app/Contents/MacOS=Slack|Slack caches and logs (not workspaces or logins)
discord-cache|safe|dir|@Library/Application Support/discord|f:Discord.app/Contents/MacOS=Discord|Discord caches and logs (not logins)
notion-cache|safe|dir|@Library/Application Support/Notion|f:Notion.app/Contents/MacOS=Notion|Notion caches and logs (not logins; offline pages sync again)
figma-cache|safe|dir|@Library/Application Support/Figma|f:Figma.app/Contents/MacOS=Figma|Figma caches and logs (not logins)
claude-desktop-cache|safe|dir|@Library/Application Support/Claude|f:Claude.app/Contents/MacOS=Claude|Claude desktop app caches and logs (not chats, settings or logins)
postman-cache|safe|dir|@Library/Application Support/Postman|f:Postman.app/Contents/MacOS=Postman|Postman caches and logs (not collections or logins)
obsidian-cache|safe|dir|@Library/Application Support/obsidian|f:Obsidian.app/Contents/MacOS=Obsidian|Obsidian app caches and logs (vaults are untouched)
adobe-media-cache|safe|dir|Library/Application Support/Adobe/Common/Media Cache Files;Library/Application Support/Adobe/Common/Media Cache;Library/Application Support/Adobe/Common/Peak Files|f:Adobe [PAM][rfue][etd][mei]=an Adobe video or audio app|Premiere, After Effects and Audition media cache; rebuilt when a project is opened
ios-updates|safe|dir|Library/iTunes/iPhone Software Updates;Library/iTunes/iPad Software Updates|-|Downloaded iOS and iPadOS installers; downloaded again if a restore needs one
old-logs|safe|cmd|Library/Logs|-|Log files in ~/Library/Logs older than 7 days
trash|review|dir|.Trash|-|Everything in the Trash; permanent
xcode-archives|review|dir|Library/Developer/Xcode/Archives|-|Xcode archives; holds dSYMs needed to symbolicate crashes of shipped builds
sim-data|review|cmd|Library/Developer/CoreSimulator/Devices|-|Apps and data inside every simulator (erase all content and settings)
playwright-browsers|review|dir|Library/Caches/ms-playwright|-|Playwright browsers; tests fail until 'npx playwright install' is run again
cypress-cache|review|dir|Library/Caches/Cypress|-|Cypress app binaries; restore with 'npx cypress install'
puppeteer-browsers|review|dir|.cache/puppeteer|-|Puppeteer browsers; restore with 'npx puppeteer browsers install'
maven-repo|review|dir|.m2/repository|-|Maven local repository; downloads again, but artifacts you built with 'mvn install' are lost
pub-cache|review|dir|.pub-cache/hosted;.pub-cache/git|-|Dart and Flutter packages; 'pub get' restores them, global tools need re-activating
sim-runtimes|manual|info|-|-|Installed simulator runtimes; several GB each
ai-models|manual|info|.ollama/models;.cache/huggingface/hub;.lmstudio/models;.cache/lm-studio/models|-|Local AI models (Ollama, Hugging Face, LM Studio)
runtime-versions|manual|info|.nvm/versions;.pyenv/versions;.rbenv/versions;.rustup/toolchains;.sdkman/candidates|-|Installed language versions (nvm, pyenv, rbenv, rustup, SDKMAN)
homebrew-old-versions|manual|info|-|-|Old versions of Homebrew packages
docker|manual|info|-|-|Docker images, containers and volumes
container-vms|manual|info|.colima;.orbstack;.lima;.local/share/containers|-|Colima, OrbStack, Lima and Podman virtual machines
music-libraries|manual|info|/Library/Application Support/GarageBand;/Library/Application Support/Logic;/Library/Audio/Apple Loops|-|GarageBand and Logic sound libraries
android-avd|manual|info|.android/avd|-|Android emulator devices
android-system-images|manual|info|Library/Android/sdk/system-images|-|Android emulator system images
ios-backups|manual|info|Library/Application Support/MobileSync/Backup|-|Local iPhone and iPad backups
tm-snapshots|manual|info|-|-|Time Machine local snapshots
TARGETS
}

# mc_target_line <id> -> the table line for that id (empty if unknown)
mc_target_line() {
  mc_targets | awk -F'|' -v id="$1" '$1 == id { print; exit }'
}

# Folders in ~/Library/Caches that already have a named target above.
mc_cache_is_covered() {
  case "$1" in
    Yarn | pip | Homebrew | CocoaPods | go-build | Google | Firefox) return 0 ;;
    org.swift.swiftpm | org.carthage.CarthageKit | pnpm | deno | node-gyp) return 0 ;;
    electron | electron-builder | typescript | pypoetry | ms-playwright | Cypress) return 0 ;;
    "Microsoft Edge" | BraveSoftware | Arc) return 0 ;;
  esac
  return 1
}

# mc_valid_cache_name <name> -> 0 when cache:<name> may be cleaned.
# One folder name directly inside ~/Library/Caches, never Apple's own caches,
# and never a "cache" folder known to hold things that are not cache
# (pypoetry keeps virtualenvs there; use the poetry-cache target instead).
mc_valid_cache_name() {
  case "$1" in
    "" | . | .. | */* | .* | com.apple.* | *[[:cntrl:]]*) return 1 ;;
    pypoetry) return 1 ;;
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

mc_note_homebrew_old_versions() {
  local line
  command -v brew >/dev/null 2>&1 || return 0
  line="$(brew cleanup -n 2>/dev/null | grep -i 'would free' | tail -n 1 | sed 's/^==> //')"
  [ -n "$line" ] && printf "%s Run 'brew cleanup'." "$line"
  return 0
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
