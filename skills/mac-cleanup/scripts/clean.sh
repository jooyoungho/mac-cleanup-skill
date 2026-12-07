#!/bin/bash
# mac-cleanup clean: delete allowlisted caches. Dry-run unless --apply is given.
#
# usage: clean.sh [--apply] [--force] (--all-safe | <target>...)
#   <target>     an id printed by scan.sh, or cache:<folder in ~/Library/Caches>
#   --all-safe   every target in the "safe" tier
#   --apply      really delete (default: only show what would be deleted)
#   --force      clean even while the owning app is running
#
# Only targets from the allowlist in lib.sh can be cleaned. Arbitrary paths are
# never accepted, symlinks are never followed, and sudo is never used.

set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"

usage() {
  sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'
}

APPLY=0
FORCE=0
ALL_SAFE=0
TARGETS=""

while [ $# -gt 0 ]; do
  case "$1" in
    --apply) APPLY=1 ;;
    --force) FORCE=1 ;;
    --all-safe) ALL_SAFE=1 ;;
    -h | --help)
      usage
      exit 0
      ;;
    -*) mc_die "unknown option: $1 (try --help)" ;;
    *) TARGETS="${TARGETS}$1
" ;;
  esac
  shift
done

mc_preflight

if [ "$ALL_SAFE" -eq 1 ]; then
  TARGETS="${TARGETS}$(mc_targets | awk -F'|' '$2 == "safe" { print $1 }')
"
fi
if [ -z "$TARGETS" ]; then
  usage >&2
  exit 2
fi

TOTAL_KB=0
FAILED=0

# A target that expands to many folders (an app with several cache folders) is
# reported as one summary line: clean_dir adds to these instead of printing.
AGG=0
AGG_KB=0
AGG_N=0
AGG_KEPT=0

if [ "$APPLY" -eq 1 ]; then VERB="cleaned"; else VERB="would clean"; fi

report() { # <verb> <kb> <id> <detail>
  printf '%-12s %8s  %-22s %s\n' "$1" "$(mc_human "$2")" "$3" "$4"
}

skip() { # <id> <reason>
  printf '%-12s %8s  %-22s %s\n' "skipped" "-" "$1" "$2"
}

# clean_dir <id> <abs dir>: empty one directory after re-checking it.
clean_dir() {
  local id="$1" abs="$2" kb after kept=0
  if [ ! -e "$abs" ] && [ ! -L "$abs" ]; then
    return 0
  fi
  if ! mc_guard_dir "$abs"; then
    skip "$id" "$(mc_tilde "$abs") $MC_GUARD_REASON"
    return 0
  fi
  if ! ls "$abs" >/dev/null 2>&1; then
    skip "$id" "$(mc_tilde "$abs") is not readable (needs Full Disk Access)"
    return 0
  fi
  if [ -z "$(ls -A "$abs" 2>/dev/null)" ]; then
    return 0
  fi
  kb="$(mc_du_kb "$abs")"
  if [ "$APPLY" -eq 1 ]; then
    mc_empty_dir "$abs"
    after="$(mc_du_kb "$abs")"
    kb=$((kb - after))
    [ "$kb" -ge 0 ] || kb=0
    if [ -n "$(ls -A "$abs" 2>/dev/null)" ]; then
      kept=1
    fi
  fi
  TOTAL_KB=$((TOTAL_KB + kb))
  if [ "$AGG" -eq 1 ]; then
    AGG_KB=$((AGG_KB + kb))
    AGG_N=$((AGG_N + 1))
    AGG_KEPT=$((AGG_KEPT + kept))
  elif [ "$kept" -eq 1 ]; then
    report "$VERB" "$kb" "$id" "$(mc_tilde "$abs") (some items are in use or protected and were kept)"
  else
    report "$VERB" "$kb" "$id" "$(mc_tilde "$abs")"
  fi
}

# ---- handlers for type "cmd" ----------------------------------------------

mc_clean_sim_unavailable() {
  local note
  if ! mc_have_simctl; then
    skip "sim-unavailable" "Xcode simulator tools are not installed"
    return 0
  fi
  note="$(mc_note_sim_unavailable)"
  if [ -z "$note" ]; then
    return 0
  fi
  if [ "$APPLY" -eq 1 ]; then
    if xcrun simctl delete unavailable; then
      report "$VERB" 0 "sim-unavailable" "$note removed"
    else
      skip "sim-unavailable" "xcrun simctl delete unavailable failed"
    fi
  else
    report "$VERB" 0 "sim-unavailable" "$note (xcrun simctl delete unavailable)"
  fi
}

mc_clean_pnpm_store() {
  local store="$HOME_REAL/Library/pnpm/store" before after kb
  if ! command -v pnpm >/dev/null 2>&1; then
    skip "pnpm-store" "pnpm is not installed"
    return 0
  fi
  before="$(mc_du_kb "$store")"
  if [ "$APPLY" -eq 1 ]; then
    if pnpm store prune >/dev/null 2>&1; then
      after="$(mc_du_kb "$store")"
      kb=$((before - after))
      [ "$kb" -ge 0 ] || kb=0
      report "$VERB" "$kb" "pnpm-store" "pnpm store prune"
      TOTAL_KB=$((TOTAL_KB + kb))
    else
      skip "pnpm-store" "pnpm store prune failed"
    fi
  else
    printf '%-12s %8s  %-22s %s\n' "$VERB" "?" "pnpm-store" \
      "pnpm store prune (store is $(mc_human "$before"); only unreferenced packages go)"
  fi
}

mc_clean_go_mod_cache() {
  local dir before after kb
  if ! command -v go >/dev/null 2>&1; then
    skip "go-mod-cache" "go is not installed"
    return 0
  fi
  dir="$(go env GOMODCACHE 2>/dev/null)"
  dir="${dir:-$HOME_REAL/go/pkg/mod}"
  before="$(mc_du_kb "$dir")"
  [ "$before" -gt 0 ] || return 0
  if [ "$APPLY" -eq 1 ]; then
    # Module files are read-only on disk, so go has to remove them itself.
    if go clean -modcache >/dev/null 2>&1; then
      after="$(mc_du_kb "$dir")"
      kb=$((before - after))
      [ "$kb" -ge 0 ] || kb=0
      report "$VERB" "$kb" "go-mod-cache" "go clean -modcache"
      TOTAL_KB=$((TOTAL_KB + kb))
    else
      skip "go-mod-cache" "go clean -modcache failed"
    fi
  else
    report "$VERB" "$before" "go-mod-cache" "go clean -modcache"
    TOTAL_KB=$((TOTAL_KB + before))
  fi
}

mc_clean_old_logs() {
  local d="$HOME_REAL/Library/Logs" kb
  [ -e "$d" ] || return 0
  if ! mc_guard_dir "$d"; then
    skip "old-logs" "$(mc_tilde "$d") $MC_GUARD_REASON"
    return 0
  fi
  kb="$(mc_size_old_logs)"
  [ "$kb" -gt 0 ] || return 0
  if [ "$APPLY" -eq 1 ]; then
    find "$d" -type f -mtime +7 -delete 2>/dev/null
  fi
  report "$VERB" "$kb" "old-logs" "$(mc_tilde "$d") (files older than 7 days)"
  TOTAL_KB=$((TOTAL_KB + kb))
}

mc_clean_sim_data() {
  local d="$HOME_REAL/Library/Developer/CoreSimulator/Devices" before after kb
  if ! mc_have_simctl; then
    skip "sim-data" "Xcode simulator tools are not installed"
    return 0
  fi
  before="$(mc_du_kb "$d")"
  if [ "$APPLY" -eq 1 ]; then
    xcrun simctl shutdown all >/dev/null 2>&1
    if xcrun simctl erase all; then
      after="$(mc_du_kb "$d")"
      kb=$((before - after))
      [ "$kb" -ge 0 ] || kb=0
      report "$VERB" "$kb" "sim-data" "xcrun simctl erase all"
      TOTAL_KB=$((TOTAL_KB + kb))
    else
      skip "sim-data" "xcrun simctl erase all failed"
    fi
  else
    printf '%-12s %8s  %-22s %s\n' "$VERB" "?" "sim-data" \
      "xcrun simctl erase all (devices use $(mc_human "$before"); simulators stay, their apps and data go)"
  fi
}

# ---- dispatch --------------------------------------------------------------

clean_app_cache() { # <folder name in ~/Library/Caches>
  local name="$1" abs
  if ! mc_valid_cache_name "$name"; then
    skip "cache:$name" "not an allowed cache name (one folder name; Apple's com.apple.* caches are off limits)"
    FAILED=1
    return 0
  fi
  abs="$HOME_REAL/Library/Caches/$name"
  if [ ! -d "$abs" ]; then
    skip "cache:$name" "no such folder in ~/Library/Caches"
    FAILED=1
    return 0
  fi
  if [ "$FORCE" -eq 0 ] && mc_app_running "$name"; then
    skip "cache:$name" "the app is running; quit it first (or pass --force)"
    return 0
  fi
  clean_dir "cache:$name" "$abs"
}

clean_one() { # <target id>
  local id="$1" line tid tier type paths busy desc abs fn expanded detail
  case "$id" in
    cache:*)
      clean_app_cache "${id#cache:}"
      return 0
      ;;
  esac
  line="$(mc_target_line "$id")"
  if [ -z "$line" ]; then
    skip "$id" "unknown target (run scan.sh to list targets)"
    FAILED=1
    return 0
  fi
  IFS='|' read -r tid tier type paths busy desc <<EOF
$line
EOF
  : "$tid" "$tier" "$desc"
  if [ "$type" = "info" ]; then
    skip "$id" "manual-only target; see references/targets.md"
    return 0
  fi
  if [ "$FORCE" -eq 0 ] && mc_busy "$busy"; then
    skip "$id" "$(mc_busy_name "$busy") is running; quit it first (or pass --force)"
    return 0
  fi
  if [ "$type" = "cmd" ]; then
    fn="$(mc_fn "$id")"
    "mc_clean_$fn"
    return 0
  fi
  expanded="$(mc_expand_paths "$paths")"
  AGG=0
  AGG_KB=0
  AGG_N=0
  AGG_KEPT=0
  if [ "$(printf '%s\n' "$expanded" | wc -l)" -gt 3 ]; then
    AGG=1
  fi
  while IFS= read -r abs; do
    [ -n "$abs" ] || continue
    clean_dir "$id" "$abs"
  done <<EOF
$expanded
EOF
  if [ "$AGG" -eq 1 ] && [ "$AGG_N" -gt 0 ]; then
    detail="$AGG_N cache folders"
    if [ "$AGG_KEPT" -gt 0 ]; then
      detail="$detail (some items are in use or protected and were kept)"
    fi
    report "$VERB" "$AGG_KB" "$id" "$detail"
  fi
  AGG=0
}

free_kb() {
  df -k "$HOME_REAL" | awk 'NR == 2 { print $4 }'
}

BEFORE_FREE="$(free_kb)"

# De-duplicate while keeping order, then clean.
SEEN="
"
while IFS= read -r t; do
  [ -n "$t" ] || continue
  case "$SEEN" in
    *"
$t
"*) continue ;;
  esac
  SEEN="${SEEN}${t}
"
  clean_one "$t"
done <<EOF
$TARGETS
EOF

echo
if [ "$APPLY" -eq 1 ]; then
  AFTER_FREE="$(free_kb)"
  echo "Done. Removed about $(mc_human "$TOTAL_KB"). Free space: $(mc_human "$BEFORE_FREE") -> $(mc_human "$AFTER_FREE")"
  echo "(macOS can take a moment to report freed space, and local snapshots may hold it briefly.)"
else
  echo "Dry run: nothing was deleted. Estimated space to reclaim: $(mc_human "$TOTAL_KB")"
  echo "Run again with --apply to delete."
fi

exit "$FAILED"
