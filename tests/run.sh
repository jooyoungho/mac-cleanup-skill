#!/bin/bash
# Safety tests for mac-cleanup. Everything runs against a throwaway fake home
# directory, so no real cache, file or Trash is touched.
#
# usage: tests/run.sh

set -u
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
S="$REPO/skills/mac-cleanup/scripts"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/mac-cleanup-test.XXXXXX")" || exit 1
WORK="$(cd "$WORK" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT

export HOME="$WORK/home"
export MAC_CLEANUP_NO_FINDER=1
OUTSIDE="$WORK/outside"

PASS=0
FAIL=0

ok() {
  PASS=$((PASS + 1))
  printf 'ok    %s\n' "$1"
}

bad() {
  FAIL=$((FAIL + 1))
  printf 'FAIL  %s\n' "$1"
}

check() { # <description> <command...>
  local d="$1"
  shift
  if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi
}

check_not() { # <description> <command...>
  local d="$1"
  shift
  if "$@" >/dev/null 2>&1; then bad "$d"; else ok "$d"; fi
}

contains() { # <text> <needle>
  case "$1" in
    *"$2"*) return 0 ;;
  esac
  return 1
}

fill() { # <file> : create a 1 MB file, with parents
  mkdir -p "$(dirname "$1")"
  dd if=/dev/zero of="$1" bs=1024 count=1024 2>/dev/null
}

old() { # <path>... : make things look two years old
  touch -t 202401010000 "$@"
}

# ---- fixture ---------------------------------------------------------------
mkdir -p "$HOME/.Trash" "$HOME/Documents" "$HOME/Downloads" "$OUTSIDE"
fill "$HOME/Library/Developer/Xcode/DerivedData/App-abc/Build/big.o"
fill "$HOME/.npm/_cacache/content/blob"
fill "$HOME/Library/Caches/pip/wheel.whl"
fill "$HOME/Library/Caches/com.example.app/data.bin"
fill "$HOME/Library/Caches/com.apple.Safari/data.bin"
fill "$HOME/Library/Developer/Xcode/Archives/2024/App.xcarchive/dsym"
fill "$HOME/Documents/keep.txt"
fill "$OUTSIDE/precious.txt"
fill "$OUTSIDE/yarn/precious.txt"
ln -s "$OUTSIDE/yarn" "$HOME/Library/Caches/Yarn"
ln -s "$OUTSIDE/precious.txt" "$HOME/Library/Caches/pip/link-to-outside"
fill "$HOME/Library/Logs/old.log"
fill "$HOME/Library/Logs/new.log"
old "$HOME/Library/Logs/old.log"

# ---- scan ------------------------------------------------------------------
out="$("$S/scan.sh" 2>&1)"
check "scan lists xcode-derived-data" contains "$out" "xcode-derived-data"
check "scan lists npm-cache" contains "$out" "npm-cache"
check "scan lists review-tier xcode-archives" contains "$out" "xcode-archives"
check_not "scan never offers Apple caches" contains "$out" "cache:com.apple"
check "scan deleted nothing" test -f "$HOME/Library/Developer/Xcode/DerivedData/App-abc/Build/big.o"

# ---- clean: dry run is the default -----------------------------------------
out="$("$S/clean.sh" xcode-derived-data npm-cache 2>&1)"
check "dry run says so" contains "$out" "Dry run"
check "dry run keeps DerivedData" test -f "$HOME/Library/Developer/Xcode/DerivedData/App-abc/Build/big.o"
check "dry run keeps npm cache" test -f "$HOME/.npm/_cacache/content/blob"

out="$("$S/clean.sh" --all-safe 2>&1)"
check "--all-safe dry run keeps files" test -f "$HOME/Library/Caches/pip/wheel.whl"
check_not "--all-safe leaves review tier alone" contains "$out" "xcode-archives"

# ---- clean: apply ----------------------------------------------------------
"$S/clean.sh" --apply --force xcode-derived-data npm-cache pip-cache >/dev/null 2>&1
check_not "apply empties DerivedData" test -e "$HOME/Library/Developer/Xcode/DerivedData/App-abc"
check "apply keeps the DerivedData folder itself" test -d "$HOME/Library/Developer/Xcode/DerivedData"
check_not "apply empties npm cache" test -e "$HOME/.npm/_cacache/content"
check_not "apply removes a symlink inside a cache" test -L "$HOME/Library/Caches/pip/link-to-outside"
check "apply does not follow that symlink" test -f "$OUTSIDE/precious.txt"
check "apply leaves untargeted files alone" test -f "$HOME/Documents/keep.txt"
check "apply leaves untargeted caches alone" test -f "$HOME/Library/Caches/com.example.app/data.bin"

# ---- clean: guards ---------------------------------------------------------
"$S/clean.sh" --apply yarn-cache >/dev/null 2>&1
check "symlinked cache folder is not followed" test -f "$OUTSIDE/yarn/precious.txt"

check_not "unknown target is rejected" "$S/clean.sh" --apply no-such-target
check_not "path traversal in cache: is rejected" "$S/clean.sh" --apply "cache:../../Documents"
check "traversal did not delete anything" test -f "$HOME/Documents/keep.txt"
check_not "Apple caches are rejected" "$S/clean.sh" --apply "cache:com.apple.Safari"
check "Apple cache is untouched" test -f "$HOME/Library/Caches/com.apple.Safari/data.bin"
check_not "absolute paths are rejected" "$S/clean.sh" --apply "$HOME/Documents"
check "absolute path did not delete anything" test -f "$HOME/Documents/keep.txt"

"$S/clean.sh" --apply ios-backups docker >/dev/null 2>&1
out="$("$S/clean.sh" --apply ios-backups 2>&1)"
check "manual-only targets are never cleaned" contains "$out" "manual-only"

"$S/clean.sh" --apply cache:com.example.app >/dev/null 2>&1
check_not "cache:<name> cleans a chosen app cache" test -e "$HOME/Library/Caches/com.example.app/data.bin"

"$S/clean.sh" --apply old-logs >/dev/null 2>&1
check_not "old-logs removes old logs" test -e "$HOME/Library/Logs/old.log"
check "old-logs keeps recent logs" test -f "$HOME/Library/Logs/new.log"

mkdir -p "$WORK/elsewhere"
fill "$WORK/elsewhere/Xcode/DerivedData/x"
mkdir -p "$WORK/home2/Library/Developer"
ln -s "$WORK/elsewhere/Xcode" "$WORK/home2/Library/Developer/Xcode"
HOME="$WORK/home2" "$S/clean.sh" --apply xcode-derived-data >/dev/null 2>&1
check "symlinked parent folder is not followed" test -f "$WORK/elsewhere/Xcode/DerivedData/x"

check_not "HOME=/ is refused" env HOME=/ "$S/clean.sh" --all-safe
check_not "relative HOME is refused" env HOME=home "$S/clean.sh" --all-safe

# ---- suggest ---------------------------------------------------------------
fill "$HOME/code/stale-app/node_modules/pkg/index.js"
dd if=/dev/zero of="$HOME/code/stale-app/node_modules/pkg/blob" bs=1048576 count=25 2>/dev/null
echo '{}' >"$HOME/code/stale-app/package.json"
old "$HOME/code/stale-app/package.json"

fill "$HOME/code/live-app/node_modules/pkg/index.js"
dd if=/dev/zero of="$HOME/code/live-app/node_modules/pkg/blob" bs=1048576 count=25 2>/dev/null
echo '{}' >"$HOME/code/live-app/package.json"

mkdir -p "$HOME/code/not-a-project/node_modules/pkg"
dd if=/dev/zero of="$HOME/code/not-a-project/node_modules/pkg/blob" bs=1048576 count=25 2>/dev/null

dd if=/dev/zero of="$HOME/Downloads/installer.dmg" bs=1048576 count=3 2>/dev/null
dd if=/dev/zero of="$HOME/Documents/huge.bin" bs=1048576 count=6 2>/dev/null

out="$("$S/suggest.sh" --min-size 5 --days 90 2>&1)"
check "suggest finds a large file" contains "$out" "Documents/huge.bin"
check "suggest finds an installer" contains "$out" "Downloads/installer.dmg"
# The "(can be rebuilt" note only appears in the stale build folder section;
# the large-file section may list files inside these folders too.
check "suggest finds a stale node_modules" contains "$out" "code/stale-app/node_modules  (can be rebuilt"
check_not "suggest skips an active project" contains "$out" "code/live-app/node_modules  (can be rebuilt"
check_not "suggest skips node_modules without package.json" contains "$out" "code/not-a-project/node_modules  (can be rebuilt"
check "suggest deleted nothing" test -d "$HOME/code/stale-app/node_modules"

# ---- trash -----------------------------------------------------------------
"$S/trash.sh" "$HOME/code/stale-app/node_modules" >/dev/null 2>&1
check "trash dry run keeps the item" test -d "$HOME/code/stale-app/node_modules"

"$S/trash.sh" --apply "$HOME/code/stale-app/node_modules" >/dev/null 2>&1
check_not "trash moves the item away" test -e "$HOME/code/stale-app/node_modules"
check "trash keeps it recoverable in the Trash" test -f "$HOME/.Trash/node_modules/pkg/index.js"

"$S/trash.sh" --apply "$HOME/code/live-app/node_modules" >/dev/null 2>&1
check "trash never overwrites an item already in the Trash" test -f "$HOME/.Trash/node_modules/pkg/index.js"
check_not "second item with the same name is still moved" test -e "$HOME/code/live-app/node_modules"

check_not "trash refuses ~/Documents" "$S/trash.sh" --apply "$HOME/Documents"
# shellcheck disable=SC2088  # literal ~ in a test description
check "~/Documents is intact" test -f "$HOME/Documents/keep.txt"
check_not "trash refuses ~/Library contents" "$S/trash.sh" --apply "$HOME/Library/Caches"
check_not "trash refuses hidden home folders" "$S/trash.sh" --apply "$HOME/.npm"
check_not "trash refuses paths outside home" "$S/trash.sh" --apply "$OUTSIDE/precious.txt"
check "outside file is intact" test -f "$OUTSIDE/precious.txt"

ln -s "$OUTSIDE/precious.txt" "$HOME/code/link"
"$S/trash.sh" --apply "$HOME/code/link" >/dev/null 2>&1
check "trashing a symlink leaves its target alone" test -f "$OUTSIDE/precious.txt"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
