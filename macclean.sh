#!/usr/bin/env bash
#
# MAccleaN — a safe, dev-focused macOS cleanup CLI
# -------------------------------------------------
# Reclaims space from REGENERABLE caches & build artifacts.
# Deep-clean categories (node_modules, simulators, Android SDK/AVDs, Docker, Lima VMs)
# require --aggressive or an explicit --only, and warn before deleting.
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
  cocoapods gradle metro pnpm npm yarn brew expo
  large-files old-downloads
  user-caches trash node-modules simulator-devices android-avd
  android-sdk sim-runtimes lima-vms docker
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
  local id="$1" label="$2" kb="$3" human="$4" deletable="$5" desc="$6" warning="${7:-}"
  [ "$_JSON_FIRST" = "true" ] || printf ','
  _JSON_FIRST=false
  if [ -n "$warning" ]; then
    printf '\n  {"id":"%s","label":"%s","size_kb":%d,"size_human":"%s","deletable":%s,"description":"%s","warning":"%s"}' \
      "$id" "$label" "$kb" "$human" "$deletable" "$desc" "$warning"
  else
    printf '\n  {"id":"%s","label":"%s","size_kb":%d,"size_human":"%s","deletable":%s,"description":"%s"}' \
      "$id" "$label" "$kb" "$human" "$deletable" "$desc"
  fi
}

emit_json_filelist() {
  local id="$1" label="$2" kb="$3" human="$4" desc="$5" files_json="$6" warning="${7:-}"
  [ "$_JSON_FIRST" = "true" ] || printf ','
  _JSON_FIRST=false
  if [ -n "$warning" ]; then
    printf '\n  {"id":"%s","label":"%s","size_kb":%d,"size_human":"%s","deletable":true,"type":"filelist","description":"%s","warning":"%s","files":[%s]}' \
      "$id" "$label" "$kb" "$human" "$desc" "$warning" "$files_json"
  else
    printf '\n  {"id":"%s","label":"%s","size_kb":%d,"size_human":"%s","deletable":true,"type":"filelist","description":"%s","files":[%s]}' \
      "$id" "$label" "$kb" "$human" "$desc" "$files_json"
  fi
}

# ---------- file-list scan helpers (used by both scan_to_json and cat_* functions) ----------
trash_file() {
  local src="$1"
  [ -e "$src" ] || return 0
  local name; name="$(basename "$src")"
  local dst="$HOME/.Trash/$name"
  if [ -e "$dst" ]; then
    local ts; ts=$(date +%s)
    local ext="${name##*.}"
    local base="${name%.*}"
    if [ "$ext" = "$name" ]; then
      dst="$HOME/.Trash/${name}_${ts}"
    else
      dst="$HOME/.Trash/${base}_${ts}.${ext}"
    fi
  fi
  mv -- "$src" "$dst"
}

_large_files_sorted() {
  for d in "$HOME/Downloads" "$HOME/Movies" "$HOME/Desktop" "$HOME/Documents"; do
    [ -d "$d" ] || continue
    find "$d" -maxdepth 6 -type f -size +200M \
      ! -path "*/.git/*" ! -path "*/node_modules/*" \
      -print 2>/dev/null
  done | while IFS= read -r f; do
    local kb; kb=$(du -sk "$f" 2>/dev/null | cut -f1)
    [ -n "$kb" ] && printf '%d\t%s\n' "$kb" "$f"
  done | sort -k1 -rn
}

_avd_sorted() {
  [ -d "$HOME/.android/avd" ] || return 0
  for d in "$HOME/.android/avd"/*.avd; do
    [ -d "$d" ] || continue
    local kb; kb=$(du -sk "$d" 2>/dev/null | cut -f1)
    [ -n "$kb" ] && printf '%d\t%s\n' "$kb" "$d"
  done | sort -k1 -rn
}

# du over every node_modules tree takes minutes, so sizes are cached per dir
# and reused while the dir's mtime is unchanged and the entry is under a week old.
NM_CACHE="$HOME/Library/Caches/macclean/node_modules.tsv"
NM_CACHE_TTL=604800

_node_modules_sorted() {
  local now; now=$(date +%s)
  local new_cache; new_cache="$(mktemp "${TMPDIR:-/tmp}/macclean-nm.XXXXXX")"
  for base in "$HOME/Documents" "$HOME/Projects" "$HOME/dev" "$HOME/code"; do
    [ -d "$base" ] || continue
    find "$base" -maxdepth 6 \( -name .git -o -name node_modules \) -prune \
      -name node_modules -type d -print 2>/dev/null
  done | while IFS= read -r d; do
    local mtime kb="" cached
    mtime=$(stat -f %m "$d" 2>/dev/null) || continue
    cached=$(awk -F'\t' -v p="$d" -v m="$mtime" -v min=$((now - NM_CACHE_TTL)) \
      '$1 == p && $2 == m && $4 >= min { print $3 "\t" $4; exit }' "$NM_CACHE" 2>/dev/null)
    local stamp="$now"
    if [ -n "$cached" ]; then
      kb="${cached%%$'\t'*}"; stamp="${cached#*$'\t'}"
    else
      kb=$(du -sk "$d" 2>/dev/null | cut -f1)
    fi
    [ -n "$kb" ] || continue
    printf '%s\t%s\t%d\t%d\n' "$d" "$mtime" "$kb" "$stamp" >> "$new_cache"
    [ "$kb" -ge 51200 ] && printf '%d\t%s\n' "$kb" "$d"
  done | sort -k1 -rn
  mkdir -p "$(dirname "$NM_CACHE")" && mv -f "$new_cache" "$NM_CACHE"
}

_old_downloads_sorted() {
  [ -d "$HOME/Downloads" ] || return 0
  find "$HOME/Downloads" -maxdepth 4 -type f \
    -mtime +180 ! -name ".DS_Store" \
    -print 2>/dev/null | while IFS= read -r f; do
    local kb; kb=$(du -sk "$f" 2>/dev/null | cut -f1)
    [ -n "$kb" ] && printf '%d\t%s\n' "$kb" "$f"
  done | sort -k1 -rn
}

_android_sdk_unused_sorted() {
  local sdk="$HOME/Library/Android/sdk"
  [ -d "$sdk" ] || return 0
  local used; used=$(grep -h '^image.sysdir.1=' "$HOME/.android/avd"/*.avd/config.ini 2>/dev/null \
    | sed 's/^image.sysdir.1=//; s#/*$##')
  {
    for d in "$sdk"/system-images/*/*/*; do
      [ -d "$d" ] || continue
      printf '%s\n' "$used" | grep -qxF "${d#"$sdk"/}" || printf '%s\n' "$d"
    done
    # Projects pin recent NDKs; keep the two newest so builds don't re-download
    ls -d "$sdk"/ndk/*/ 2>/dev/null | sed 's#/$##' | sort -V | awk '{ v[NR] = $0 } END { for (i = 1; i <= NR - 2; i++) print v[i] }'
  } | while IFS= read -r d; do
    local kb; kb=$(du -sk "$d" 2>/dev/null | cut -f1)
    [ -n "$kb" ] && printf '%d\t%s\n' "$kb" "$d"
  done | sort -k1 -rn
}

# The UI shows a filelist path as "<dir>/<name>", so runtimes are listed as
# "<runtime uuid>/<display name>" and cat_sim-runtimes deletes by that uuid.
_sim_runtimes_unused_sorted() {
  have xcrun && have python3 || return 0
  python3 -c '
import json, subprocess
def simctl(*a):
    return json.loads(subprocess.run(["xcrun", "simctl", *a, "-j"],
                                     capture_output=True, text=True, check=True).stdout)
used = {rt for rt, devs in simctl("list", "devices")["devices"].items() if devs}
for uuid, r in simctl("runtime", "list").items():
    if r.get("runtimeIdentifier") not in used and r.get("deletable") in (True, "True"):
        name = r["runtimeIdentifier"].split(".")[-1].split("-")[0] + " " + r["version"]
        kb, build = int(r["sizeBytes"]) // 1024, r["build"]
        print(f"{kb}\t{uuid}/{name} ({build})")
' 2>/dev/null | sort -k1 -rn
}

_lima_stopped_sorted() {
  have limactl || return 0
  limactl list --format '{{.Status}}	{{.Dir}}' 2>/dev/null | while IFS=$'\t' read -r st dir; do
    [ "$st" = "Stopped" ] && [ -d "$dir" ] || continue
    local kb; kb=$(du -sk "$dir" 2>/dev/null | cut -f1)
    [ -n "$kb" ] && printf '%d\t%s\n' "$kb" "$dir"
  done | sort -k1 -rn
}

# Reclaimable KB of build cache + unused images; volumes are excluded on purpose.
_docker_reclaimable_kb() {
  have docker || { echo 0; return; }
  docker system df --format '{{.Type}}|{{.Reclaimable}}' 2>/dev/null | awk -F'|' '
    $1 == "Images" || $1 == "Build Cache" {
      split($2, a, " "); v = a[1]; n = v + 0; u = v; gsub(/[0-9.]/, "", u)
      m = (u == "TB") ? 1073741824 : (u == "GB") ? 1048576 : (u == "MB") ? 1024 : (u == "kB" || u == "KB") ? 1 : 0
      t += n * m
    }
    END { printf "%d\n", t }'
}

# Reads "kb<TAB>path" lines; sets _FL_KB, _FL_COUNT and _FL_JSON (first 50 entries).
_collect_filelist() {
  _FL_KB=0; _FL_COUNT=0; _FL_JSON=""
  local fkb fpath
  while IFS=$'\t' read -r fkb fpath; do
    _FL_KB=$((_FL_KB + fkb))
    _FL_COUNT=$((_FL_COUNT + 1))
    [ "$_FL_COUNT" -le 50 ] || continue
    local esc; esc=$(printf '%s' "$fpath" | sed 's/\\/\\\\/g; s/"/\\"/g')
    _FL_JSON="${_FL_JSON}{\"path\":\"${esc}\",\"size_kb\":${fkb},\"size_human\":\"$(human_from_kb "$fkb")\"},"
  done
  _FL_JSON="${_FL_JSON%,}"
}

scan_to_json() {
  local t="${TMPDIR:-/tmp}"
  local scan_dir; scan_dir="$(mktemp -d "${t%/}/macclean-scan.XXXXXX")"
  # Categories are independent, so size them concurrently and join in order.

  (
    local kb h p
    p="$HOME/Library/Developer/Xcode/DerivedData"
    if [ -e "$p" ]; then
      kb=$(dir_kb "$p"); h=$(human_from_kb "$kb")
      emit_json "xcode-derived" "Xcode DerivedData" "$kb" "$h" \
        "true" "Build intermediates — safe to delete"
    fi
  ) > "$scan_dir/00" &

  (
    local kb h p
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
  ) > "$scan_dir/01" &

  (
    local kb h p
    p="$HOME/Library/Developer/CoreSimulator/Caches"
    if [ -e "$p" ]; then
      kb=$(dir_kb "$p"); h=$(human_from_kb "$kb")
      emit_json "simulators" "iOS Simulators" "$kb" "$h" \
        "true" "Sim caches + unavailable devices"
    fi
  ) > "$scan_dir/02" &

  (
    local kb h p
    p="$HOME/Library/Caches/CocoaPods"
    if [ -e "$p" ]; then
      kb=$(dir_kb "$p"); h=$(human_from_kb "$kb")
      emit_json "cocoapods" "CocoaPods" "$kb" "$h" \
        "true" "Pod sources cache — re-fetched on pod install"
    fi
  ) > "$scan_dir/03" &

  (
    local kb h p
    p="$HOME/.gradle/caches"
    if [ -e "$p" ]; then
      kb=$(dir_kb "$p"); h=$(human_from_kb "$kb")
      emit_json "gradle" "Gradle" "$kb" "$h" \
        "true" "Android dep cache — re-downloaded on next build"
    fi
  ) > "$scan_dir/04" &

  (
    local kb h p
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
  ) > "$scan_dir/05" &

  (
    local kb h p
    if have pnpm; then
      local pnpm_path; pnpm_path="$(pnpm store path 2>/dev/null)"
      if [ -n "$pnpm_path" ] && [ -e "$pnpm_path" ]; then
        kb=$(dir_kb "$pnpm_path"); h=$(human_from_kb "$kb")
        emit_json "pnpm" "pnpm store" "$kb" "$h" \
          "true" "Content store — prune removes unreferenced packages"
      fi
    fi
  ) > "$scan_dir/06" &

  (
    local kb h p
    p="$HOME/.npm/_cacache"
    if [ -e "$p" ]; then
      kb=$(dir_kb "$p"); h=$(human_from_kb "$kb")
      emit_json "npm" "npm cache" "$kb" "$h" \
        "true" "npm package cache — safe to clear"
    fi
  ) > "$scan_dir/07" &

  (
    local kb h p
    p="$HOME/Library/Caches/Yarn"
    if [ -e "$p" ]; then
      kb=$(dir_kb "$p"); h=$(human_from_kb "$kb")
      emit_json "yarn" "Yarn cache" "$kb" "$h" \
        "true" "Yarn package cache"
    fi
  ) > "$scan_dir/08" &

  (
    local kb h p
    p="$HOME/.expo"
    if [ -e "$p" ]; then
      kb=$(dir_kb "$p"); h=$(human_from_kb "$kb")
      emit_json "expo" "Expo cache" "$kb" "$h" \
        "true" "Expo CLI cache — regenerated on next run"
    fi
  ) > "$scan_dir/09" &

  (
    # Large files (>200 MB)
    _collect_filelist < <(_large_files_sorted)
    if [ "$_FL_COUNT" -gt 0 ]; then
      emit_json_filelist "large-files" "Large Files (>200 MB)" "$_FL_KB" "$(human_from_kb "$_FL_KB")" \
        "Files over 200 MB — Downloads, Movies, Desktop, Documents (${_FL_COUNT} files)" "$_FL_JSON" ""
    fi
  ) > "$scan_dir/10" &

  (
    # Old downloads (>6 months)
    _collect_filelist < <(_old_downloads_sorted)
    if [ "$_FL_COUNT" -gt 0 ]; then
      emit_json_filelist "old-downloads" "Old Downloads (>6 months)" "$_FL_KB" "$(human_from_kb "$_FL_KB")" \
        "Files in ~/Downloads not modified in 6+ months (${_FL_COUNT} files)" "$_FL_JSON" ""
    fi
  ) > "$scan_dir/11" &

  (
    local kb p
    # Deep clean: user-caches
    p="$HOME/Library/Caches"
    if [ -e "$p" ]; then
      kb=$(dir_kb "$p")
      emit_json "user-caches" "User Caches" "$kb" "$(human_from_kb "$kb")" \
        "true" "~/Library/Caches — apps regenerate on next launch" "aggressive"
    fi
  ) > "$scan_dir/12" &

  (
    local kb p
    # Deep clean: trash
    p="$HOME/.Trash"
    if [ -e "$p" ]; then
      kb=$(dir_kb "$p")
      emit_json "trash" "Trash" "$kb" "$(human_from_kb "$kb")" \
        "true" "~/.Trash — permanently deletes everything in Trash" "aggressive"
    fi
  ) > "$scan_dir/13" &

  (
    # Deep clean: node_modules (regenerable via install, but touches project dirs)
    _collect_filelist < <(_node_modules_sorted)
    if [ "$_FL_COUNT" -gt 0 ]; then
      emit_json_filelist "node-modules" "node_modules (>50 MB)" "$_FL_KB" "$(human_from_kb "$_FL_KB")" \
        "Project node_modules — regenerate with npm/yarn/pnpm install (${_FL_COUNT} dirs)" "$_FL_JSON" "aggressive"
    fi
  ) > "$scan_dir/14" &

  (
    local kb p
    # Deep clean: simulator devices (erases sim content & settings)
    p="$HOME/Library/Developer/CoreSimulator/Devices"
    if [ -e "$p" ]; then
      kb=$(dir_kb "$p")
      emit_json "simulator-devices" "Simulator Devices" "$kb" "$(human_from_kb "$kb")" \
        "true" "Erases ALL simulator content & settings (apps, data) — sims stay installed" "aggressive"
    fi
  ) > "$scan_dir/15" &

  (
    # Deep clean: Android AVDs (moved to Trash — emulator state is lost)
    _collect_filelist < <(_avd_sorted)
    if [ "$_FL_COUNT" -gt 0 ]; then
      emit_json_filelist "android-avd" "Android AVDs" "$_FL_KB" "$(human_from_kb "$_FL_KB")" \
        "Emulator virtual devices — moved to Trash, recreate via Device Manager (${_FL_COUNT} AVDs)" "$_FL_JSON" "irreversible"
    fi
  ) > "$scan_dir/16" &

  (
    # Deep clean: Android SDK parts no AVD or recent build uses
    _collect_filelist < <(_android_sdk_unused_sorted)
    if [ "$_FL_COUNT" -gt 0 ]; then
      emit_json_filelist "android-sdk" "Android SDK images/NDK" "$_FL_KB" "$(human_from_kb "$_FL_KB")" \
        "System images no AVD uses + all but the 2 newest NDKs - moved to Trash, SDK Manager re-downloads (${_FL_COUNT} items)" "$_FL_JSON" "aggressive"
    fi
  ) > "$scan_dir/17" &

  (
    local kb p
    # Deep clean: xcode-archives (move to Trash for safety)
    p="$HOME/Library/Developer/Xcode/Archives"
    if [ -e "$p" ]; then
      kb=$(dir_kb "$p")
      emit_json "xcode-archives" "Xcode Archives" "$kb" "$(human_from_kb "$kb")" \
        "true" "Release builds + dSYMs — moved to Trash (not permanent)" "irreversible"
    fi
  ) > "$scan_dir/18" &

  (
    # Deep clean: iOS simulator runtimes no simulator uses
    _collect_filelist < <(_sim_runtimes_unused_sorted)
    if [ "$_FL_COUNT" -gt 0 ]; then
      emit_json_filelist "sim-runtimes" "Unused Simulator Runtimes" "$_FL_KB" "$(human_from_kb "$_FL_KB")" \
        "Runtimes with no simulator - re-download via Xcode > Settings > Components (${_FL_COUNT} runtimes)" "$_FL_JSON" "aggressive"
    fi
  ) > "$scan_dir/19" &

  (
    # Deep clean: stopped Lima VMs (not Colima's own VM)
    _collect_filelist < <(_lima_stopped_sorted)
    if [ "$_FL_COUNT" -gt 0 ]; then
      emit_json_filelist "lima-vms" "Stopped Lima VMs" "$_FL_KB" "$(human_from_kb "$_FL_KB")" \
        "Stopped Lima virtual machines - deleting erases everything inside them (${_FL_COUNT} VMs)" "$_FL_JSON" "irreversible"
    fi
  ) > "$scan_dir/20" &

  (
    # Deep clean: Docker build cache + unused images (volumes are left alone: they hold data)
    local kb; kb=$(_docker_reclaimable_kb)
    if [ "${kb:-0}" -gt 0 ]; then
      emit_json "docker" "Docker build cache + images" "$kb" "$(human_from_kb "$kb")" \
        "true" "Build cache + images no container uses - then trims the Colima disk so macOS gets the space back" "aggressive"
    fi
  ) > "$scan_dir/21" &

  wait
  local f first=true
  printf '['
  for f in "$scan_dir"/*; do
    [ -s "$f" ] || continue
    $first || printf ','
    first=false
    cat "$f"
  done
  printf '\n]\n'
  rm -r -- "$scan_dir"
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
  header "Xcode Archives ${RED}(release builds + dSYMs — NOT regenerable)${RST}"
  local p="$HOME/Library/Developer/Xcode/Archives"
  report_path "Archives" "$p"
  if $APPLY; then
    note "${RED}WARNING: Archives cannot be rebuilt. They will be moved to Trash (not permanently deleted).${RST}"
    if confirm; then
      trash_file "$p" && ok "moved Archives to Trash — recover from Finder if needed"
    fi
  else
    note "Xcode Archives are NOT regenerable — only delete if you no longer need these builds."
    note "Use Xcode > Window > Organizer to manage individual archives."
  fi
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

cat_expo() {
  header "Expo CLI cache (~/.expo)"
  local p="$HOME/.expo"
  report_path "Expo cache" "$p"
  if confirm; then safe_rm "$p" && ok "cleared Expo cache"; fi
}

cat_node-modules() {
  [ -z "$ONLY" ] && { $AGGRESSIVE || return 0; }
  header "${YEL}node_modules (>50 MB) — regenerate with npm/yarn/pnpm install${RST}"
  local count=0 total_kb=0
  while IFS=$'\t' read -r kb path; do
    TOTAL_KB=$((TOTAL_KB + kb))
    total_kb=$((total_kb + kb))
    printf "  %-60s  ${BOLD}%8s${RST}\n" "${path/#$HOME/~}" "$(human_from_kb "$kb")"
    count=$((count + 1))
  done < <(_node_modules_sorted)
  if [ "$count" -eq 0 ]; then note "no node_modules >50 MB found"; return; fi
  note "$count dir(s) — total $(human_from_kb "$total_kb")"
  note "You will need to reinstall dependencies before the next build."
  if confirm; then
    while IFS=$'\t' read -r kb path; do
      safe_rm "$path" && ok "removed: ${path/#$HOME/~}"
    done < <(_node_modules_sorted)
  fi
}

cat_simulator-devices() {
  [ -z "$ONLY" ] && { $AGGRESSIVE || return 0; }
  header "${YEL}Simulator Devices (erases ALL simulator content & settings)${RST}"
  local p="$HOME/Library/Developer/CoreSimulator/Devices"
  report_path "Simulator Devices" "$p"
  have xcrun || { note "xcrun not found — skipping"; return; }
  note "Will run: xcrun simctl delete unavailable && xcrun simctl shutdown all && xcrun simctl erase all"
  if confirm; then
    xcrun simctl delete unavailable >/dev/null 2>&1 && ok "deleted unavailable simulators"
    xcrun simctl shutdown all >/dev/null 2>&1
    xcrun simctl erase all >/dev/null 2>&1 && ok "erased all simulator content"
  fi
}

cat_android-avd() {
  [ -z "$ONLY" ] && { $AGGRESSIVE || return 0; }
  header "${RED}Android AVDs (emulator virtual devices — NOT regenerable)${RST}"
  local count=0 total_kb=0
  while IFS=$'\t' read -r kb path; do
    total_kb=$((total_kb + kb))
    printf "  %-50s  ${BOLD}%8s${RST}\n" "$(basename "$path")" "$(human_from_kb "$kb")"
    count=$((count + 1))
  done < <(_avd_sorted)
  if [ "$count" -eq 0 ]; then note "no AVDs found"; return; fi
  note "$count AVD(s) — total $(human_from_kb "$total_kb")"
  if $APPLY; then
    note "${RED}WARNING: AVD state is lost. Moved to Trash — recreate via Android Studio Device Manager.${RST}"
    if confirm; then
      while IFS=$'\t' read -r kb path; do
        trash_file "$path" && ok "→ Trash: $(basename "$path")"
        local ini="${path%.avd}.ini"
        [ -f "$ini" ] && trash_file "$ini"
      done < <(_avd_sorted)
    fi
  else
    note "Delete only AVDs you no longer use — each holds its own emulator snapshot/data."
  fi
}

# Prints "kb<TAB>path" rows from a lister and returns 1 when it found nothing.
_report_rows() {
  local lister="$1" empty_msg="$2" count=0 total_kb=0 kb path
  while IFS=$'\t' read -r kb path; do
    TOTAL_KB=$((TOTAL_KB + kb))
    total_kb=$((total_kb + kb))
    printf "  %-60s  ${BOLD}%8s${RST}\n" "${path/#$HOME/~}" "$(human_from_kb "$kb")"
    count=$((count + 1))
  done < <("$lister")
  if [ "$count" -eq 0 ]; then note "$empty_msg"; return 1; fi
  note "$count item(s) - total $(human_from_kb "$total_kb")"
}

cat_android-sdk() {
  [ -z "$ONLY" ] && { $AGGRESSIVE || return 0; }
  header "${YEL}Android SDK - system images no AVD uses + all but the 2 newest NDKs${RST}"
  _report_rows _android_sdk_unused_sorted "nothing unused found" || return 0
  note "Moved to Trash. SDK Manager or Gradle re-downloads them when needed."
  if confirm; then
    while IFS=$'\t' read -r kb path; do
      trash_file "$path" && ok "-> Trash: ${path#"$HOME/Library/Android/sdk/"}"
    done < <(_android_sdk_unused_sorted)
  fi
}

cat_sim-runtimes() {
  [ -z "$ONLY" ] && { $AGGRESSIVE || return 0; }
  header "${YEL}iOS simulator runtimes with no simulator${RST}"
  _report_rows _sim_runtimes_unused_sorted "no unused runtimes" || return 0
  note "Re-download via Xcode > Settings > Components."
  if confirm; then
    while IFS=$'\t' read -r kb entry; do
      if xcrun simctl runtime delete "${entry%%/*}" >/dev/null 2>&1; then
        ok "deleted runtime ${entry#*/}"
      else
        note "${RED}failed to delete runtime ${entry#*/}${RST}"
      fi
    done < <(_sim_runtimes_unused_sorted)
  fi
}

cat_lima-vms() {
  [ -z "$ONLY" ] && { $AGGRESSIVE || return 0; }
  header "${RED}Stopped Lima VMs (everything inside them is erased)${RST}"
  _report_rows _lima_stopped_sorted "no stopped Lima VMs" || return 0
  if confirm; then
    while IFS=$'\t' read -r kb dir; do
      local name; name=$(basename "$dir")
      if limactl delete "$name" >/dev/null 2>&1; then
        ok "deleted VM $name"
      else
        note "${RED}failed to delete VM $name${RST}"
      fi
    done < <(_lima_stopped_sorted)
  fi
}

cat_docker() {
  [ -z "$ONLY" ] && { $AGGRESSIVE || return 0; }
  header "${YEL}Docker build cache + images no container uses${RST}"
  have docker || { note "docker not installed - skipping"; return 0; }
  local kb; kb=$(_docker_reclaimable_kb)
  TOTAL_KB=$((TOTAL_KB + kb))
  printf "  %-24s ${BOLD}%8s${RST}\n" "Reclaimable" "$(human_from_kb "$kb")"
  note "Will run: docker builder prune -af && docker image prune -af (volumes are kept)"
  have colima && note "Then: colima ssh -- sudo fstrim -a (returns freed space to macOS)"
  if confirm; then
    docker builder prune -af >/dev/null 2>&1 && ok "pruned build cache"
    docker image prune -af >/dev/null 2>&1 && ok "pruned unused images"
    if have colima && colima status >/dev/null 2>&1; then
      colima ssh -- sudo fstrim -a >/dev/null 2>&1 && ok "trimmed Colima disk"
    fi
  fi
}

cat_large-files() {
  header "Large Files (>200 MB) — Downloads, Movies, Desktop, Documents"
  local count=0 total_kb=0
  while IFS=$'\t' read -r kb path; do
    TOTAL_KB=$((TOTAL_KB + kb))
    total_kb=$((total_kb + kb))
    printf "  %-50s  ${BOLD}%8s${RST}\n" "$(basename "$path")" "$(human_from_kb "$kb")"
    count=$((count + 1))
  done < <(_large_files_sorted)
  if [ "$count" -eq 0 ]; then note "no files >200 MB found"; return; fi
  note "$count file(s) — total $(human_from_kb "$total_kb")"
  if confirm; then
    while IFS=$'\t' read -r kb path; do
      trash_file "$path" && ok "→ Trash: $(basename "$path")"
    done < <(_large_files_sorted)
  fi
}

cat_old-downloads() {
  header "Old Downloads (not modified in 6+ months)"
  local count=0 total_kb=0
  while IFS=$'\t' read -r kb path; do
    TOTAL_KB=$((TOTAL_KB + kb))
    total_kb=$((total_kb + kb))
    printf "  %-50s  ${BOLD}%8s${RST}\n" "$(basename "$path")" "$(human_from_kb "$kb")"
    count=$((count + 1))
  done < <(_old_downloads_sorted)
  if [ "$count" -eq 0 ]; then note "no old files in ~/Downloads"; return; fi
  note "$count file(s) — total $(human_from_kb "$total_kb")"
  if confirm; then
    while IFS=$'\t' read -r kb path; do
      trash_file "$path" && ok "→ Trash: $(basename "$path")"
    done < <(_old_downloads_sorted)
  fi
}

cat_user-caches() {
  # Runs in aggressive mode OR when explicitly targeted via --only
  [ -z "$ONLY" ] && { $AGGRESSIVE || return 0; }
  header "${YEL}~/Library/Caches (general app caches)${RST}"
  local p="$HOME/Library/Caches"
  report_path "User caches" "$p"
  note "Apps regenerate these — quit your apps first to avoid odd states."
  if confirm; then
    find "$p" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + 2>/dev/null
    ok "cleared user caches"
  fi
}

cat_trash() {
  [ -z "$ONLY" ] && { $AGGRESSIVE || return 0; }
  header "${YEL}Trash (~/.Trash — permanent delete)${RST}"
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
printf "${BOLD}MAccleaN${RST} — dev macOS cleanup\n"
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
