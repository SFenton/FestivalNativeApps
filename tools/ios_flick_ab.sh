#!/usr/bin/env bash
set -euo pipefail

export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUTPUT_ROOT="${FST_PERF_OUTPUT_ROOT:-$ROOT/apple/build/perf/flick-ab}"
DEFAULT_PATTERN="forward,forward,forward,reverse"
DEFAULT_DEVICE_UDID="00008160-00022D8230914036"

usage() {
  cat <<'EOF'
Usage:
  tools/ios_flick_ab.sh [--dry-run] <git-commit-or-worktree-path> <label> \
    [--page suggestions] \
    [--flick-pattern forward,forward,forward,reverse] \
    [--flick-velocity 700] \
    [--workload flicks|sustained-drags|deep-flicks|deep-drags|sheet-cycle|subpage-cycle|toggle-cycle] \
    [--dwell-ms 80] \
    [--gesture-plan plan.json] \
    [--control fst.songs.sort.direction.descending] \
    [--dry-run]

Build and sign FestivalMobile Release, install it in place on
$FST_PERF_DEVICE_UDID (or the authorized iPhone 18 Pro default), open the named
populated page, and record/score native flicks. Existing app data is preserved.
EOF
}

DRY_RUN=0
if [[ "${1:-}" == "--dry-run" ]]; then
  DRY_RUN=1
  shift
fi
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi
if (( $# < 2 )); then
  usage >&2
  exit 2
fi

SOURCE="$1"
LABEL="$2"
shift 2
PAGE="suggestions"
PATTERN="$DEFAULT_PATTERN"
PATTERN_SET=0
VELOCITY="700"
VELOCITY_SET=0
WORKLOAD="flicks"
DWELL_MS=""
GESTURE_PLAN=""
CONTROL=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --page)
      PAGE="${2:-}"
      shift 2
      ;;
    --flick-pattern)
      PATTERN="${2:-}"
      PATTERN_SET=1
      shift 2
      ;;
    --flick-velocity)
      VELOCITY="${2:-}"
      VELOCITY_SET=1
      shift 2
      ;;
    --workload)
      WORKLOAD="${2:-}"
      shift 2
      ;;
    --dwell-ms)
      DWELL_MS="${2:-}"
      shift 2
      ;;
    --gesture-plan)
      GESTURE_PLAN="${2:-}"
      shift 2
      ;;
    --control)
      CONTROL="${2:-}"
      shift 2
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ ! "$LABEL" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
  echo "Label must be a safe path component." >&2
  exit 2
fi
if [[ ! "$PAGE" =~ ^[a-z0-9-]+(:[a-z0-9.-]+)?$ ]]; then
  echo "Page must be a registered lowercase identifier." >&2
  exit 2
fi
if [[ ! "$PATTERN" =~ ^(forward|reverse)(,(forward|reverse))*$ ]]; then
  echo "Flick pattern must be comma-separated forward/reverse values." >&2
  exit 2
fi
IFS=',' read -r -a PATTERN_ITEMS <<< "$PATTERN"
if (( ${#PATTERN_ITEMS[@]} > 20 )); then
  echo "Flick pattern is limited to twenty gestures." >&2
  exit 2
fi
if [[ -n "$GESTURE_PLAN" && ! -f "$GESTURE_PLAN" ]]; then
  echo "Gesture plan must be a JSON file: $GESTURE_PLAN" >&2
  exit 2
fi
if [[ -n "$GESTURE_PLAN" ]]; then
  GESTURE_PLAN="$(cd "$(dirname "$GESTURE_PLAN")" && pwd)/$(basename "$GESTURE_PLAN")"
fi
if [[ "$WORKLOAD" != "flicks" && "$WORKLOAD" != "sustained-drags" \
    && "$WORKLOAD" != "deep-flicks" && "$WORKLOAD" != "deep-drags" \
    && "$WORKLOAD" != "sheet-cycle" && "$WORKLOAD" != "subpage-cycle" \
    && "$WORKLOAD" != "toggle-cycle" ]]; then
  echo "Workload must be a registered scroll or transition workload." >&2
  exit 2
fi
if [[ "$WORKLOAD" == "sheet-cycle" || "$WORKLOAD" == "subpage-cycle" \
   || "$WORKLOAD" == "toggle-cycle" ]]; then
  if [[ "$WORKLOAD" == "subpage-cycle" ]]; then
    case "$PAGE" in
      songs-filter-sub:*) ;;
      *)
        echo "subpage-cycle requires songs-filter-sub:<id>." >&2
        exit 2
        ;;
    esac
  else
    case "$PAGE" in
      songs-filter|songs-sort|suggestions-filter) ;;
      songs-filter-sub:*)
        if [[ "$WORKLOAD" != "toggle-cycle" ]]; then
          echo "Songs Filter sub-pages accept subpage-cycle or toggle-cycle." >&2
          exit 2
        fi
        ;;
      *)
        echo "Transition workloads require a registered sheet page key." >&2
        exit 2
        ;;
    esac
  fi
  if [[ $PATTERN_SET -ne 0 || $VELOCITY_SET -ne 0 || -n "$DWELL_MS" ]]; then
    echo "Transition workloads do not accept gesture pattern, velocity or dwell options." >&2
    exit 2
  fi
  if [[ "$WORKLOAD" == "toggle-cycle" && -z "$GESTURE_PLAN" && -z "$CONTROL" ]]; then
    echo "toggle-cycle needs --control <accessibility identifier>." >&2
    exit 2
  fi
elif [[ -n "$CONTROL" ]]; then
  echo "--control is only valid for toggle-cycle." >&2
  exit 2
fi
if [[ -n "$DWELL_MS" ]]; then
  if [[ ! "$DWELL_MS" =~ ^[0-9]+([.][0-9]+)?$ ]] \
      || ! awk -v value="$DWELL_MS" 'BEGIN { exit !(value >= 0 && value <= 300) }'; then
    echo "Dwell must be between 0 and 300 milliseconds." >&2
    exit 2
  fi
fi
if (( PATTERN_SET == 0 )); then
  if [[ "$WORKLOAD" == "deep-flicks" ]]; then
    case "$PAGE" in
      songs-filter|songs-sort|suggestions-filter|songs-filter-sub:*)
        PATTERN="forward,reverse,forward,reverse,forward,reverse,forward,reverse,forward,reverse,forward,reverse,forward,reverse,forward,reverse,forward,reverse,forward,reverse"
        ;;
      *)
        PATTERN="forward,forward,forward,forward,forward,forward,forward,forward,forward,forward,forward,forward,forward,forward,reverse,reverse,reverse,reverse"
        ;;
    esac
  elif [[ "$WORKLOAD" == "deep-drags" ]]; then
    PATTERN="forward,forward,forward,forward,forward,forward,forward,forward,forward,forward,forward,forward,reverse,reverse,reverse,reverse"
  fi
fi
IFS=',' read -r -a PATTERN_ITEMS <<< "$PATTERN"
if [[ $VELOCITY_SET -eq 0 ]]; then
  if [[ "$WORKLOAD" == "deep-flicks" ]]; then
    case "$PAGE" in
      notifications) VELOCITY="3800" ;;
      search|global-search) VELOCITY="3000" ;;
      song-leaderboard) VELOCITY="3000" ;;
      songs-filter|songs-sort|suggestions-filter|songs-filter-sub:*) VELOCITY="2000" ;;
      *) VELOCITY="4500" ;;
    esac
  elif [[ "$WORKLOAD" == "deep-drags" ]]; then
    VELOCITY="2000"
  elif [[ "$WORKLOAD" == "sustained-drags" ]]; then
    VELOCITY="400"
  else
    VELOCITY="1600"
  fi
fi
if [[ ! "$VELOCITY" =~ ^[0-9]+([.][0-9]+)?$ ]] \
    || ! awk -v value="$VELOCITY" 'BEGIN { exit !(value >= 250 && value <= 10000) }'; then
  echo "Gesture velocity must be between 250 and 10000 points/second." >&2
  exit 2
fi

RUN="$OUTPUT_ROOT/$LABEL"
if [[ -e "$RUN" ]]; then
  echo "Output already exists; choose a new label: $RUN" >&2
  exit 2
fi

if [[ -d "$SOURCE" ]]; then
  SOURCE_ORIGIN="$(cd "$SOURCE" && pwd)"
  SOURCE_SHA="$(git -C "$SOURCE_ORIGIN" rev-parse HEAD)"
  SOURCE_MODE="worktree"
  if [[ -n "$(git -C "$SOURCE_ORIGIN" status --porcelain -- apple 2>/dev/null || true)" ]]; then
    SOURCE_DIRTY=1
  else
    SOURCE_DIRTY=0
  fi
elif SOURCE_SHA="$(git -C "$ROOT" rev-parse --verify "$SOURCE^{commit}" 2>/dev/null)"; then
  SOURCE_MODE="commit"
  SOURCE_DIR="$RUN/source"
  SOURCE_DIRTY=0
else
  echo "Source is neither a worktree path nor a commit in $ROOT." >&2
  exit 2
fi
SOURCE_DIR="$RUN/source"

PYTHONPATH="$ROOT/tools" python3 - \
  "$PAGE" "$PATTERN" "$VELOCITY" "$WORKLOAD" "$GESTURE_PLAN" "$DWELL_MS" "$CONTROL" <<'PY'
import sys
from live_suggestions_capture import validated_gesture_plan

page, pattern, velocity, workload, plan_value, dwell_ms, control = sys.argv[1:]
validated_gesture_plan(
    plan_value or None,
    pattern=pattern,
    velocity=float(velocity),
    workload=workload,
    dwell_ms=float(dwell_ms) if dwell_ms else None,
    page=page,
    control=control or None,
)
PY

if (( DRY_RUN )); then
  cat <<EOF
source_mode=$SOURCE_MODE
source_sha=$SOURCE_SHA
source_dirty=$SOURCE_DIRTY
output=$RUN
page=$PAGE
flick_pattern=$PATTERN
flick_velocity=$VELOCITY
workload=$WORKLOAD
dwell_ms=${DWELL_MS:-0}
control=${CONTROL:-<none>}
driver=inapp
gesture_plan=${GESTURE_PLAN:-<generated>}
device=\${FST_PERF_DEVICE_UDID:-$DEFAULT_DEVICE_UDID}
EOF
  exit 0
fi

DEVICE="${FST_PERF_DEVICE_UDID:-$DEFAULT_DEVICE_UDID}"
mkdir -p "$RUN"
DERIVED="$RUN/derived-data"
XCODEGEN_CACHE="$RUN/xcodegen-cache"
cleanup_build_artifacts() {
  local status=$?
  if [[ "${FST_PERF_KEEP_DERIVED_DATA:-0}" != "1" ]]; then
    if ! rm -rf -- "$DERIVED" "$XCODEGEN_CACHE" "$SOURCE_DIR/apple/DerivedData"; then
      echo "Failed to clean capture build artifacts in $RUN." >&2
      if (( status == 0 )); then
        status=1
      fi
    fi
  fi
  exit "$status"
}
trap cleanup_build_artifacts EXIT

mkdir -p "$SOURCE_DIR"
if [[ "$SOURCE_MODE" == "commit" ]]; then
  git -C "$ROOT" archive "$SOURCE_SHA" apple | tar -x -C "$SOURCE_DIR"
else
  rsync -a \
    --exclude='.build/' \
    --exclude='.swiftpm/' \
    --exclude='build/' \
    --exclude='DerivedData/' \
    --exclude='FestivalNativeApple.xcodeproj/' \
    "$SOURCE_ORIGIN/apple/" "$SOURCE_DIR/apple/"
fi

APP_PROJECT="$SOURCE_DIR/apple/FestivalNativeApple.xcodeproj"
BUILD_LOG="$RUN/build-release.log"
xcodegen generate \
  --quiet \
  --spec "$SOURCE_DIR/apple/project.yml" \
  --project "$SOURCE_DIR/apple" \
  --cache-path "$XCODEGEN_CACHE"

BUILD_CONDITIONS=('SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) FST_PERF_TOUCH_DRIVER')
DEVELOPER_DIR="$DEVELOPER_DIR" python3 "$ROOT/tools/devcap.py" run \
  --pool build \
  --wait 120 \
  --hold 900 \
  --purpose "Build $LABEL Release for native flick A/B" \
  -- \
  env DEVELOPER_DIR="$DEVELOPER_DIR" xcodebuild \
    -quiet \
    -project "$APP_PROJECT" \
    -scheme FestivalMobile \
    -configuration Release \
    -destination generic/platform=iOS \
    -derivedDataPath "$DERIVED" \
    -jobs 4 \
    ARCHS=arm64 \
    CODE_SIGNING_ALLOWED=YES \
    CODE_SIGN_STYLE=Automatic \
    DEVELOPMENT_TEAM="${FST_PERF_DEVELOPMENT_TEAM:-3Q9X8JX23S}" \
    'CODE_SIGN_IDENTITY=Apple Development' \
    "${BUILD_CONDITIONS[@]}" \
    FST_GIT_SHA="$SOURCE_SHA" \
    build \
    >"$BUILD_LOG" 2>&1

APP="$DERIVED/Build/Products/Release-iphoneos/FestivalMobile.app"
BINARY="$APP/FestivalMobile"
codesign --verify --deep --strict "$APP"
UUID_LINE="$(xcrun dwarfdump --uuid "$BINARY" | awk '/arm64/ { print; exit }')"
MACH_O_UUID="$(awk '{print $2}' <<<"$UUID_LINE")"
if [[ ! "$MACH_O_UUID" =~ ^[A-F0-9]{8}(-[A-F0-9]{4}){3}-[A-F0-9]{12}$ ]]; then
  echo "Could not identify the signed arm64 Mach-O UUID." >&2
  exit 2
fi
BINARY_SHA256="$(shasum -a 256 "$BINARY" | awk '{print $1}')"

PYTHONPATH="$ROOT/tools" python3 - \
  "$RUN/identity.json" "$SOURCE_MODE" "$SOURCE_SHA" "$SOURCE_DIRTY" \
  "$MACH_O_UUID" "$BINARY_SHA256" "$PAGE" "$PATTERN" "$VELOCITY" \
  "$WORKLOAD" "$GESTURE_PLAN" "inapp" "$DWELL_MS" "$CONTROL" <<'PY'
import json
import sys
from live_suggestions_capture import validated_gesture_plan

(
    path, mode, sha, dirty, uuid, binary_sha, page, pattern, velocity,
    workload, plan_value, driver, dwell_ms, control,
) = sys.argv[1:]
plan = validated_gesture_plan(
    plan_value or None,
    pattern=pattern,
    velocity=float(velocity),
    workload=workload,
    dwell_ms=float(dwell_ms) if dwell_ms else None,
    page=page,
    control=control or None,
)
with open(path, "x", encoding="utf-8") as stream:
    json.dump({
        "source_mode": mode,
        "source_sha": sha,
        "source_dirty": bool(int(dirty)),
        "macho_uuid": uuid,
        "binary_sha256": binary_sha,
        "page": page,
        "flick_pattern": pattern,
        "flick_velocity": float(velocity),
        "workload": plan["workload"],
        "gesture_plan": plan,
        "driver": driver,
        "driver_caveat": (
            "In-process touches bypass backboardd's HID touch rate boost; "
            "compare only with in-app-driver captures, not XCTest numbers."
        ),
    }, stream, indent=2)
    stream.write("\n")
PY

REPORT="$RUN/report.json"
MARKDOWN="$RUN/report.md"
CAPTURE_STATUS="$RUN/capture.exit"
export FST_FLICK_ROOT="$ROOT"
export FST_FLICK_DEVICE="$DEVICE"
export FST_FLICK_APP="$APP"
export FST_FLICK_PAGE="$PAGE"
export FST_FLICK_PATTERN="$PATTERN"
export FST_FLICK_VELOCITY="$VELOCITY"
export FST_FLICK_WORKLOAD="$WORKLOAD"
export FST_FLICK_DWELL_MS="$DWELL_MS"
export FST_PERF_CONTROL="$CONTROL"
export FST_FLICK_GESTURE_PLAN="$GESTURE_PLAN"
export FST_FLICK_UUID="$MACH_O_UUID"
export FST_FLICK_REPORT="$REPORT"
export FST_FLICK_MARKDOWN="$MARKDOWN"
export FST_FLICK_CAPTURE_STATUS="$CAPTURE_STATUS"
export FST_FLICK_BEFORE="$RUN/screenshot-before.png"
export FST_FLICK_AFTER="$RUN/screenshot-after.png"

DEVELOPER_DIR="$DEVELOPER_DIR" python3 "$ROOT/tools/devcap.py" run \
  --device "$DEVICE" \
  --wait 120 \
  --hold 900 \
  --purpose "Install and capture $LABEL native scroll plan" \
  -- \
  bash -c '
    set -euo pipefail
    xcrun devicectl device install app --device "$FST_FLICK_DEVICE" "$FST_FLICK_APP"
    set +e
    plan_args=()
    if [[ -n "$FST_FLICK_GESTURE_PLAN" ]]; then
      plan_args=(--gesture-plan "$FST_FLICK_GESTURE_PLAN")
    else
      plan_args=(
        --flick-pattern "$FST_FLICK_PATTERN"
        --flick-velocity "$FST_FLICK_VELOCITY"
        --workload "$FST_FLICK_WORKLOAD"
      )
      if [[ -n "$FST_PERF_CONTROL" ]]; then
        plan_args+=(--control "$FST_PERF_CONTROL")
      fi
    fi
    if [[ -n "$FST_FLICK_DWELL_MS" ]]; then
      plan_args+=(--dwell-ms "$FST_FLICK_DWELL_MS")
    fi
    python3 "$FST_FLICK_ROOT/tools/live_suggestions_capture.py" inapp-record \
      --device "$FST_FLICK_DEVICE" \
      --page "$FST_FLICK_PAGE" \
      --expected-marker-image-uuid "$FST_FLICK_UUID" \
      --output "$FST_FLICK_REPORT" \
      --markdown "$FST_FLICK_MARKDOWN" \
      --screenshot-before "$FST_FLICK_BEFORE" \
      --screenshot-after "$FST_FLICK_AFTER" \
      "${plan_args[@]}"
    status=$?
    set -e
    printf "%s\n" "$status" > "$FST_FLICK_CAPTURE_STATUS"
    if [[ $status -ne 0 && ! -f "$FST_FLICK_REPORT" ]]; then
      exit 2
    fi
  '

echo "Native flick capture complete (in-app driver):"
echo "  identity=$RUN/identity.json"
echo "  report=$REPORT"
echo "  markdown=$MARKDOWN"
echo "  screenshots=$RUN/screenshot-before.png$(if [[ -f "$RUN/screenshot-after.png" ]]; then printf ",%s" "$RUN/screenshot-after.png"; fi)"
echo "  caveat=in-process touches; compare only with in-app-driver captures"
capture_status="$(cat "$CAPTURE_STATUS" 2>/dev/null || true)"
echo "  capture_status=$capture_status"
if [[ ! "$capture_status" =~ ^[0-9]+$ ]]; then
  exit 2
fi
capture_result="$(
  python3 - "$REPORT" <<'PY' 2>/dev/null || true
import json
import sys
try:
    with open(sys.argv[1], encoding="utf-8") as stream:
        print(json.load(stream).get("cadence", {}).get("status", ""))
except (OSError, ValueError, TypeError):
    pass
PY
)"
if [[ "$capture_result" == "not-applicable" ]]; then
  capture_na_reason="$(
    python3 - "$REPORT" <<'PY' 2>/dev/null || true
import json
import sys
try:
    with open(sys.argv[1], encoding="utf-8") as stream:
        issues = json.load(stream).get("cadence", {}).get("issues", [])
        print(issues[0] if issues else "measurement-not-applicable")
except (OSError, ValueError, TypeError, IndexError):
    print("measurement-not-applicable")
PY
)"
  echo "  result=not-applicable ($capture_na_reason)"
  exit 0
fi
if (( capture_status != 0 )); then
  exit "$capture_status"
fi
