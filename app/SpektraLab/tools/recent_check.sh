#!/bin/bash
# Recent, timestamps, batch resolution, relink and relaunch on an isolated Debug app.
set -euo pipefail
here=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
app="$here/build/DerivedData/Build/Products/Debug-maccatalyst/SpektraLab.app"
out="$here/build/recent-check"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --app) app=$2; shift 2 ;;
    --out) out=$2; shift 2 ;;
    *) echo "unknown: $1"; exit 2 ;;
  esac
done
mkdir -p "$out"
out=$(CDPATH= cd -- "$out" && pwd)
out=$(mktemp -d "$out/session.XXXXXX")
home=$(mktemp -d "${TMPDIR:-/tmp}/spk-recent-home.XXXXXX")
suite="spk-recent-$(uuidgen)"
source "$here/tools/check_app.sh"
check_app_isolate "$app"
cleanup() {
  defaults delete "$suite" >/dev/null 2>&1 || true
  check_app_cleanup
  rm -rf "$home"
}
trap cleanup EXIT
fixture="$here/SampleSources/scene_raw_srgb.jpg"
raw="${SPEKTRALAB_RAW_TESTS:-$here/../../curated_RAW_test}/TG-7_UWAG0002.ORF"
[[ -f "$fixture" && -x "$bin" ]] || { echo "missing Debug app or photo fixture"; exit 2; }
[[ -f "$raw" ]] || { echo "missing RAW fixture: $raw"; exit 2; }
mkdir -p "$out/run1" "$out/run2" "$out/captures"
set +e
CFFIXED_USER_HOME="$home" "$bin" --library real --defaults-suite "$suite" --window-size 1400x900 \
  --capture-window "$out/captures" --recent-check "$out/run1" --recent-check-photo "$fixture" --recent-check-raw "$raw" > "$out/run1.log" 2>&1
s1=$?
CFFIXED_USER_HOME="$home" "$bin" --library real --defaults-suite "$suite" --window-size 1400x900 \
  --capture-window "$out/captures" --recent-check "$out/run2" --recent-check-phase two > "$out/run2.log" 2>&1
s2=$?
set -e
echo "recent-check: run 1 exit $s1; run 2 exit $s2; reports in $out"
rg '^recent-check:' "$out/run1.log" "$out/run2.log" || true
[[ $s1 -eq 0 && $s2 -eq 0 ]]
