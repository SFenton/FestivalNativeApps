#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
PRIMARY_ROOT="${FST_PRIMARY_REPO:-}"
if [[ -z "$PRIMARY_ROOT" ]]; then
  candidate="$TARGET_ROOT"
  while [[ "$candidate" != "/" ]]; do
    if [[ -d "$candidate/.git" && -d "$candidate/contracts" ]]; then
      PRIMARY_ROOT="$candidate"
      break
    fi
    candidate="$(dirname "$candidate")"
  done
fi
if [[ -z "$PRIMARY_ROOT" ]]; then
  echo "Set FST_PRIMARY_REPO to the FestivalNativeApps primary checkout." >&2
  exit 2
fi

DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
OUTPUT="$PRIMARY_ROOT/apple/build/perf/pro18-live-suggestions-prep/driver"
PROJECT="$OUTPUT/LiveSuggestionsDriver.xcodeproj"
DERIVED_DATA="$OUTPUT/DerivedData"
SIGNING_MODE="${FST_LIVE_SUGGESTIONS_SIGNING:-automatic}"
case "$SIGNING_MODE" in
  automatic)
    LOG="$OUTPUT/build-for-testing-signed.log"
    signing_settings=(CODE_SIGN_STYLE=Automatic CODE_SIGNING_ALLOWED=YES)
    ;;
  unsigned)
    LOG="$OUTPUT/build-for-testing-unsigned.log"
    signing_settings=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
    ;;
  *)
    echo "FST_LIVE_SUGGESTIONS_SIGNING must be automatic or unsigned." >&2
    exit 2
    ;;
esac
mkdir -p "$OUTPUT"

cp "$SCRIPT_DIR/LiveSuggestionsGestures.xctestplan" "$OUTPUT/LiveSuggestionsGestures.xctestplan"
DEVELOPER_DIR="$DEVELOPER_DIR" xcodegen generate \
  --quiet \
  --spec "$SCRIPT_DIR/project.yml" \
  --project "$OUTPUT" \
  --project-root "$SCRIPT_DIR" \
  --cache-path "$OUTPUT/.xcodegen-cache"

set +e
DEVELOPER_DIR="$DEVELOPER_DIR" python3 "$TARGET_ROOT/tools/devcap.py" run \
  --pool build \
  --hold 0 \
  --purpose "live Suggestions gesture runner build-for-testing" \
  -- \
  env DEVELOPER_DIR="$DEVELOPER_DIR" xcodebuild \
    -project "$PROJECT" \
    -scheme LiveSuggestionsDriver \
    -configuration Debug \
    -destination "generic/platform=iOS" \
    -derivedDataPath "$DERIVED_DATA" \
    build-for-testing \
    "${signing_settings[@]}" \
    -quiet \
    2>&1 | tee "$LOG"
build_status=${PIPESTATUS[0]}
set -e

if [[ $build_status -ne 0 ]]; then
  echo "build-for-testing failed with status $build_status; log: $LOG" >&2
  exit "$build_status"
fi

manifests=()
while IFS= read -r manifest; do
  manifests+=("$manifest")
done < <(find "$DERIVED_DATA/Build/Products" -type f -name '*.xctestrun' -print)
if [[ ${#manifests[@]} -ne 1 ]]; then
  echo "Expected one xctestrun, found ${#manifests[@]}." >&2
  exit 3
fi

python3 "$SCRIPT_DIR/verify_xctestrun.py" --prepare "${manifests[0]}"
printf 'runner_manifest=%s\n' "${manifests[0]}"
printf 'signing_mode=%s\n' "$SIGNING_MODE"
find "$DERIVED_DATA/Build/Products" -type d -name 'LiveSuggestionsGestures.xctest' -print
