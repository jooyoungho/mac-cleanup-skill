#!/bin/bash
# mac-cleanup trash: move files or folders to the Trash (recoverable). Dry-run unless --apply.
#
# usage: trash.sh [--apply] [--no-finder] <path>...
#   --apply       really move the items (default: only show what would be moved)
#   --no-finder   skip Finder and move straight into ~/.Trash (no "Put Back" in Finder)
#
# Nothing is deleted: space is only freed once the user empties the Trash.
# Refuses anything outside the home directory, inside ~/Library or a dot-folder,
# and the standard top-level folders (Documents, Desktop, Downloads, ...).

set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"

APPLY=0
USE_FINDER=1
[ -z "${MAC_CLEANUP_NO_FINDER:-}" ] || USE_FINDER=0
ITEMS=()

while [ $# -gt 0 ]; do
  case "$1" in
    --apply) APPLY=1 ;;
    --no-finder) USE_FINDER=0 ;;
    -h | --help)
      sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    --)
      shift
      while [ $# -gt 0 ]; do
        ITEMS+=("$1")
        shift
      done
      break
      ;;
    -*) mc_die "unknown option: $1 (try --help)" ;;
    *) ITEMS+=("$1") ;;
  esac
  shift
done

mc_preflight

if [ "${#ITEMS[@]}" -eq 0 ]; then
  sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
fi

TRASH="$HOME_REAL/.Trash"
TOTAL_KB=0
FAILED=0

refuse() { # <path> <reason>
  printf '%-12s %8s  %s  (%s)\n' "refused" "-" "$1" "$2"
  FAILED=1
}

# check_item <abs path> -> 0 when the item may be moved to the Trash; else sets WHY
check_item() {
  local abs="$1" rel first
  WHY=""
  case "$abs" in
    "$HOME_REAL"/*) ;;
    *)
      WHY="outside the home directory"
      return 1
      ;;
  esac
  rel="${abs#"$HOME_REAL"/}"
  first="${rel%%/*}"
  case "$first" in
    Library)
      WHY="inside ~/Library; use clean.sh targets for caches"
      return 1
      ;;
    .*)
      WHY="inside a hidden folder of the home directory"
      return 1
      ;;
  esac
  if [ "$rel" = "$first" ]; then
    case "$first" in
      Applications | Desktop | Documents | Downloads | Movies | Music | Pictures | Public | Sites)
        WHY="a standard home folder"
        return 1
        ;;
    esac
  fi
  if [ ! -O "$abs" ] && [ ! -L "$abs" ]; then
    WHY="not owned by the current user"
    return 1
  fi
  if [ -d "$TRASH" ] && [ "$(stat -f %d "$(dirname "$abs")")" != "$(stat -f %d "$TRASH")" ]; then
    WHY="on a different volume than the Trash"
    return 1
  fi
  return 0
}

finder_trash() { # <abs path>
  osascript - "$1" >/dev/null 2>&1 <<'APPLESCRIPT'
on run argv
  with timeout of 20 seconds
    tell application "Finder" to delete (POSIX file (item 1 of argv) as alias)
  end timeout
end run
APPLESCRIPT
}

direct_trash() { # <abs path>
  local abs="$1" dest
  mkdir -p "$TRASH" 2>/dev/null
  dest="$TRASH/$(basename "$abs")"
  if [ -e "$dest" ] || [ -L "$dest" ] || ! ls "$TRASH" >/dev/null 2>&1; then
    dest="$dest $(date +%Y-%m-%d-%H%M%S)-$$"
  fi
  # -n: never overwrite something already in the Trash
  mv -n -- "$abs" "$dest" 2>/dev/null
  [ ! -e "$abs" ] && [ ! -L "$abs" ]
}

for item in "${ITEMS[@]}"; do
  if [ ! -e "$item" ] && [ ! -L "$item" ]; then
    refuse "$item" "not found"
    continue
  fi
  base="$(basename "$item")"
  case "$base" in
    . | .. | /)
      refuse "$item" "not a file or folder name"
      continue
      ;;
  esac
  # Resolve the parent only, so a symlink is trashed itself and never its target.
  parent="$(cd "$(dirname "$item")" 2>/dev/null && pwd -P)" || {
    refuse "$item" "cannot open its folder"
    continue
  }
  abs="$parent/$base"
  if ! check_item "$abs"; then
    refuse "$(mc_tilde "$abs")" "$WHY"
    continue
  fi
  kb="$(mc_du_kb "$abs")"
  if [ "$APPLY" -eq 0 ]; then
    printf '%-12s %8s  %s\n' "would trash" "$(mc_human "$kb")" "$(mc_tilde "$abs")"
    TOTAL_KB=$((TOTAL_KB + kb))
    continue
  fi
  moved=0
  if [ "$USE_FINDER" -eq 1 ] && [ ! -L "$abs" ] && finder_trash "$abs" && [ ! -e "$abs" ]; then
    moved=1
  elif direct_trash "$abs"; then
    moved=1
  fi
  if [ "$moved" -eq 1 ]; then
    printf '%-12s %8s  %s\n' "trashed" "$(mc_human "$kb")" "$(mc_tilde "$abs")"
    TOTAL_KB=$((TOTAL_KB + kb))
  else
    refuse "$(mc_tilde "$abs")" "could not be moved to the Trash"
  fi
done

echo
if [ "$APPLY" -eq 1 ]; then
  echo "Moved about $(mc_human "$TOTAL_KB") to the Trash. Space is freed when the Trash is emptied."
else
  echo "Dry run: nothing was moved. About $(mc_human "$TOTAL_KB") would go to the Trash."
  echo "Run again with --apply to move the items."
fi

exit "$FAILED"
