#!/bin/bash
# mac-cleanup scan: read-only report of reclaimable disk space. Deletes nothing.
#
# usage: scan.sh [--all]
#   --all   also list targets that are empty or not installed

set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"

SHOW_ALL=0
while [ $# -gt 0 ]; do
  case "$1" in
    --all) SHOW_ALL=1 ;;
    -h | --help)
      sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) mc_die "unknown option: $1 (try --help)" ;;
  esac
  shift
done

mc_preflight

# ---- disk summary ----------------------------------------------------------
df -k "$HOME_REAL" | awk 'NR == 2 {
  total = $2; avail = $4
  printf "Disk: %.0fG total, %.1fG free (%.0f%% used)\n\n", total / 1048576, avail / 1048576, (total - avail) * 100 / total
}'

# ---- named targets ---------------------------------------------------------
TAB="$(printf '\t')"
rows=""
safe_kb=0
review_kb=0

while IFS='|' read -r id tier type paths busy desc; do
  [ -n "$id" ] || continue
  fn="$(mc_fn "$id")"
  kb=0
  note=""
  unreadable=0

  if declare -F "mc_size_$fn" >/dev/null; then
    kb="$("mc_size_$fn")"
  elif [ "$paths" != "-" ]; then
    IFS=';' read -r -a plist <<<"$paths"
    for rel in "${plist[@]}"; do
      abs="$(mc_abs "$rel")"
      [ -e "$abs" ] || continue
      if ! ls "$abs" >/dev/null 2>&1; then
        unreadable=1
        continue
      fi
      kb=$((kb + $(mc_du_kb "$abs")))
    done
  fi

  if declare -F "mc_note_$fn" >/dev/null; then
    note="$("mc_note_$fn")"
  fi
  if [ "$unreadable" -eq 1 ]; then
    note="cannot be measured without Full Disk Access${note:+; $note}"
  fi
  if [ "$type" != "info" ] && mc_busy "$busy"; then
    note="${busy#f:} is running; quit it before cleaning${note:+; $note}"
  fi

  if [ "$SHOW_ALL" -eq 0 ] && [ "$kb" -eq 0 ] && [ -z "$note" ]; then
    continue
  fi

  case "$tier" in
    safe)
      order=1
      safe_kb=$((safe_kb + kb))
      ;;
    review)
      order=2
      review_kb=$((review_kb + kb))
      ;;
    *) order=3 ;;
  esac
  rows="${rows}${order}${TAB}${kb}${TAB}${tier}${TAB}${id}${TAB}${desc}${note:+ [$note]}
"
done < <(mc_targets)

printf '%-7s %8s  %-22s %s\n' "TIER" "SIZE" "TARGET" "WHAT"
if [ -n "$rows" ]; then
  printf '%s' "$rows" | sort -t "$TAB" -k1,1n -k2,2nr | while IFS="$TAB" read -r _ kb tier id desc; do
    if [ "$kb" -gt 0 ]; then size="$(mc_human "$kb")"; else size="-"; fi
    printf '%-7s %8s  %-22s %s\n' "$tier" "$size" "$id" "$desc"
  done
else
  echo "(nothing found)"
fi

# ---- other app caches ------------------------------------------------------
cache_rows=""
cache_dir="$HOME_REAL/Library/Caches"
if [ -d "$cache_dir" ]; then
  for d in "$cache_dir"/*/; do
    [ -d "$d" ] || continue
    name="$(basename "$d")"
    mc_valid_cache_name "$name" || continue
    mc_cache_is_covered "$name" && continue
    [ -L "${d%/}" ] && continue
    kb="$(mc_du_kb "$d")"
    [ "$kb" -ge 51200 ] || continue
    cache_rows="${cache_rows}${kb}${TAB}${name}
"
  done
fi

if [ -n "$cache_rows" ]; then
  printf '\nOther app caches over 50M in ~/Library/Caches (tier: review; quit the app first)\n'
  printf '%s' "$cache_rows" | sort -t "$TAB" -k1,1nr | head -n 15 | while IFS="$TAB" read -r kb name; do
    printf '%-7s %8s  %s\n' "review" "$(mc_human "$kb")" "cache:$name"
  done
fi

printf '\nReclaimable: safe %s, review %s (app caches above not included)\n' \
  "$(mc_human "$safe_kb")" "$(mc_human "$review_kb")"
echo "Nothing was deleted. Preview a cleanup with: clean.sh <target>..."
