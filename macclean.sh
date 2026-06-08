#!/usr/bin/env bash
#
# macclean — a safe, dev-focused macOS cleanup CLI
# -------------------------------------------------
# Reclaims space from REGENERABLE caches & build artifacts only.
# It never touches your source code, documents, AVDs, or keychains.
#
# SAFETY MODEL
#   * Dry-run by default: with no flags it only REPORTS sizes, deletes nothing.
#   * Destructive actions require --apply, and ask per-category unless --yes.
#   * safe_rm refuses to delete empty / "/" / "$HOME" paths.
#   * Xcode Archives (your shipped builds + dSYMs) are REPORTED but never
#     auto-deleted — they are not regenerable.
#
# USAGE
#   ./macclean.sh                      # report only (safe)
#   ./macclean.sh --apply              # delete, prompts before each category
#   ./macclean.sh --apply --yes        # delete, no prompts
#   ./macclean.sh --apply --only xcode-derived,pnpm,gradle
#   ./macclean.sh --apply --aggressive # also clears ~/Library/Caches & Trash
#   ./macclean.sh --list               # list category names and exit
#   ./macclean.sh --json               # output JSON scan results (used by --serve)
#   ./macclean.sh --serve              # launch web UI dashboard
#
# Run --apply first WITHOUT --yes so you can see and approve each step.

set -uo pipefail

# ---------- options ----------
APPLY=false
ASSUME_YES=false
AGGRESSIVE=false
JSON=false
SERVE=false
ONLY=""

# ---------- colors ----------
if [ -t 1 ] && ! $JSON; then
  BOLD=$'\033[1m'; DIM=$'\033[2m'; RED=$'\033[31m'; GRN=$'\033[32m'
  YEL=$'\033[33m'; CYN=$'\033[36m'; RST=$'\033[0m'
else
  BOLD=""; DIM=""; RED=""; GRN=""; YEL=""; CYN=""; RST=""
fi

ALL_CATEGORIES=(
  xcode-derived xcode-devicesupport xcode-archives simulators
  cocoapods gradle metro pnpm npm yarn brew
  user-caches trash
)

usage() { sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
  case "$1" in
    --apply)       APPLY=true ;;
    --yes|-y)      ASSUME_YES=true ;;
    --aggressive)  AGGRESSIVE=true ;;
    --json)        JSON=true ;;
    --serve)       SERVE=true ;;
    --only)        ONLY="$2"; shift ;;
    --only=*)      ONLY="${1#*=}" ;;
    --list)        printf '%s\n' "${ALL_CATEGORIES[@]}"; exit 0 ;;
    -h|--help)     usage; exit 0 ;;
    *) echo "${RED}Unknown option: $1${RST}"; usage; exit 1 ;;
  esac
  shift
done

# ---------- serve mode ----------
if $SERVE; then
  SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
  SERVER="$SCRIPT_DIR/macclean_server.py"
  if [ ! -f "$SERVER" ]; then
    echo "${RED}macclean_server.py not found in $SCRIPT_DIR${RST}" >&2
    exit 1
  fi
  exec python3 "$SERVER" "$SCRIPT_DIR/macclean.sh"
fi

# ---------- helpers ----------
selected() {
  [ -z "$ONLY" ] && return 0
  case ",$ONLY," in *",$1,"*) return 0 ;; *) return 1 ;; esac
}

dir_size() {
  [ -e "$1" ] || { echo "-"; return; }
  du -sh "$1" 2>/dev/null | cut -f1
}

dir_kb() {
  [ -e "$1" ] || { echo "0"; return; }
  du -sk "$1" 2>/dev/null | cut -f1
}

human_from_kb() {
  local kb="${1:-0}"
  if [ "$kb" -ge 1048576 ]; then
    awk "BEGIN {printf \"%.1f GB\", $kb/1048576}"
  elif [ "$kb" -ge 1024 ]; then
    awk "BEGIN {printf \"%.1f MB\", $kb/1024}"
  else
    echo "${kb} KB"
  fi
}

# Total reclaimable tracking (used in dry-run summary)
TOTAL_KB=0

report_path() {
  local label="$1" p="$2"
  if [ -e "$p" ]; then
    local kb; kb=$(dir_kb "$p")
    TOTAL_KB=$((TOTAL_KB + kb))
    printf "  %-24s ${BOLD}%8s${RST}  ${DIM}%s${RST}\n" "$label" "$(human_from_kb "$kb")" "$p"
  else
    printf "  %-24s %8s  ${DIM}%s${RST}\n" "$label" "-" "$p ${DIM}(not found)${RST}"
  fi
}

safe_rm() {
  local t="${1:-}"
  case "$t" in
    ""|"/"|"$HOME"|"$HOME/") echo "  ${RED}refusing to delete:${RST} '$t'"; return 1 ;;
  esac
  [ -e "$t" ] || return 0
  rm -rf -- "$t"
}

confirm() {
  $APPLY || return 1
  $ASSUME_YES && return 0
  printf "  ${YEL}Proceed with delete? [y/N]${RST} "
  local ans=""; read -r ans </dev/tty 2>/dev/null || read -r ans
  [[ "$ans" =~ ^[Yy]$ ]]
}

header() { printf "\n${CYN}${BOLD}▸ %s${RST}\n" "$1"; }
ok()     { printf "  ${GRN}✓ %s${RST}\n" "$1"; }
note()   { printf "  ${DIM}%s${RST}\n" "$1"; }
have()   { command -v "$1" >/dev/null 2>&1; }

# ---------- JSON scan mode ----------
# Used by macclean_server.py. Outputs a JSON array of all categories with sizes.
_JSON_FIRST=true

emit_json() {
  local id="$1" label="$2" kb="$3" human="$4" deletable="$5" desc="$6"
  [ "$_JSON_FIRST" = "true" ] || printf ','
  _JSON_FIRST=false
  printf '\n  {"id":"%s","label":"%s","size_kb":%d,"size_human":"%s","deletable":%s,"description":"%s"}' \
    "$id" "$label" "$kb" "$human" "$deletable" "$desc"
}

scan_to_json() {
  local t="${TMPDIR:-/tmp}"
  local kb h p
  printf '['

  p="$HOME/Library/Developer/Xcode/DerivedData"
  if [ -e "$p" ]; then
    kb=$(dir_kb "$p"); h=$(human_from_kb "$kb")
    emit_json "xcode-derived" "Xcode DerivedData" "$kb" "$h" \
      "true" "Build intermediates — safe to delete"
  fi

  local ds_kb=0
  for d in iOS watchOS tvOS xrOS; do
    local dp="$HOME/Library/Developer/Xcode/$d DeviceSupport"
    [ -e "$dp" ] && ds_kb=$((ds_kb + $(dir_kb "$dp")))
  done
  if [ "$ds_kb" -gt 0 ]; then
    h=$(human_from_kb "$ds_kb")
    emit_json "xcode-devicesupport" "Xcode DeviceSupport" "$ds_kb" "$h" \
      "true" "OS symbols — re-downloaded on device connect"
  fi

  p="$HOME/Library/Developer/Xcode/Archives"
  if [ -e "$p" ]; then
    kb=$(dir_kb "$p"); h=$(human_from_kb "$kb")
    emit_json "xcode-archives" "Xcode Archives" "$kb" "$h" \
      "false" "Release builds + dSYMs — manage in Xcode Organizer"
  fi

  p="$HOME/Library/Developer/CoreSimulator/Caches"
  if [ -e "$p" ]; then
    kb=$(dir_kb "$p"); h=$(human_from_kb "$kb")
    emit_json "simulators" "iOS Simulators" "$kb" "$h" \
      "true" "Sim caches + unavailable devices"
  fi

  p="$HOME/Library/Caches/CocoaPods"
  if [ -e "$p" ]; then
    kb=$(dir_kb "$p"); h=$(human_from_kb "$kb")
    emit_json "cocoapods" "CocoaPods" "$kb" "$h" \
      "true" "Pod sources cache — re-fetched on pod install"
  fi

  p="$HOME/.gradle/caches"
  if [ -e "$p" ]; then
    kb=$(dir_kb "$p"); h=$(human_from_kb "$kb")
    emit_json "gradle" "Gradle" "$kb" "$h" \
      "true" "Android dep cache — re-downloaded on next build"
  fi

  # Metro / Watchman — use nullglob to avoid literal glob strings
  local metro_total=0
  shopt -s nullglob
  for g in "$t"metro-* "$t"haste-map-* "$t"react-*; do
    metro_total=$((metro_total + $(dir_kb "$g")))
  done
  shopt -u nullglob
  [ -e "$HOME/.metro" ] && metro_total=$((metro_total + $(dir_kb "$HOME/.metro")))
  if [ "$metro_total" -gt 0 ]; then
    h=$(human_from_kb "$metro_total")
    emit_json "metro" "Metro / Watchman" "$metro_total" "$h" \
      "true" "RN bundler caches — regenerated on next bundle"
  fi

  if have pnpm; then
    local pnpm_path; pnpm_path="$(pnpm store path 2>/dev/null)"
    if [ -n "$pnpm_path" ] && [ -e "$pnpm_path" ]; then
      kb=$(dir_kb "$pnpm_path"); h=$(human_from_kb "$kb")
      emit_json "pnpm" "pnpm store" "$kb" "$h" \
        "true" "Content store — prune removes unreferenced packages"
    fi
  fi

  p="$HOME/.npm/_cacache"
  if [ -e "$p" ]; then
    kb=$(dir_kb "$p"); h=$(human_from_kb "$kb")
    emit_json "npm" "npm cache" "$kb" "$h" \
      "true" "npm package cache — safe to clear"
  fi

  p="$HOME/Library/Caches/Yarn"
  if [ -e "$p" ]; then
    kb=$(dir_kb "$p"); h=$(human_from_kb "$kb")
    emit_json "yarn" "Yarn cache" "$kb" "$h" \
      "true" "Yarn package cache"
  fi

  printf '\n]\n'
}

# Run JSON mode and exit
if $JSON; then
  scan_to_json
  exit 0
fi

# ===================================================================
# Categories
# ===================================================================

cat_xcode-derived() {
  header "Xcode DerivedData (build intermediates — fully regenerable)"
  local p="$HOME/Library/Developer/Xcode/DerivedData"
  report_path "DerivedData" "$p"
  if confirm; then safe_rm "$p" && ok "cleared DerivedData"; fi
}

cat_xcode-devicesupport() {
  header "Xcode DeviceSupport (symbols for old OS versions — re-downloaded on connect)"
  local found=false
  for d in iOS watchOS tvOS xrOS; do
    local p="$HOME/Library/Developer/Xcode/$d DeviceSupport"
    [ -e "$p" ] && { report_path "$d DeviceSupport" "$p"; found=true; }
  done
  $found || note "none found"
  if $found && confirm; then
    for d in iOS watchOS tvOS xrOS; do safe_rm "$HOME/Library/Developer/Xcode/$d DeviceSupport"; done
    ok "cleared DeviceSupport"
  fi
}

cat_xcode-archives() {
  header "Xcode Archives ${YEL}(release builds + dSYMs — NOT regenerable)${RST}"
  local p="$HOME/Library/Developer/Xcode/Archives"
  report_path "Archives" "$p"
  note "Reported for awareness only. This tool will NOT delete archives —"
  note "remove old ones manually in Xcode > Window > Organizer if you're sure."
}

cat_simulators() {
  header "iOS Simulators (unavailable/obsolete devices + sim caches)"
  local p="$HOME/Library/Developer/CoreSimulator/Caches"
  report_path "CoreSimulator Caches" "$p"
  if have xcrun; then
    note "Will also run: xcrun simctl delete unavailable"
  fi
  if confirm; then
    safe_rm "$p" && ok "cleared CoreSimulator caches"
    if have xcrun; then xcrun simctl delete unavailable >/dev/null 2>&1 && ok "deleted unavailable simulators"; fi
  fi
}

cat_cocoapods() {
  header "CocoaPods cache (downloaded pod sources — re-fetched on pod install)"
  local p="$HOME/Library/Caches/CocoaPods"
  report_path "CocoaPods Cache" "$p"
  if confirm; then
    if have pod; then pod cache clean --all >/dev/null 2>&1 && ok "ran pod cache clean --all"
    else safe_rm "$p" && ok "cleared CocoaPods cache"; fi
  fi
}

cat_gradle() {
  header "Gradle cache (Android dependency cache — re-downloaded on next build)"
  local p="$HOME/.gradle/caches"
  report_path "Gradle caches" "$p"
  if confirm; then safe_rm "$p" && ok "cleared Gradle caches"; fi
}

cat_metro() {
  header "Metro / Watchman / Haste (React Native bundler caches)"
  local t="${TMPDIR:-/tmp}"
  # nullglob prevents iterating on literal glob strings when nothing matches
  shopt -s nullglob
  for g in "$t"metro-* "$t"haste-map-* "$t"react-*; do
    report_path "$(basename "$g")" "$g"
  done
  shopt -u nullglob
  [ -e "$HOME/.metro" ] && report_path ".metro" "$HOME/.metro"
  have watchman && note "Will also run: watchman watch-del-all"
  if confirm; then
    shopt -s nullglob
    for g in "$t"metro-* "$t"haste-map-* "$t"react-*; do safe_rm "$g"; done
    shopt -u nullglob
    safe_rm "$HOME/.metro"
    have watchman && watchman watch-del-all >/dev/null 2>&1
    ok "cleared Metro/Watchman caches"
  fi
}

cat_pnpm() {
  header "pnpm store (content-addressable package store)"
  if have pnpm; then
    local p; p="$(pnpm store path 2>/dev/null)"
    [ -n "$p" ] && report_path "pnpm store" "$p"
    note "Will run: pnpm store prune  (removes only packages no project references)"
    if confirm; then pnpm store prune >/dev/null 2>&1 && ok "ran pnpm store prune"; fi
  else
    note "pnpm not installed — skipping"
  fi
}

cat_npm() {
  header "npm cache"
  report_path "npm cache" "$HOME/.npm/_cacache"
  if confirm; then
    if have npm; then npm cache clean --force >/dev/null 2>&1 && ok "ran npm cache clean --force"
    else safe_rm "$HOME/.npm/_cacache" && ok "cleared npm cache"; fi
  fi
}

cat_yarn() {
  header "Yarn cache"
  local p="$HOME/Library/Caches/Yarn"
  report_path "Yarn cache" "$p"
  if confirm; then
    if have yarn; then yarn cache clean >/dev/null 2>&1 && ok "ran yarn cache clean"
    else safe_rm "$p" && ok "cleared Yarn cache"; fi
  fi
}

cat_brew() {
  header "Homebrew (old versions + download cache)"
  if have brew; then
    note "Will run: brew cleanup --prune=all"
    if confirm; then brew cleanup --prune=all >/dev/null 2>&1 && ok "ran brew cleanup"; fi
  else
    note "Homebrew not installed — skipping"
  fi
}

cat_user-caches() {
  $AGGRESSIVE || return 0
  header "${YEL}~/Library/Caches (general app caches — aggressive)${RST}"
  local p="$HOME/Library/Caches"
  report_path "User caches" "$p"
  note "Apps regenerate these, but quit your apps first to avoid odd states."
  if confirm; then
    find "$p" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + 2>/dev/null
    ok "cleared user caches"
  fi
}

cat_trash() {
  $AGGRESSIVE || return 0
  header "${YEL}Trash (~/.Trash — permanent)${RST}"
  local p="$HOME/.Trash"
  report_path "Trash" "$p"
  if confirm; then
    find "$p" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + 2>/dev/null
    ok "emptied Trash"
  fi
}

# ===================================================================
# Main
# ===================================================================
printf "${BOLD}macclean${RST} — dev macOS cleanup\n"
if $APPLY; then
  printf "Mode: ${RED}${BOLD}APPLY${RST}  (deletions enabled%s)\n" \
    "$($ASSUME_YES && echo ", no prompts")"
else
  printf "Mode: ${GRN}${BOLD}DRY-RUN${RST}  (report only — nothing will be deleted)\n"
  printf "${DIM}Re-run with --apply to actually free space.${RST}\n"
fi
$AGGRESSIVE && printf "${YEL}Aggressive mode on: also targets ~/Library/Caches and Trash.${RST}\n"

for c in "${ALL_CATEGORIES[@]}"; do
  selected "$c" || continue
  "cat_${c}"
done

# Summary: total reclaimable (dry-run only)
if ! $APPLY && [ "$TOTAL_KB" -gt 0 ]; then
  printf "\n${GRN}${BOLD}Total reclaimable: $(human_from_kb "$TOTAL_KB")${RST}\n"
fi

printf "\n${GRN}Done.${RST}\n"
$APPLY || printf "${DIM}Tip: ./macclean.sh --apply  (then approve each category)${RST}\n"
$APPLY || printf "${DIM}Tip: ./macclean.sh --serve  (open web UI)${RST}\n"
