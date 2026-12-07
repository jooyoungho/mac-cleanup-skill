#!/bin/bash
# mac-cleanup suggest: read-only list of files you may no longer need. Deletes nothing.
#
# usage: suggest.sh [--min-size MB] [--days N] [--app-days N] [--root DIR]
#   --min-size MB   smallest "large file" to report (default 500)
#   --days N        "old" means untouched for N days (default 90)
#   --app-days N    apps not opened for N days (default 180)
#   --root DIR      where to look for large files and stale projects (default ~)
#
# Everything here is a suggestion based on dates and sizes. Review each item
# before removing it, and remove with trash.sh so it can be put back.

set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"

MIN_MB=500
DAYS=90
APP_DAYS=180
ROOT=""

need_number() { # <option> <value>
  case "${2:-}" in
    "" | *[!0-9]*) mc_die "$1 needs a whole number" ;;
  esac
}

while [ $# -gt 0 ]; do
  case "$1" in
    --min-size)
      need_number "$1" "${2:-}"
      MIN_MB="$2"
      shift
      ;;
    --days)
      need_number "$1" "${2:-}"
      DAYS="$2"
      shift
      ;;
    --app-days)
      need_number "$1" "${2:-}"
      APP_DAYS="$2"
      shift
      ;;
    --root)
      [ -n "${2:-}" ] || mc_die "--root needs a directory"
      ROOT="$2"
      shift
      ;;
    -h | --help)
      sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) mc_die "unknown option: $1 (try --help)" ;;
  esac
  shift
done

mc_preflight

if [ -z "$ROOT" ]; then
  ROOT="$HOME_REAL"
else
  ROOT="$(cd "$ROOT" 2>/dev/null && pwd -P)" || mc_die "--root is not a directory"
fi

NOW="$(date +%s)"
TAB="$(printf '\t')"

section() {
  printf '\n== %s ==\n' "$1"
}

print_rows() { # stdin: kb<TAB>path[<TAB>note], already sorted
  local kb path note any=0
  while IFS="$TAB" read -r kb path note; do
    any=1
    printf '%8s  %s%s\n' "$(mc_human "$kb")" "$(mc_tilde "$path")" "${note:+  ($note)}"
  done
  [ "$any" -eq 1 ] || echo "  (none)"
}

# md_epoch <file> <Spotlight attribute> -> epoch seconds, or nothing if unknown
md_epoch() {
  local v
  v="$(mdls -raw -name "$2" "$1" 2>/dev/null)"
  case "$v" in
    "" | "(null)") return 0 ;;
  esac
  date -j -f '%Y-%m-%d %H:%M:%S %z' "$v" +%s 2>/dev/null
}

age_days() { # <epoch>
  echo $(((NOW - $1) / 86400))
}

# ---- 1. large files --------------------------------------------------------
section "Large files (${MIN_MB}M or more, outside ~/Library)"
find "$ROOT" -xdev \
  \( -path "$HOME_REAL/Library" -o -path "$HOME_REAL/.Trash" \
  -o -name '*.photoslibrary' -o -name '*.musiclibrary' -o -name '*.tvlibrary' -o -name '*.app' \) -prune \
  -o -type f -size +"$((MIN_MB - 1))"M -print0 2>/dev/null |
  xargs -0 du -k 2>/dev/null |
  awk -F'\t' -v min="$((MIN_MB * 1024))" '$1 >= min' |
  sort -t "$TAB" -k1,1nr | head -n 25 | print_rows

# ---- 2. installers ---------------------------------------------------------
section "Installers and disk images in Downloads and Desktop"
for d in "$HOME_REAL/Downloads" "$HOME_REAL/Desktop"; do
  [ -d "$d" ] || continue
  find "$d" -maxdepth 2 -type f \
    \( -iname '*.dmg' -o -iname '*.pkg' -o -iname '*.iso' -o -iname '*.xip' -o -iname '*.ipsw' \) \
    -print0 2>/dev/null
done | xargs -0 du -k 2>/dev/null | sort -t "$TAB" -k1,1nr | head -n 25 | print_rows

# ---- 3. old downloads ------------------------------------------------------
section "Downloads not opened or changed for ${DAYS}+ days (10M or more)"
if [ -d "$HOME_REAL/Downloads" ]; then
  find "$HOME_REAL/Downloads" -mindepth 1 -maxdepth 1 ! -name '.*' -mtime +"$DAYS" -print0 2>/dev/null |
    while IFS= read -r -d '' item; do
      used="$(md_epoch "$item" kMDItemLastUsedDate)"
      added="$(md_epoch "$item" kMDItemDateAdded)"
      if [ -n "$used" ] && [ "$(age_days "$used")" -lt "$DAYS" ]; then continue; fi
      if [ -n "$added" ] && [ "$(age_days "$added")" -lt "$DAYS" ]; then continue; fi
      kb="$(mc_du_kb "$item")"
      [ "$kb" -ge 10240 ] || continue
      printf '%s\t%s\n' "$kb" "$item"
    done | sort -t "$TAB" -k1,1nr | head -n 25 | print_rows
else
  echo "  (none)"
fi

# ---- 4. stale project build folders ----------------------------------------
# A build folder is only listed when (a) the file that proves what it is sits
# next to it, and (b) nothing in the project changed for DAYS days.

is_artifact() { # <dir> -> 0 when it is a rebuildable folder of a known kind
  local d="$1" proj name
  proj="$(dirname "$d")"
  name="$(basename "$d")"
  case "$name" in
    node_modules | .next | .nuxt | .turbo) [ -f "$proj/package.json" ] ;;
    target) [ -f "$proj/Cargo.toml" ] || [ -f "$proj/pom.xml" ] ;;
    Pods) [ -f "$proj/Podfile" ] ;;
    .venv | venv) [ -f "$d/pyvenv.cfg" ] ;;
    .gradle | build)
      [ -f "$proj/build.gradle" ] || [ -f "$proj/build.gradle.kts" ] ||
        [ -f "$proj/settings.gradle" ] || [ -f "$proj/settings.gradle.kts" ]
      ;;
    *) return 1 ;;
  esac
}

project_is_stale() { # <project dir>
  local proj="$1" recent p m
  recent="$(find "$proj" \
    \( -name node_modules -o -name .next -o -name .nuxt -o -name .turbo -o -name target -o -name Pods \
    -o -name .venv -o -name venv -o -name .gradle -o -name build -o -name .git -o -name .DS_Store \) -prune \
    -o -type f -mtime -"$DAYS" -print -quit 2>/dev/null)"
  [ -z "$recent" ] || return 1
  # Recent git activity anywhere up the tree also counts as "in use".
  p="$proj"
  while [ "$p" != "/" ] && [ "$p" != "$HOME_REAL" ]; do
    if [ -e "$p/.git" ]; then
      for m in "$p/.git/index" "$p/.git/HEAD" "$p/.git/FETCH_HEAD"; do
        [ -f "$m" ] || continue
        if [ "$(age_days "$(stat -f %m "$m")")" -lt "$DAYS" ]; then return 1; fi
      done
      break
    fi
    p="$(dirname "$p")"
  done
  return 0
}

section "Build and dependency folders in projects untouched for ${DAYS}+ days (20M or more)"
find "$ROOT" -xdev \
  \( -path "$HOME_REAL/Library" -o -path "$HOME_REAL/.*" -o -name .git -o -name '*.app' -o -name '*.photoslibrary' \) -prune \
  -o -type d \( -name node_modules -o -name .next -o -name .nuxt -o -name .turbo -o -name target -o -name Pods \
  -o -name .venv -o -name venv -o -name .gradle -o -name build \) -prune -print0 2>/dev/null |
  while IFS= read -r -d '' d; do
    is_artifact "$d" || continue
    project_is_stale "$(dirname "$d")" || continue
    kb="$(mc_du_kb "$d")"
    [ "$kb" -ge 20480 ] || continue
    printf '%s\t%s\t%s\n' "$kb" "$d" "can be rebuilt or reinstalled"
  done | sort -t "$TAB" -k1,1nr | head -n 30 | print_rows

# ---- 5. unused apps --------------------------------------------------------
section "Apps not opened for ${APP_DAYS}+ days"
unknown=0
app_rows=""
for app in /Applications/*.app "$HOME_REAL/Applications"/*.app; do
  [ -d "$app" ] || continue
  [ -L "$app" ] && continue
  used="$(md_epoch "$app" kMDItemLastUsedDate)"
  if [ -z "$used" ]; then
    unknown=$((unknown + 1))
    continue
  fi
  days="$(age_days "$used")"
  [ "$days" -ge "$APP_DAYS" ] || continue
  app_rows="${app_rows}$(mc_du_kb "$app")${TAB}${app}${TAB}last opened ${days} days ago
"
done
printf '%s' "$app_rows" | sort -t "$TAB" -k1,1nr | head -n 25 | print_rows
if [ "$unknown" -gt 0 ]; then
  echo "  (Spotlight has no last-opened date for $unknown other app(s), so they are not judged)"
fi

printf '\nNothing was deleted. These are suggestions; check each one before removing it.\n'
